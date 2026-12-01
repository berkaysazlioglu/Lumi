import CoreGraphics

/// Sol paneldeki sürükle-bırak sıralamasının saf hesabı — Projects (karar 163)
/// ve sol üst bölüm (karar 151) aynı kuralı kullanır.
///
/// Satırların arasında `0…n` yuva vardır: `k`. yuva `k`. satırın hemen üstü,
/// `n` sonuncunun altı. İmlecin gösterdiği yuva satırların orta noktasından
/// okunur — imleç bir satırın üst yarısındaysa o satırın üstü, alt yarısındaysa
/// altı. Gösterge böylece hep imlece en yakın satır aralığında durur; boyu
/// açık/kapalı duruma göre değişen proje gruplarında da.
///
/// Kimlikler metindir (proje yolu, `SidebarNavigationItem.key`); çerçeveler
/// listenin kabının koordinatındadır.
public enum SidebarReorder {
    /// İmlecin (`y`) gösterdiği yuva. Çerçevesi bilinmeyen satır (lazy listede
    /// hiç çizilmemiş, imlecin uzağındaki) atlanır; sayımı bozmaz.
    public static func slot(at y: CGFloat, order: [String], frames: [String: CGRect]) -> Int {
        var slot = 0
        for (index, id) in order.enumerated() {
            guard let frame = frames[id] else { continue }
            guard frame.midY < y else { break }
            slot = index + 1
        }
        return slot
    }

    /// `id` satırını `slot`'a bırakmanın hedefi: sırayı değiştiriyorsa satırın
    /// yerine geçeceği satır — "üstüne bırakma" kuralının (`ProjectOrder.moving`,
    /// `SidebarNavigationOrder.moving`) aynı sırayı üreten hedefi. Satırın kendi
    /// üstü ya da altı, bilinmeyen satır veya aralık dışı yuva `nil`dir.
    public static func target(moving id: String, toSlot slot: Int, in order: [String]) -> String? {
        guard let from = order.firstIndex(of: id), (0...order.count).contains(slot),
              slot != from, slot != from + 1 else { return nil }
        return order[slot > from ? slot - 1 : slot]
    }

    /// Yuva göstergesinin y'si: iki satırın arasındaki boşluğun ortası; ilk
    /// yuvada ilk satırın üstü, sonuncuda son satırın altı. Komşuların
    /// çerçevesi bilinmiyorsa `nil`.
    public static func indicatorY(slot: Int, order: [String], frames: [String: CGRect]) -> CGFloat? {
        let above = order.indices.contains(slot - 1) ? frames[order[slot - 1]] : nil
        let below = order.indices.contains(slot) ? frames[order[slot]] : nil
        switch (above, below) {
        case let (above?, below?): return (above.maxY + below.minY) / 2
        case let (above?, nil): return above.maxY
        case let (nil, below?): return below.minY
        case (nil, nil): return nil
        }
    }

    /// Kenar kaydırmasının adımı: kaydırılacak satır ve görünür alanın hangi
    /// kenarına hizalanacağı.
    public struct ScrollStep: Equatable, Sendable {
        public enum Edge: Equatable, Sendable { case top, bottom }

        public let id: String
        public let edge: Edge

        public init(id: String, edge: Edge) {
            self.id = id
            self.edge = edge
        }
    }

    /// İmleç kaydırılan listenin üst/alt kenar payındaysa görünür alanın hemen
    /// dışında kalan satır: yukarıda üstü kesilen ya da tamamen yukarıda kalan
    /// son satır (üst kenara hizalanır), aşağıda altı taşan ilk satır (alt
    /// kenara hizalanır). Çerçeveler görünür alanın koordinatındadır (0 = üst
    /// kenar); kaydırılacak satır yoksa `nil`.
    public static func scrollStep(
        at y: CGFloat,
        viewportHeight: CGFloat,
        edgeInset: CGFloat,
        order: [String],
        frames: [String: CGRect]
    ) -> ScrollStep? {
        guard viewportHeight > edgeInset * 2 else { return nil }
        let known = order.compactMap { id in frames[id].map { (id, $0) } }
        if y < edgeInset {
            return known.last { $0.1.minY < -alignmentTolerance }.map { ScrollStep(id: $0.0, edge: .top) }
        }
        if y > viewportHeight - edgeInset {
            return known.first { $0.1.maxY > viewportHeight + alignmentTolerance }
                .map { ScrollStep(id: $0.0, edge: .bottom) }
        }
        return nil
    }

    /// Kenara zaten hizalı satır (yarım pikselin altındaki sapma) yeniden
    /// kaydırma hedefi sayılmaz — aynı satıra takılıp kalmasın.
    private static let alignmentTolerance: CGFloat = 0.5
}
