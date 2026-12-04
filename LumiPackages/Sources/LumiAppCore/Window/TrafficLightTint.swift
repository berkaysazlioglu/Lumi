import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LumiUI

/// Traffic light'ların hover'a bağlı rengi (karar 186, Orca paritesi): fare
/// kümenin üstünde değilken üç buton tek renktir, fare kümeye girince AppKit'in
/// kendi renkleri (ve glyph'leri) döner.
///
/// AppKit standart butonları yeniden renklendirmeye izin vermez. Bu yüzden
/// butonun içeriğine her pikseli tek renge eşleyen bir Core Image filtresi
/// konur (`CIFalseColor`, iki ucu aynı renk; alfa korunur). Şekil, kenar
/// yumuşatma ve sürüme göre değişen buton boyu AppKit'in kalır; filtre
/// kalkınca buton yerel hâliyle birebir aynı çizilir.
@MainActor
enum TrafficLightTint {
    /// Hover dışındaki tek renk: Lumi'nin soluk metin tonu.
    static let idleColor = Theme.NS.textMuted

    /// `isColored` → AppKit'in renkleri; değilse tek renk.
    static func apply(isColored: Bool, to buttons: [NSButton]) {
        let filters = isColored ? [] : idleFilters
        for button in buttons {
            button.wantsLayer = true
            button.layerUsesCoreImageFilters = true
            button.contentFilters = filters
        }
    }

    /// Renk Core Image'a çevrilemezse boş: butonlar renkli kalır, görünüm
    /// bozulmaz, yalnız tek renk düşer.
    static var idleFilters: [CIFilter] {
        guard let color = CIColor(color: idleColor) else { return [] }
        let filter = CIFilter.falseColor()
        filter.color0 = color
        filter.color1 = color
        return [filter]
    }
}

/// Traffic light kümesinin üstündeki şeffaf hover sensörü (karar 186).
///
/// Tıklama yutmaz (`hitTest` → `nil`); butonlar ve AppKit'in kendi hover
/// glyph'leri olduğu gibi çalışır. Giriş tracking area'dan gelir ve
/// güvenilirdir: küme bir terminalin üstünde değildir, `.mouseMoved` orada
/// yutulmaz. Çıkış kaçabilir: imleç kümeden çıktığı ilk olayda anyEvent fare
/// modundaki bir terminalin üstüne düşerse `.mouseMoved` yutulur ve crossing
/// event'i hiç doğmaz (karar 67/69). Bu yüzden renkliyken kısa aralıklı bir
/// yoklama imleci okur ve çıkışı kendisi bulur; tek renkteyken timer yoktur.
@MainActor
final class TrafficLightHoverView: NSView {
    /// Renkliyken imleç yoklamasının aralığı (kenar hover'ıyla aynı — karar 69).
    private static let exitCheckInterval: TimeInterval = 0.1

    private(set) var isPointerInside = false
    private var buttons: [NSButton] = []
    private var exitCheckTimer: Timer?

    /// Sensörü titlebar view'ına (butonların superview'ı) bir kez kurar, sonraki
    /// çağrılarda yalnız çerçevesini butonlara oturtur — `TrafficLightLayout`
    /// her resize'da yeniden uygulanır, sonuç değişmez.
    @discardableResult
    static func install(over buttons: [NSButton], in titlebarView: NSView) -> TrafficLightHoverView {
        let sensor = existing(in: titlebarView) ?? {
            let created = TrafficLightHoverView()
            titlebarView.addSubview(created)
            return created
        }()
        sensor.attach(to: buttons)
        return sensor
    }

    static func existing(in titlebarView: NSView) -> TrafficLightHoverView? {
        titlebarView.subviews.lazy.compactMap { $0 as? TrafficLightHoverView }.first
    }

    /// Butonların birleşik çerçevesini kaplar. Tint yalnız buton kümesi
    /// değiştiğinde yeniden uygulanır; resize başına filtre kurulmaz.
    func attach(to buttons: [NSButton]) {
        frame = buttons.map(\.frame).reduce(NSRect.null) { $0.union($1) }
        guard !buttons.elementsEqual(self.buttons, by: ===) else { return }
        self.buttons = buttons
        TrafficLightTint.apply(isColored: isPointerInside, to: buttons)
    }

    func setPointerInside(_ inside: Bool) {
        guard inside != isPointerInside else { return }
        isPointerInside = inside
        TrafficLightTint.apply(isColored: inside, to: buttons)
        if inside { startExitCheck() } else { stopExitCheck() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { setPointerInside(true) }

    override func mouseExited(with event: NSEvent) { setPointerInside(false) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setPointerInside(false) }
    }

    /// Focus mode butonları gizlerken sensör de gizlenir; dönüşte tek renkten başlar.
    override func viewDidHide() {
        super.viewDidHide()
        setPointerInside(false)
    }

    // MARK: - Çıkış yoklaması

    private func startExitCheck() {
        guard exitCheckTimer == nil else { return }
        let timer = Timer(timeInterval: Self.exitCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPointer() }
        }
        // `.common`: sürükleme ve menü takibi sırasında da dönmeli.
        RunLoop.main.add(timer, forMode: .common)
        exitCheckTimer = timer
    }

    private func stopExitCheck() {
        exitCheckTimer?.invalidate()
        exitCheckTimer = nil
    }

    private func checkPointer() {
        guard let window, !isHiddenOrHasHiddenAncestor else { return setPointerInside(false) }
        let pointer = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        if !bounds.contains(pointer) { setPointerInside(false) }
    }
}
