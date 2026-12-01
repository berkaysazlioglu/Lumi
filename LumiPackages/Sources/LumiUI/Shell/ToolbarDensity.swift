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
