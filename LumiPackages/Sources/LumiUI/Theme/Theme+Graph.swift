import CoreGraphics
import LumiKit
import SwiftUI

/// Commit graph'ının ölçü ve renk token'ları (karar 40).
///
/// Ölçüler `var` + `Theme.scaled`'dir (karar 61): satır yüksekliği
/// (`compactRowHeight`, `Row.commit`) zoom'la büyürken lane adımı, düğüm ve
/// rozet tavanı `let` olarak %100'de donuyordu — %200'de graph sıkışıyor,
/// eğriler bozuluyor, ref rozeti kırpılıyordu.
///
/// Ölçüler Orca'nın swimlane SVG'sinden alınır; renkler Lumi paletinden
/// seçilir. `laneColors` sırası `CommitGraph`in palet indeksleriyle BİREBİR
/// eşleşir: indeks 0 checkout edilmiş branch'e ayrılmıştır
/// (`CommitGraph.currentBranchColor`).
public extension Theme {
    enum Graph {
        /// 11pt — iki lane arasındaki yatay adım (Orca `SWIMLANE_WIDTH`).
        public static var laneWidth: CGFloat { Theme.scaled(11) }
        /// 3.5pt — commit düğümü yarıçapı (Orca `CIRCLE_RADIUS`).
        public static var nodeRadius: CGFloat { Theme.scaled(3.5) }
        /// 5pt — lane kayarken kullanılan yumuşatma yarıçapı.
        public static var curveRadius: CGFloat { Theme.scaled(5) }
        /// HEAD halkasının ve merge iç deliğinin düğüm yarıçapına eklediği pay.
        public static var ringInset: CGFloat { Theme.scaled(3) }
        /// 96pt — kayan (marquee) ref rozetinin tavanı (karar 46 eki): rozet
        /// bundan geniş olamaz, uzun ad rozet içinde kayar, yorum yer bulur.
        public static var refBadgeMaxWidth: CGFloat { Theme.scaled(96) }
        /// Rozet marquee'sinin döngü aralığı: metin bir tur attıktan sonra bu
        /// kadar boşluk bırakılır (`MarqueeText.trailingGap`in dar rozet sürümü).
        public static var refBadgeMarqueeGap: CGFloat { Theme.scaled(24) }

        /// 5 basamaklı lane paleti. 0 = checkout edilmiş branch (mor vurgu).
        public static let laneColors: [Color] = [
            Theme.accentPrimary,
            Theme.accentCyan,
            Theme.success,
            Theme.warning,
            Theme.graphPink,
        ]

        /// Upstream (ör. `origin/main`) lane'i ve rozeti — dönen paletten
        /// ayrışan turuncu (Orca `git-graph-remote-ref` rolü).
        public static let remoteRefColor = Theme.graphOrange

        /// Sınır (Incoming/Outgoing) düğümünün kesikli halka deseni (Orca `4 2`).
        public static var boundaryDash: [CGFloat] { [Theme.scaled(4), Theme.scaled(2)] }
        /// Hover kartının açılma gecikmesi — satırların üstünden geçerken kart
        /// yanıp sönmesin.
        public static let hoverCardDelay: Duration = .milliseconds(450)
        /// 26pt — tek satırlık Git history satırı (Orca `min-h-[26px]`); lane
        /// segmenti de bu yükseklikte çizilir.
        public static var compactRowHeight: CGFloat { Theme.scaled(26) }
        /// 320pt — hover kartının tavan genişliği (Orca `76ch`'ın dar panel hâli).
        public static var hoverCardMaxWidth: CGFloat { Theme.scaled(320) }

        /// Palet indeksi → renk; indeks taşarsa başa döner (model ve tema
        /// paleti aynı boyda olmalı, ama UI asla çökmez).
        public static func laneColor(_ index: Int) -> Color {
            if index == CommitGraph.remoteRefColor { return remoteRefColor }
            guard !laneColors.isEmpty else { return Theme.accentPrimary }
            return laneColors[((index % laneColors.count) + laneColors.count) % laneColors.count]
        }

        /// Kolon genişliği: satırlar arası hizalama için TÜM satırlarda aynı
        /// lane sayısı kullanılır, yoksa mesajlar satır satır kayardı.
        public static func columnWidth(laneCount: Int) -> CGFloat {
            laneWidth * CGFloat(max(laneCount, 1) + 1)
        }
    }

    /// Paletin beşinci lane tonu — yalnız graph'ta kullanılır.
    static let graphPink = Color(hex: 0xF472B6)
    /// Upstream lane tonu — yalnız graph'ta kullanılır.
    static let graphOrange = Color(hex: 0xFB923C)
}

#if DEBUG
extension Theme.Graph {
    /// Lint/test: model paleti ile tema paleti aynı boyda mı?
    static var paletteMatchesModel: Bool { laneColors.count == CommitGraph.paletteSize }
}
#endif
