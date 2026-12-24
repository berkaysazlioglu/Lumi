import AppKit
import SwiftUI

/// Terminal kartı chat görünümünün token'ları (karar 192): Claude desktop
/// app'in koyu teması — nötr, çok koyu gri zemin, koyu gri balonlar, oransal
/// sistem yazısı ve terrakota vurgu. Lumi'nin lacivert/mor paleti bu yüzeyde
/// kullanılmaz; renkler yalnız burada tanımlanır.
public extension Theme {
    enum Chat {
        // MARK: Renk

        public static let background = Color(hex: Hex.background)
        public static let bubble = Color(hex: 0x262624)
        public static let composer = Color(hex: 0x2B2B29)
        public static let composerBorder = Color(hex: 0x3A3A37)
        public static let textPrimary = Color(hex: Hex.textPrimary)
        public static let textSecondary = Color(hex: 0xB7B7B2)
        public static let textMuted = Color(hex: 0x8C8C88)
        /// Gönder butonu — Claude terrakotası.
        public static let accent = Color(hex: Hex.accent)
        public static let accentForeground = Color(hex: 0xFFFFFF)
        public static let link = Color(hex: 0xD97757)
        public static let codeChip = Color(hex: 0x323230)
        public static let codeChipText = Color(hex: 0xE4E4E1)
        public static let codeBlock = Color(hex: 0x212120)
        public static let divider = Color(hex: 0x34342F)
        public static let quoteBar = Color(hex: 0x4A4A46)
        /// Hover zemini (araç satırı, ikon butonları).
        public static let hover = Color(hex: 0x2F2F2D)
        /// Açılır menü satırının hover'ı: menü zemini `composer`'dır, `hover`
        /// onun üstünde seçilmiyor.
        public static let menuHover = Color(hex: 0x3D3D3A)
        /// Aramanın seçili balonu.
        public static let matchRing = Color(hex: 0xE3B341)
        public static let error = Color(hex: 0xE5735F)
        /// Biten ajan / arka plan görevi.
        public static let success = Color(hex: 0x7FB77E)

        /// AppKit metin görünümü (composer) için.
        public enum NS {
            public static let textPrimary = NSColor(hex: Hex.textPrimary)
            public static let accent = NSColor(hex: Hex.accent)
        }

        public enum Hex {
            public static let background: UInt32 = 0x1A1A19
            public static let textPrimary: UInt32 = 0xECECEA
            public static let accent: UInt32 = 0xC6613F
        }

        // MARK: Opaklık

        /// Transkripte henüz düşmemiş (bekleyen) balon.
        public static let pendingOpacity = 0.55
        public static let disabledSendOpacity = 0.35

        // MARK: Yazı

        /// Gövde puntosu: 15pt oransal sistem yazısı (Claude app ≈ 15–16pt).
        public static var bodySize: Typography.Size { .title }
        public static var body: Font { Typography.ui(bodySize) }
        /// Saat, araç satırı, ipuçları.
        public static var meta: Font { Typography.ui(.body) }
        public static var caption: Font { Typography.ui(.label) }
        /// Gövde satır aralığı — ferah okuma.
        public static var lineSpacing: CGFloat { Theme.scaled(5) }

        // MARK: Ölçü

        /// Okuma sütunu (Claude app gibi dar ve ortalı); composer aynı sütunda.
        public static var columnWidth: CGFloat { Theme.scaled(820) }
        /// Kullanıcı balonunun sütuna oranla en fazla genişliği.
        public static let bubbleWidthRatio = 0.75
        public static var bubbleRadius: CGFloat { Theme.scaled(18) }
        public static var composerRadius: CGFloat { Theme.scaled(20) }
        public static var imageRadius: CGFloat { Theme.scaled(12) }
        public static var messageSpacing: CGFloat { Theme.scaled(22) }
        /// Kullanıcı ekinin küçük resminin uzun kenarı.
        public static var userImageSide: CGFloat { Theme.scaled(220) }
        /// Araç görselinin en fazla genişliği / yüksekliği.
        public static var toolImageWidth: CGFloat { Theme.scaled(440) }
        public static var toolImageHeight: CGFloat { Theme.scaled(320) }
        /// Composer'daki ek önizlemesi.
        public static var attachmentSide: CGFloat { Theme.scaled(56) }
        /// Gönder / Stop / `+` butonlarının çapı.
        public static var composerButtonSide: CGFloat { Theme.scaled(30) }
        public static var composerMaxLines: Int { 10 }

        // MARK: Karar 196 — ajan kartı, komutlar, arka plan görevleri

        public static var cardRadius: CGFloat { Theme.scaled(12) }
        /// `/` menüsünün en fazla yüksekliği (sonra kayar).
        public static var slashMenuMaxHeight: CGFloat { Theme.scaled(248) }
        /// Arka plan görev çipinin en fazla genişliği.
        public static var taskChipMaxWidth: CGFloat { Theme.scaled(220) }
        /// Katlanmış araç çıktısı / komut çıktısı / ajan prompt'u satır sınırları.
        public static let outputCollapsedLines = 12
        public static let noticeCollapsedLines = 8
        public static let promptCollapsedLines = 6

        // MARK: Karar 211 — karar kartı, fark, yan soru

        /// Kartta gösterilen komutun / farkın ve planın en fazla yüksekliği.
        public static var decisionDetailMaxHeight: CGFloat { Theme.scaled(220) }
        public static var planMaxHeight: CGFloat { Theme.scaled(360) }
        public static var diffGutterWidth: CGFloat { Theme.scaled(34) }
        public static var sidePanelWidth: CGFloat { Theme.scaled(440) }
        public static var sidePanelMaxHeight: CGFloat { Theme.scaled(300) }
        public static let panelShadowOpacity = 0.35
        /// Kayan alanların kart yüksekliğine oranla en fazla boyu.
        public static let boundedScrollFraction = 0.4
        /// Kart içi metin alanı.
        public static var fieldMaxLines: Int { 4 }
        /// Context halkasının çapı ve uyarı eşikleri.
        public static var contextRingSide: CGFloat { Theme.scaled(14) }
        public static let contextWarningFraction = 0.7
        public static let contextCriticalFraction = 0.9
    }
}

private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
