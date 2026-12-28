import AppKit
import LumiKit
import SwiftTerm

/// Terminal alt sisteminin **tek** uygulama-seviyesi `NSEvent` monitörü (refactor 4.7).
///
/// Önceden üç ayrı kayıt vardı: `TerminalSessionManager` init'inde global keyDown ve
/// leftMouseDown monitörleri, ayrıca `DropAwareTerminalView` başına bir scrollWheel/
/// mouseMoved monitörü (N terminal → N+2 kayıt, her event N closure). Artık tek kayıt
/// var; hangi terminale ait olduğu **hit-test** ile çözülür.
///
/// Hit-test iki işi birden yapar:
/// 1. Doğru terminali seçer (üst üste binen kartlarda "ilk bounds tutan" hatası biter).
/// 2. Terminalin üstünde tam-ekran bir overlay (Settings/FileViewer) varsa hit sonucu
///    overlay olur, terminal bulunamaz ve event **yutulmadan** geçer — bu, eski
///    `TerminalInputGate.shared` global bayrağının yerini alır (refactor 4.6): kapıyı
///    elle sürmek (RootView `.onChange`) gerekmez, yeni overlay eklendiğinde
///    "tek satır eklemeyi unutma" riski yapısal olarak yoktur.
///
/// `NSEvent` async sınırdan geçirilmez: her event senkron işlenir; yalnız odak
/// çözümlemesi bir runloop turu ertelenir (first responder tıklama dispatch'inden
/// SONRA değişir) ve o turda da event değil, MainActor'a bağlı zayıf pencere
/// referansı okunur.
@MainActor
public final class TerminalEventMonitor {
    /// Klavye (doğal düzenleme eşlemesi), sol + sağ basış (kart seçimi), tekerlek +
    /// hover (alt-buffer scroll köprüsü), modifier değişimi (⌘'ye bağlı link vurgusu).
    private static let eventMask: NSEvent.EventTypeMask = [
        .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .mouseMoved, .flagsChanged,
    ]

    /// AppKit monitörü kurulduğunda tutar; yalnız `removeMonitor` bırakır.
    private var monitor: Any?
    private var onViewFocused: ((NSView) -> Void)?
    private var onCardPressed: ((TerminalID) -> Void)?

    /// Basışın çözümü dağıtımın sonrasına kalır (first responder o zaman
    /// değişir); o tura taşınanlar. `NSEvent` taşınmaz.
    private struct PendingPress {
        weak var window: NSWindow?
        /// Basış bir chat örtüsüne düştü: o kart.
        let card: TerminalID?
        /// Sağ basışın altındaki terminal — sağ tık first responder'ı değiştirmez.
        weak var terminal: DropAwareTerminalView?
        let isPrimary: Bool
    }

    private var pendingPress: PendingPress?
    /// Son hover'ın terminali — hover başka yere geçince link imleci bırakılsın.
    private weak var hoveredView: DropAwareTerminalView?

    /// Son hover hit-test'inin sonucu (karar 199). `contentView.hitTest` bütün
    /// SwiftUI ağacını dolaşır (~1 ms); fare hareketi başına koşunca yüksek
    /// yoklama hızlı farede ana thread'i tek başına doldurur. Sonuç kısa süre
    /// yeniden kullanılır: terminalin içinde `terminalLifetime`, dışında
    /// `missLifetime`. Fare hareketi dışındaki her izlenen olay (tık, tuş,
    /// tekerlek, modifier) önbelleği düşürür — overlay'ler bunlarla açılır.
    /// Tekerlek ASLA önbellekten yönlenmez.
    private struct HoverHit {
        weak var view: DropAwareTerminalView?
        weak var window: NSWindow?
        /// Terminalin pencere koordinatındaki çerçevesi; ıskada `nil`.
        let frame: NSRect?
        let expires: TimeInterval
    }

    private var hoverHit: HoverHit?
    static let hoverTerminalLifetime: TimeInterval = 0.05
    static let hoverMissLifetime: TimeInterval = 1.0 / 60

    public init() {}

    public var isRunning: Bool { monitor != nil }

    /// Idempotent: zaten kuruluysa hiçbir şey yapmaz. `onViewFocused` basışın
    /// düştüğü terminal view'ını, `onCardPressed` üstü chat'le kaplı kartı bildirir.
    public func start(
        onViewFocused: @escaping (NSView) -> Void,
        onCardPressed: @escaping (TerminalID) -> Void = { _ in }
    ) {
        guard monitor == nil else { return }
        self.onViewFocused = onViewFocused
        self.onCardPressed = onCardPressed
        monitor = NSEvent.addLocalMonitorForEvents(matching: Self.eventMask) { [weak self] event in
            // AppKit local monitörleri main'de çağırır; synthetic event enjeksiyonu
            // edge case'ine karşı sigorta — trap'lemek yerine event'i geçir.
            guard Thread.isMainThread else { return event }
            // NSEvent Sendable değil: isolation sınırından yalnız Bool taşınır.
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
    }

    /// Idempotent: kurulu değilse hiçbir şey yapmaz.
    public func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        onViewFocused = nil
        onCardPressed = nil
        pendingPress = nil
        hoveredView?.clearLinkHover()
        hoveredView = nil
    }

    // MARK: - Yönlendirme

    /// `true` → event yutuldu (AppKit dağıtmaz); `false` → normal dağıtım sürsün.
    private func handle(_ event: NSEvent) -> Bool {
        if event.type == .mouseMoved { return routeHover(event) }
        hoverHit = nil
        switch event.type {
        case .keyDown:
            return routeKeyDown(event)
        case .leftMouseDown, .rightMouseDown:
            notePress(at: event.locationInWindow, in: event.window, isPrimary: event.type == .leftMouseDown)
            return false
        case .flagsChanged:
            // Yutulmaz: SwiftTerm'in kendi modifier takibi (kitty) sürsün.
            hoveredView?.noteModifierFlags(event.modifierFlags)
            return false
        case .scrollWheel:
            return routePointer(
                isScroll: true,
                locationInWindow: event.locationInWindow,
                in: event.window,
                deltaY: event.scrollingDeltaY,
                isPrecise: event.hasPreciseScrollingDeltas
            )
        default:
            return false
        }
    }

    private func routeHover(_ event: NSEvent) -> Bool {
        let view = hoverTarget(at: event.locationInWindow, in: event.window, now: event.timestamp)
        noteHoverTarget(view)
        return view?.handleHover(locationInWindow: event.locationInWindow, event: event) ?? false
    }

    /// Hover'ın altındaki terminal; önbellek geçerliyse hit-test koşmaz.
    func hoverTarget(at locationInWindow: NSPoint, in window: NSWindow?, now: TimeInterval) -> DropAwareTerminalView? {
        if let cached = hoverHit, cached.window === window, now < cached.expires {
            guard let frame = cached.frame else { return nil }
            if frame.contains(locationInWindow), let view = cached.view, view.window === window { return view }
        }
        let view = window.flatMap { Self.terminalView(at: locationInWindow, in: $0) }
        hoverHit = HoverHit(
            view: view,
            window: window,
            frame: view.map { $0.convert($0.bounds, to: nil) },
            expires: now + (view == nil ? Self.hoverMissLifetime : Self.hoverTerminalLifetime)
        )
        return view
    }

    /// SwiftTerm `keyDown` sealed olduğundan doğal-düzenleme eşlemeleri
    /// (Option+Backspace → ^W vb.) dispatch'ten önce burada uygulanır. First responder
    /// herhangi bir SwiftTerm view'ıyken devreye girer — uzak terminal aynası dahil
    /// (karar 143). `true` → event yutuldu.
    private static let vKeyCode: UInt16 = 9

    func routeKeyDown(_ event: NSEvent) -> Bool {
        // "Yazan kazanır" (karar 143 ek): yerelde yazılınca uzak ızgara bırakılır.
        (event.window?.firstResponder as? DropAwareTerminalView)?.releaseGridOverride()
        // Claude'un görsel tuşu ⌃V uzak aynada yerel panodaki görseli hub'a taşır.
        if let mirror = event.window?.firstResponder as? RemoteMirrorTerminalView,
           event.keyCode == Self.vKeyCode,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .control,
           mirror.pasteImageIfAvailable() {
            return true
        }
        guard let view = event.window?.firstResponder as? TerminalView,
              let bytes = NaturalEditingKeyMap.bytes(for: event) else {
            return false
        }
        view.send(bytes)
        return true
    }

    /// Tekerlek/hover yönlendirmesi. `true` → event yutuldu (SwiftTerm görmez).
    /// `hoverEvent` yalnız gerçek hover'da verilir (anyEvent modunda raporsuz
    /// yeniden oynatılır); testler kararı onsuz da sürebilir.
    @discardableResult
    func routePointer(
        isScroll: Bool,
        locationInWindow: NSPoint,
        in window: NSWindow?,
        deltaY: CGFloat = 0,
        isPrecise: Bool = false,
        hoverEvent: NSEvent? = nil
    ) -> Bool {
        let view = window.flatMap { Self.terminalView(at: locationInWindow, in: $0) }
        if !isScroll { noteHoverTarget(view) }
        guard let view else { return false }
        guard isScroll else { return view.handleHover(locationInWindow: locationInWindow, event: hoverEvent) }
        return view.consumeScroll(deltaY: deltaY, isPrecise: isPrecise, locationInWindow: locationInWindow)
    }

    /// Hover terminal değiştirdiyse (ya da bir overlay'e geçtiyse) önceki
    /// terminalin link imleci bırakılır.
    private func noteHoverTarget(_ view: DropAwareTerminalView?) {
        guard hoveredView !== view else { return }
        hoveredView?.clearLinkHover()
        hoveredView = view
    }

    /// Karta basış → `TerminalEvent.viewFocused` (Electron `setActiveTerminal`
    /// paritesi). Üç kaynak, öncelik sırasıyla:
    ///
    /// 1. Basış bir chat örtüsüne düştü (`TerminalPressSensorView`): o kart.
    ///    Örtünün altındaki terminal first responder olamaz ve örtünün yüzeyleri
    ///    fareyi kendileri tüketir; kimlik sensörden okunur.
    /// 2. Sağ basış bir terminalin üstünde: o terminal. Sağ tık first responder'ı
    ///    değiştirmediği için hit-test'le bulunur.
    /// 3. Sol basıştan sonra first responder bir terminalse: o terminal.
    ///
    /// Kart olay ANINDA çözülür — tıkın kendisi görünümü değiştirebilir (düğme
    /// chat'i kapatır, liste kayar). Yayın bir runloop turu ertelenir: first
    /// responder tıklama dispatch'inden SONRA değişir ve seçimin klavye kararı
    /// (`TerminalViewRegistry.fulfillPendingKeyboardFocus`) onu okur.
    ///
    /// Uygulama arkadayken gelen ilk tık da buradan geçer: kart seçilir, tıkın
    /// altındaki görünüme ulaşıp ulaşmayacağına AppKit karar verir.
    func notePress(at locationInWindow: NSPoint, in window: NSWindow?, isPrimary: Bool) {
        let card = window.flatMap { TerminalPressSensorView.terminalID(at: locationInWindow, in: $0) }
        let terminal = card == nil && !isPrimary
            ? window.flatMap { Self.terminalView(at: locationInWindow, in: $0) } : nil
        pendingPress = PendingPress(window: window, card: card, terminal: terminal, isPrimary: isPrimary)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.resolvePendingPress() }
        }
    }

    private func resolvePendingPress() {
        guard let press = pendingPress else { return }
        pendingPress = nil
        if let card = press.card {
            onCardPressed?(card)
        } else if let terminal = press.terminal {
            onViewFocused?(terminal)
        } else if press.isPrimary, let view = press.window?.firstResponder as? DropAwareTerminalView {
            onViewFocused?(view)
        }
    }

    /// Pencere koordinatındaki noktanın altındaki terminal view'ı — hit sonucundan
    /// yukarı yürünür (SwiftTerm kendi alt view'larını, örn. gizli `NSScroller`,
    /// ekler). Üstte bir overlay varsa zincirde terminal bulunmaz → `nil`.
    static func terminalView(at locationInWindow: NSPoint, in window: NSWindow) -> DropAwareTerminalView? {
        var candidate = window.contentView?.hitTest(locationInWindow)
        while let view = candidate {
            if let terminal = view as? DropAwareTerminalView { return terminal }
            candidate = view.superview
        }
        return nil
    }
}
