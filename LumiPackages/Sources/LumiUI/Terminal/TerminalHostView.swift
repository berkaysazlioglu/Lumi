import AppKit
import LumiKit
import SwiftUI

/// Host container'ı: registry'nin taktığı terminal view'ını **deterministik**
/// olarak kendi bounds'una sabitler. autoresizingMask yerine `setFrameSize`/
/// `layout` override'ı kullanılır çünkü bunlar AppKit tarafından her boyut
/// değişiminden — fullscreen geçişi, maximize↔grid round-trip, pencere resize —
/// SONRA, layout yerleştiğinde kesin çağrılır. SwiftUI'nin `updateNSView`
/// zamanlamasına (bayat container.bounds yarışı) bağlı kalmaz; frame değişince
/// SwiftTerm cols/rows'u yeniden hesaplar → sizeChanged → PTY resize → SIGWINCH.
final class TerminalHostContainer: NSView {
    /// Hangi terminale ait olduğu — kendi view'ını geri çekebilmek için (reassert).
    var terminalID: TerminalID?
    weak var provider: (any TerminalViewProviding)?

    override func setFrameSize(_ newSize: NSSize) {
        let isResize = newSize != frame.size
        super.setFrameSize(newSize)
        // SwiftUI her layout geçişinde aynı boyutu yeniden yazar; iş yalnız
        // boyut gerçekten değişince yapılır (bağlantıyı `layout()` de onarır).
        guard isResize else { return }
        reassertAttachment()
        pinTerminalView()
    }

    override func layout() {
        super.layout()
        reassertAttachment()
        pinTerminalView()
        reportOnscreen()
    }

    /// Spawn anında `attachView` pencere hiyerarşisine girmemiş bir container'a
    /// gelebilir (makeNSView → updateNSView, henüz window yok). Bekleyen klavye
    /// odağı isteği o anda yerine getirilemez; container pencereye girince
    /// tamamlanır. İstek yoksa no-op.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeOnscreenSignals()
        guard window != nil, let provider else { return }
        MainActor.assumeIsolated {
            provider.fulfillPendingKeyboardFocus()
        }
        reportOnscreen()
    }

    // MARK: - Ekranda mı (karar 200)

    /// Son bildirilen durum — yalnız değişim iletilir. `nil` = henüz bildirilmedi.
    private var reportedOnscreen: Bool?
    private var onscreenObservers: [NSObjectProtocol] = []

    /// Kart ekranda mı: pencere görünür (örtülü / küçültülmüş / başka Space'te
    /// değil) ve host'un bir parçası kırpılmadan görünüyor (grid'in `scroll`
    /// modunda kaydırma alanının dışına düşmedi).
    private var isOnscreen: Bool {
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !visibleRect.isEmpty
    }

    /// Terminali BARINDIRAN host bildirir; view başka host'a taşındıysa ya da
    /// host pencereden çıktıysa susar (gizlenmeyi registry'nin detach yolu
    /// zaten bildirir — karar 200 yalnız "bağlı ama ekranda değil"i ekler).
    private func reportOnscreen() {
        guard window != nil, !subviews.isEmpty, let terminalID, let provider else { return }
        let onscreen = isOnscreen
        guard reportedOnscreen != onscreen else { return }
        reportedOnscreen = onscreen
        MainActor.assumeIsolated {
            provider.setOnscreen(onscreen, for: terminalID)
        }
    }

    /// Pencere örtülmesi ve kaydırma, host'un kendi layout'unu tetiklemez.
    /// Gözlemciler host pencereden çıkınca (`viewDidMoveToWindow`, `window ==
    /// nil`) kaldırılır — AppKit bunu view serbest kalmadan önce çağırır.
    private func observeOnscreenSignals() {
        onscreenObservers.forEach(NotificationCenter.default.removeObserver)
        onscreenObservers = []
        reportedOnscreen = nil
        guard let window else { return }
        let center = NotificationCenter.default
        let report: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.reportOnscreen() }
        }
        onscreenObservers.append(center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: report
        ))
        if let clipView = enclosingScrollView?.contentView {
            onscreenObservers.append(center.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main, using: report
            ))
        }
    }

    /// Reparenting yarışına karşı kendini onarır: maximize↔grid round-trip'inde
    /// ölmekte olan host paylaşılan view'ı öksüz bırakabiliyor. Hayatta kalan
    /// (layout olan) container, her layout'ta terminalini yeniden claim eder —
    /// attachView zaten bağlıysa TAM no-op (refactor 4.5: reassert artık ne frame'e
    /// ne de çizime dokunur), öksüz/başka container'daysa geri çeker.
    private func reassertAttachment() {
        guard let terminalID, let provider else { return }
        MainActor.assumeIsolated {
            provider.attachView(for: terminalID, into: self)
        }
    }

    /// **Yerleşimin tek otoritesi** (design/03 §3, refactor 4.5): `TerminalGridFit`
    /// yalnız buradan çağrılır — registry reparent eder, frame'i host oturtur.
    /// Izgara hücre boyutunun tam katı olduğundan bounds'u doldurmaz ve artan boşluk
    /// ortalanır (yoksa hepsi alta/sağa düşer). Gerçek delta varsa redraw işaretlenir;
    /// buffer'dan TAM çizim (`updateFullScreen`) İSTENMEZ — her layout frame'inde tam
    /// çizim, resize/animasyon boyunca N terminal × frame maliyeti doğuruyordu.
    private func pinTerminalView() {
        guard !bounds.isEmpty else { return } // layout öncesi 0×0'a pinleme
        guard let terminalView = subviews.first else { return }
        if TerminalGridFit.fit(terminalView, in: self) {
            terminalView.needsDisplay = true
        }
    }
}

/// Canlı terminal NSView'ını SwiftUI'a köprüleyen host (design/03 §3 — yük taşıyan desen).
/// View'ın sahibi registry'dir; burada yalnız reparent edilir. SwiftUI bu container'ı
/// yıksa bile emülatör view'ı ve state'i registry'de yaşamaya devam eder.
public struct TerminalHostView: NSViewRepresentable {
    private let terminalID: TerminalID
    private let provider: any TerminalViewProviding

    public init(terminalID: TerminalID, provider: any TerminalViewProviding) {
        self.terminalID = terminalID
        self.provider = provider
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(terminalID: terminalID, provider: provider)
    }

    public func makeNSView(context: Context) -> NSView {
        let container = TerminalHostContainer()
        container.wantsLayer = true
        return container
    }

    public func updateNSView(_ container: NSView, context: Context) {
        // Container'ın kendini onarabilmesi için sahipliğini bildir (reassert).
        if let host = container as? TerminalHostContainer {
            host.terminalID = terminalID
            host.provider = provider
        }
        context.coordinator.attach(into: container)
    }

    public static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        coordinator.detach(from: container)
    }

    @MainActor
    public final class Coordinator {
        private let terminalID: TerminalID
        private let provider: any TerminalViewProviding

        init(terminalID: TerminalID, provider: any TerminalViewProviding) {
            self.terminalID = terminalID
            self.provider = provider
        }

        func attach(into container: NSView) {
            provider.attachView(for: terminalID, into: container)
        }

        func detach(from container: NSView) {
            provider.detachView(for: terminalID, from: container)
        }
    }
}
