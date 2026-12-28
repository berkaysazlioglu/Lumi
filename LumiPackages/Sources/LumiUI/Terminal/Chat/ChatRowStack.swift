import LumiKit
import SwiftUI

/// Chat satırlarının dikey yığını (karar 210): `VStack(alignment: .leading)`
/// gibi yerleşir, ayrıca her satırın nereye konduğunu `ChatRowPositions`'a yazar.
/// Satırlar arası boşluk yığının değil satırındır (karar 214): iki komşuya da
/// bağlıdır (`TerminalChatRhythm`) ve `GapAbove` ile gelir.
///
/// Üste eski mesajlar eklenince (ya da üstteki bir görsel yüklenip boyu
/// değişince) okunan yerin kaymaması için `ChatScrollPin` "ekrandaki satır
/// ne kadar taşındı" sorusunu yanıtlamalıdır; belgenin boyu bunu söylemez —
/// aynı anda alttan satır bırakılıyor ya da yeni mesaj geliyor olabilir.
struct ChatRowStack: Layout {
    let positions: ChatRowPositions

    /// Satırın kimliği; kimliksiz çocuklar (düğmeler, `Working…`) yalnız yerleşir.
    struct RowID: LayoutValueKey {
        static let defaultValue: String? = nil
    }

    /// Satırın üstündeki boşluk (ölçeklenmiş); ilk satırda kullanılmaz.
    struct GapAbove: LayoutValueKey {
        static var defaultValue: CGFloat { Theme.Chat.gap(TerminalChatRhythm.block) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let gaps = subviews.dropFirst().reduce(0) { $0 + $1[GapAbove.self] }
        return CGSize(
            width: proposal.width ?? sizes.map(\.width).max() ?? 0,
            height: sizes.reduce(gaps) { $0 + $1.height }
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var rows: [ChatRowPositions.Row] = []
        rows.reserveCapacity(subviews.count)
        var y: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            if index > 0 { y += subview[GapAbove.self] }
            let proposal = ProposedViewSize(width: bounds.width, height: nil)
            let height = subview.sizeThatFits(proposal).height
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), proposal: proposal)
            if let id = subview[RowID.self] {
                rows.append(ChatRowPositions.Row(id: id, minY: y, maxY: y + height))
            }
            y += height
        }
        positions.update(rows)
    }
}

/// Çizilen satırların yığın içindeki konumları. Yerleşim yazar, `ChatScrollPin`
/// okur; SwiftUI yerleşimi main dışında da koşturabildiği için kilitlidir.
final class ChatRowPositions: @unchecked Sendable {
    struct Row: Equatable {
        let id: String
        let minY: CGFloat
        let maxY: CGFloat
    }

    struct Snapshot: Equatable {
        var rows: [Row] = []
        /// Konumlar her değiştiğinde artar.
        var generation = 0

        func row(id: String) -> Row? { rows.first { $0.id == id } }

        /// `y`'nin altına taşan ilk satır — görünen alanın en üstteki satırı.
        func firstRow(below y: CGFloat) -> Row? {
            let index = partitionIndex { $0.maxY > y }
            return rows.indices.contains(index) ? rows[index] : nil
        }

        /// `y`'den önce başlayan son satır — görünen alanın en alttaki satırı.
        func lastRow(above y: CGFloat) -> Row? {
            let index = partitionIndex { $0.minY >= y } - 1
            return rows.indices.contains(index) ? rows[index] : nil
        }

        /// Satırlar yukarıdan aşağı sıralıdır: koşulu sağlayan ilk indeks.
        private func partitionIndex(where matches: (Row) -> Bool) -> Int {
            var low = 0
            var high = rows.count
            while low < high {
                let middle = (low + high) / 2
                if matches(rows[middle]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
    }

    private let lock = NSLock()
    private var current = Snapshot()

    var snapshot: Snapshot { lock.withLock { current } }

    func update(_ rows: [Row]) {
        lock.withLock {
            guard current.rows != rows else { return }
            current.rows = rows
            current.generation += 1
        }
    }
}
