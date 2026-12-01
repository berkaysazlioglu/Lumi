import AppKit
import LumiState
import SwiftUI
import UniformTypeIdentifiers

/// Sol panelde sıralanabilir bir listenin sürükleme oturumu — Projects
/// (karar 163) ve sol üst bölüm (karar 151) aynı bileşeni kullanır.
///
/// Sürükleme sistemin sürükle-bırakıdır (`onDrag` / `onDrop`): satırdaki
/// butonlarla çakışmaz — tık ve sağ tık olduğu gibi çalışır, sürükleme ancak
/// imleç eşiği aşınca başlar. Bırakma hedefi satırlar değil listenin kabıdır:
/// lazy listede satır başına hedefler satır aralıklarında ve kaydırırken
/// güvenilmez; kap imlecin konumunu satır çerçeveleriyle karşılaştırır ve
/// yuvayı `SidebarReorder` ile saf olarak çözer. Sıra değişmeyecekse (satırın
/// kendi üstü/altı) gösterge çizilmez ve bırakma reddedilir — görüntü yerine
/// kayarak döner.
///
/// Bırakma "iner" (karar 163 eki): sürükleme görüntüsü imlecin altında
/// kaybolduğu an satır orada belirir. Sıra değişimi o an kayma animasyonu
/// almaz — almasaydı satır ESKİ yerinden yeni yerine kayardı ve göz
/// bırakılan yerde boşluk, listenin başka yerinde kayan bir satır görürdü.
/// İnen satır kısa bir süre vurgulanır.
@MainActor
@Observable
final class SidebarReorderController {
    /// Liste başına özel sürükleme türü: bir listeden sürüklenen satır öteki
    /// listeye, terminale ya da başka bir uygulamaya bırakılamaz (dinamik tür
    /// — Info.plist bildirimi gerekmez).
    let dragType: UTType
    let coordinateSpace: String

    /// Sürüklenen satır; oturum yokken `nil`.
    private(set) var dragging: String?
    /// Yuva göstergesinin y'si (kabın koordinatında); bırakma sırayı
    /// değiştirmeyecekse `nil`.
    private(set) var indicatorY: CGFloat?

    /// Satır çerçeveleri ve görünür yükseklik — yalnız bırakma hesabında
    /// okunur; her kaydırma karesinde yazıldıkları için gözlenmez.
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored var viewportHeight: CGFloat = 0
    @ObservationIgnored private var lastScroll: ContinuousClock.Instant?

    /// Az önce bırakılan satır — vurgulanır; varken sıra değişimi kaymaz.
    private(set) var landed: String?
    @ObservationIgnored private var landingTask: Task<Void, Never>?
    private let landingDuration: Duration

    /// Kenar kaydırmasında iki adım arası.
    private static let scrollInterval: Duration = .milliseconds(220)
    /// İnen satırın vurgusu bu kadar kalır, sonra söner.
    static let defaultLandingDuration: Duration = .milliseconds(900)

    init(scope: String, landingDuration: Duration = defaultLandingDuration) {
        dragType = UTType(tag: "lumi-reorder-\(scope)", tagClass: .filenameExtension, conformingTo: .data)
            ?? UTType(exportedAs: "com.lumi.reorder.\(scope)")
        coordinateSpace = "sidebarReorder.\(scope)"
        self.landingDuration = landingDuration
    }

    /// Listenin sıra animasyonu: bırakmanın indiği an yok (satır bırakıldığı
    /// yerde belirir), diğer değişimlerde (telefon, `Move ▸` menüsü) gruplar
    /// kayarak yer değiştirir.
    var reorderAnimation: Animation? { landed == nil ? Theme.Motion.standardEase : nil }

    /// Sürükleme başlar: yük yalnız bu listenin türünü taşır.
    func begin(_ id: String) -> NSItemProvider {
        dragging = id
        setIndicator(nil)
        lastScroll = nil
        return NSItemProvider(item: Data(id.utf8) as NSData, typeIdentifier: dragType.identifier)
    }

    func accepts(_ info: DropInfo, order: [String]) -> Bool {
        guard let dragging, order.contains(dragging) else { return false }
        return info.hasItemsConforming(to: [dragType])
    }

    /// İmleç kapta hareket ettikçe göstergeyi imlecin yuvasına taşır.
    func track(_ location: CGPoint, order: [String]) {
        guard let dragging else { return setIndicator(nil) }
        let slot = SidebarReorder.slot(at: location.y, order: order, frames: frames)
        guard SidebarReorder.target(moving: dragging, toSlot: slot, in: order) != nil,
              let y = SidebarReorder.indicatorY(slot: slot, order: order, frames: frames) else { return setIndicator(nil) }
        // Boyu görünür alanı aşan grubun sınırı ekran dışında kalabilir;
        // çizgi kabın kenarında durur, dışına taşmaz.
        setIndicator(viewportHeight > 0 ? min(max(y, 0), viewportHeight) : y)
    }

    func hideIndicator() { setIndicator(nil) }

    /// Bırakma: sırayı değiştiriyorsa taşınan satır + yerine geçeceği satır.
    /// Oturum her durumda kapanır.
    func finish(at location: CGPoint, order: [String]) -> (id: String, target: String)? {
        defer {
            dragging = nil
            setIndicator(nil)
        }
        guard let dragging else { return nil }
        let slot = SidebarReorder.slot(at: location.y, order: order, frames: frames)
        guard let target = SidebarReorder.target(moving: dragging, toSlot: slot, in: order) else { return nil }
        land(dragging)
        return (dragging, target)
    }

    /// Bırakılan satırı "indirir": sıra değişimi animasyonsuz uygulanır ve
    /// satır `landingDuration` boyunca vurgulanır.
    private func land(_ id: String) {
        landed = id
        landingTask?.cancel()
        let duration = landingDuration
        landingTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.landed = nil
        }
    }

    /// Kenar kaydırmasının sıradaki adımı — `scrollInterval` ile seyreltilir.
    func scrollStep(at location: CGPoint, order: [String]) -> SidebarReorder.ScrollStep? {
        let now = ContinuousClock.now
        if let lastScroll, now - lastScroll < Self.scrollInterval { return nil }
        guard let step = SidebarReorder.scrollStep(
            at: location.y, viewportHeight: viewportHeight, edgeInset: Theme.Spacing.xxl,
            order: order, frames: frames
        ) else { return nil }
        lastScroll = now
        return step
    }

    /// Her `dropUpdated`'de aynı değeri yazıp gözlemcileri uyandırmasın.
    private func setIndicator(_ y: CGFloat?) {
        if indicatorY != y { indicatorY = y }
    }
}

extension View {
    /// Listenin kabı: sürükleme oturumunu satırlara iletir, bırakmayı alır ve
    /// yuva göstergesini çizer. `order` görünen satırların kimlikleri; `onMove`
    /// taşınan satırı ve yerine geçeceği satırı alır. `onScroll` verilirse
    /// (kaydırılan liste) imleç kenara gelince liste adım adım kayar.
    func sidebarReorderContainer(
        _ controller: SidebarReorderController,
        order: [String],
        onMove: @escaping (_ id: String, _ target: String) -> Void,
        onScroll: ((SidebarReorder.ScrollStep) -> Void)? = nil
    ) -> some View {
        modifier(SidebarReorderContainer(controller: controller, order: order, onMove: onMove, onScroll: onScroll))
    }

    /// Satırın sıralamadaki çerçevesi — yuva hesabı bunu okur. Proje grubunda
    /// grubun tamamıdır (başlık + checkout'lar), tutamaç yalnız başlıktır.
    func sidebarReorderFrame(_ id: String) -> some View {
        modifier(SidebarReorderFrame(id: id))
    }

    /// Satırın tutamacı: sürüklemeyi başlatır. `preview` imleci izleyen
    /// görüntüdür (`SidebarDragPreview`). Kap yoksa ya da kapalıysa etkisizdir.
    func sidebarReorderHandle<Preview: View>(
        _ id: String,
        isEnabled: Bool = true,
        @ViewBuilder preview: @escaping () -> Preview
    ) -> some View {
        modifier(SidebarReorderHandle(id: id, isEnabled: isEnabled, preview: preview))
    }
}

/// Sürüklenen satırın imleci izleyen görüntüsü: ikon + ad, yükseltilmiş kart.
struct SidebarDragPreview<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            icon()
            Text(title)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.sm)
        .background(Theme.bgElevated)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .strokeBorder(Theme.accentPrimary.opacity(Self.borderOpacity), lineWidth: Theme.Stroke.hairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
    }

    private static var borderOpacity: Double { 0.6 }
}

// MARK: - Uygulama

private struct SidebarReorderContainer: ViewModifier {
    let controller: SidebarReorderController
    let order: [String]
    let onMove: (String, String) -> Void
    let onScroll: ((SidebarReorder.ScrollStep) -> Void)?

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(controller.coordinateSpace))
            .environment(controller)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controller.viewportHeight = $0 }
            .onDrop(
                of: [controller.dragType],
                delegate: SidebarReorderDropDelegate(controller: controller, order: order, onMove: onMove, onScroll: onScroll)
            )
            .overlay(alignment: .topLeading) {
                SidebarReorderIndicator(y: controller.indicatorY)
            }
    }
}

private struct SidebarReorderFrame: ViewModifier {
    let id: String
    @Environment(SidebarReorderController.self) private var controller: SidebarReorderController?

    func body(content: Content) -> some View {
        if let controller {
            let space = controller.coordinateSpace
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(space))
            } action: { frame in
                controller.frames[id] = frame
            }
            .overlay { SidebarLandingHighlight(isOn: controller.landed == id) }
        } else {
            content
        }
    }
}

private struct SidebarReorderHandle<Preview: View>: ViewModifier {
    let id: String
    let isEnabled: Bool
    let preview: () -> Preview
    @Environment(SidebarReorderController.self) private var controller: SidebarReorderController?

    func body(content: Content) -> some View {
        if isEnabled, let controller {
            content.onDrag { controller.begin(id) } preview: { preview() }
        } else {
            content
        }
    }
}

private struct SidebarReorderDropDelegate: DropDelegate {
    let controller: SidebarReorderController
    let order: [String]
    let onMove: (String, String) -> Void
    let onScroll: ((SidebarReorder.ScrollStep) -> Void)?

    func validateDrop(info: DropInfo) -> Bool { controller.accepts(info, order: order) }

    func dropEntered(info: DropInfo) { controller.track(info.location, order: order) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        controller.track(info.location, order: order)
        if let onScroll, let step = controller.scrollStep(at: info.location, order: order) {
            onScroll(step)
        }
        return DropProposal(operation: .move)
    }

    /// Kaptan çıkınca yalnız gösterge gider; oturum sürer — imleç geri
    /// dönerse bırakma yine çalışır.
    func dropExited(info: DropInfo) { controller.hideIndicator() }

    func performDrop(info: DropInfo) -> Bool {
        guard let move = controller.finish(at: info.location, order: order) else { return false }
        onMove(move.id, move.target)
        return true
    }
}

/// Bırakılacak yeri gösteren yatay çizgi — macOS kenar çubuğu deseni: solda
/// içi boş halka, sağa uzanan accent çizgi.
private struct SidebarReorderIndicator: View {
    let y: CGFloat?

    private static var ringSide: CGFloat { Theme.Spacing.sm }
    private static var thickness: CGFloat { Theme.scaled(2) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let y {
                HStack(spacing: 0) {
                    Circle()
                        .strokeBorder(Theme.accentPrimary, lineWidth: Theme.Stroke.graph)
                        .frame(width: Self.ringSide, height: Self.ringSide)
                    Capsule()
                        .fill(Theme.accentPrimary)
                        .frame(height: Self.thickness)
                }
                .frame(height: Self.ringSide)
                .padding(.horizontal, Theme.Spacing.xxs)
                .offset(y: y - Self.ringSide / 2)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(Theme.Motion.quickEase, value: y)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// İnen satırın vurgusu: bırakıldığı an belirir (animasyonsuz), süre dolunca
/// yavaşça söner — göz satırı yeni yerinde bulur.
private struct SidebarLandingHighlight: View {
    let isOn: Bool

    private static var fillOpacity: Double { 0.12 }
    private static var strokeOpacity: Double { 0.5 }
    private static var fadeOut: Animation { .easeOut(duration: Theme.Motion.panel * 2) }

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.md)
            .fill(Theme.accentPrimary.opacity(Self.fillOpacity))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .strokeBorder(Theme.accentPrimary.opacity(Self.strokeOpacity), lineWidth: Theme.Stroke.hairline)
            )
            .opacity(isOn ? 1 : 0)
            .animation(isOn ? nil : Self.fadeOut, value: isOn)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
