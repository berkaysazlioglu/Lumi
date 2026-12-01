import Foundation

/// Pencere daralınca yan yuvaların çizim genişlikleri (karar 125 eki).
///
/// Kalıcı genişlikler (`widths`) kullanıcının seçimidir ve pencere boyutundan
/// bağımsız saklanır. Pencere, görünür yan yuvaların toplamı +
/// `minContentWidth` için darsa (geniş monitörden dizüstü ekranına taşınan
/// pencere) yuvalar **yalnız çizimde** daralır: aksi hâlde sabit genişlikli
/// HStack pencereden taşar, orta alan sıfıra iner ve en sağdaki panel ekran
/// dışında kalır. Pencere genişleyince yuvalar kalıcı genişliklerine döner.
public extension PanelLayout {
    /// Görünür yan yuvaların çizim genişlikleri — **saf fonksiyon**.
    ///
    /// Kurallar:
    /// 1. Pencere genişliği bilinmiyorsa ya da her şey sığıyorsa genişlikler
    ///    olduğu gibi döner (`pinned` > kalıcı genişlik).
    /// 2. Taşan miktar, daraltılabilir yuvaların ESNEK PAYIYLA (genişlik − alt
    ///    sınır) orantılı olarak düşülür; hiçbir yuva alt sınırının altına
    ///    inmez — pencere çok darsa orta alan `minContentWidth`'ten dar kalır
    ///    (`resizedWidth`'teki "alt sınır kazanır" kuralı).
    /// 3. `pinned` yuvalar (sürüklenen) daraltılmaz: kenar imleçten ayrışmasın.
    /// 4. Sonuç tam noktaya AŞAĞI yuvarlanır — toplam hiçbir zaman bütçeyi
    ///    aşmaz ve yazı alt-piksel kenarlara düşmez.
    func fittedWidths(
        containerWidth: Double?,
        pinned: [PanelSlot: Double] = [:]
    ) -> [PanelSlot: Double] {
        let slots = Self.horizontalSlots.filter(isVisible)
        var widths: [PanelSlot: Double] = [:]
        for slot in slots {
            widths[slot] = pinned[slot] ?? width(for: slot)
        }
        guard let containerWidth else { return widths }

        let excess = widths.values.reduce(0, +) - (containerWidth - Self.minContentWidth)
        let shrinkable = slots.filter { pinned[$0] == nil }
        let slack = shrinkable.reduce(0) { $0 + flexibleWidth(of: $1, in: widths) }
        guard excess > 0, slack > 0 else { return widths }

        let ratio = min(1, excess / slack)
        for slot in shrinkable {
            let current = widths[slot] ?? 0
            let shrunk = current - flexibleWidth(of: slot, in: widths) * ratio
            widths[slot] = max(Self.widthRange(for: slot).lowerBound, shrunk.rounded(.down))
        }
        return widths
    }

    /// Yuvanın alt sınırına kadar verebileceği genişlik.
    private func flexibleWidth(of slot: PanelSlot, in widths: [PanelSlot: Double]) -> Double {
        max(0, (widths[slot] ?? 0) - Self.widthRange(for: slot).lowerBound)
    }
}
