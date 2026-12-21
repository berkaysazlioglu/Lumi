import SwiftUI

/// Top bar'ın üretim bölgesinin yoğunluk kademesi (dar pencere).
///
/// Orta bölge iki panel arasında kalan alandır (karar 55): 1000 px'lik bir
/// pencerede iki panel açıkken ~370 px kalır, oysa `Files` + `Start App` +
/// `Edit` + grid + `New <Provider>` (All Terminals'ta konum etiketiyle) bundan
/// geniştir. Önceden kontroller sığmayınca metinleri `St…` diye kırpılıyor,
/// sonra bölge sola taşıp logo ile panel toggle'ının üstüne biniyordu.
/// `HeaderBarView` bölgeyi `ViewThatFits` ile kademe kademe sıkıştırır:
///
/// 1. `.regular` — ikon + metin.
/// 2. `.compact` — kontroller ikonuna iner (metin `help`/VoiceOver'da kalır).
/// 3. `.minimal` — `.compact` + `dropsWhenNarrow` öğeler (yüzey başlığı) düşer.
///
/// Öğeler kademeyi `@Environment(\.toolbarDensity)`'den okur; kademeyi bilmeyen
/// bir öğe her kademede aynı çizilir (yeni öğe için zorunluluk yoktur).
public enum ToolbarDensity: Sendable, CaseIterable {
    case regular
    case compact
    case minimal

    /// Metin etiketleri çizilir mi? Kapalıyken öğe ikonuna iner.
    public var showsLabels: Bool { self == .regular }

    /// `dropsWhenNarrow` işaretli öğeler bar'dan düşer mi?
    public var dropsOptionalItems: Bool { self == .minimal }

    /// Bölgenin sığdığı ilk kademe (karar 199). Ölçülmemiş kademe sığıyor
    /// sayılır: ilk karede `.regular` çizilir, ölçüm gelince düzelir.
    public static func fitting(available: CGFloat, regularWidth: CGFloat?, compactWidth: CGFloat?) -> ToolbarDensity {
        if (regularWidth ?? 0) <= available { return .regular }
        if (compactWidth ?? 0) <= available { return .compact }
        return .minimal
    }
}

private struct ToolbarDensityKey: EnvironmentKey {
    static let defaultValue: ToolbarDensity = .regular
}

extension EnvironmentValues {
    /// Top bar öğesinin çizildiği yoğunluk kademesi; bar dışında `.regular`.
    var toolbarDensity: ToolbarDensity {
        get { self[ToolbarDensityKey.self] }
        set { self[ToolbarDensityKey.self] = newValue }
    }
}

private struct ToolbarDensityProbeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Öğe, `ToolbarDensityFitter`'ın yalnız genişlik ölçen gizli kopyasında mı
    /// çiziliyor? Kopya ekranda görünmez; yan etkisi olan bir öğe (odak alan,
    /// bir şey başlatan) bunu okuyup ölçüm kopyasında susabilir.
    var isToolbarDensityProbe: Bool {
        get { self[ToolbarDensityProbeKey.self] }
        set { self[ToolbarDensityProbeKey.self] = newValue }
    }
}

/// İçeriği sığdığı ilk yoğunluk kademesinde çizen, sağa yaslı esnek kap.
///
/// **Neden `ViewThatFits` değil (karar 199):** `ViewThatFits` yalnız seçtiği
/// adayı canlı tutar; yerleşimi her geçersizleştiğinde (bir öğenin metni
/// değişti, pencere / panel boyutlandı) öteki adayları ölçmek için bütün alt
/// ağaçlarını — tooltip, popover, hover, buton zincirleriyle — BAŞTAN kurar.
/// Ölçüm: top bar'da her geçersizleşme ana thread'i ~55 ms bloke ediyordu.
/// Burada iki ölçüm kopyası gizli ama KALICIDIR: bir kez kurulur, sonra yalnız
/// artımlı güncellenir; kademe saf aritmetikle seçilir (`ToolbarDensity.fitting`).
///
/// `.minimal` son çaredir, ölçülmez. Kap `minWidth: 0` ile HStack'in ona
/// bıraktığı genişliği AYNEN bildirir (içerik sığmasa da büyümez) — kullanılabilir
/// genişliğin ölçümü budur.
struct ToolbarDensityFitter<Content: View>: View {
    let horizontalInset: CGFloat
    @ViewBuilder let content: (ToolbarDensity) -> Content

    @State private var availableWidth: CGFloat = .greatestFiniteMagnitude
    @State private var regularWidth: CGFloat?
    @State private var compactWidth: CGFloat?

    var body: some View {
        let density = ToolbarDensity.fitting(
            available: availableWidth, regularWidth: regularWidth, compactWidth: compactWidth
        )
        content(density)
            .environment(\.toolbarDensity, density)
            .background(alignment: .trailing) { probes }
            .padding(.horizontal, horizontalInset)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                availableWidth = max(0, width - 2 * horizontalInset)
            }
    }

    /// Çizilmez, tıklanmaz, VoiceOver'a görünmez; arka planda durdukları için
    /// yerleşimi etkilemezler.
    private var probes: some View {
        ZStack {
            probe(.regular) { regularWidth = $0 }
            probe(.compact) { compactWidth = $0 }
        }
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .environment(\.isToolbarDensityProbe, true)
    }

    private func probe(_ density: ToolbarDensity, record: @escaping (CGFloat) -> Void) -> some View {
        content(density)
            .environment(\.toolbarDensity, density)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { record($0) }
    }
}
