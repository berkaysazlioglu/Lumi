import AppKit
import LumiKit
import SwiftUI

/// Terminal kartı chat görünümünün token'ları (karar 192, 214): Orca chat'inin
/// koyu teması — nötr koyu zemin, oransal sistem yazısı; vurgu renkle değil
/// parlaklıkla verilir. Lumi'nin lacivert/mor paleti bu yüzeyde kullanılmaz;
/// renkler yalnız burada tanımlanır.
public extension Theme {
    enum Chat {
        // MARK: Renk (karar 214 — Orca chat'inin koyu teması)

        /// Sohbet zemini.
        public static let background = Color(hex: Hex.background)
        /// Kullanıcı balonu, inline kod.
        public static let bubble = Color(hex: 0x2B2B2B)
        public static let composer = Color(hex: 0x272727)
        public static let composerBorder = Color(hex: 0x363636)
        /// Zeminden yükselen yüzey: kuyruk / görev tepsisi, limit kartı.
        public static let surface = Color(hex: 0x262626)
        /// Menü, açılır panel.
        public static let popover = Color(hex: 0x171717)
        /// Kutu ve ayraç çizgisi.
        public static let divider = Color(hex: 0x252525)
        /// Okunan metin.
        public static let textPrimary = Color(hex: Hex.textPrimary)
        /// Başlık, hover, balon metni, kalın yazı.
        public static let textStrong = Color(hex: 0xECECEC)
        /// Yükselen yüzeydeki ikincil metin.
        public static let textSecondary = Color(hex: 0xACACAC)
        /// Zemindeki ikincil metin ve ikonlar.
        public static let textMuted = Color(hex: 0x929292)
        /// Duran eylem düğmeleri.
        public static let textHint = Color(hex: 0x707070)
        /// Gönder / birincil düğme dolgusu.
        public static let accent = Color(hex: Hex.accent)
        public static let accentForeground = Color(hex: 0x171717)
        public static let link = Color(hex: 0x78AFF6)
        public static let codeChip = Color(hex: 0x2B2B2B)
        public static let codeChipText = Color(hex: Hex.textPrimary)
        /// Kod, komut çıktısı, fark.
        public static let codeBlock = Color(hex: 0x1D1D1D)
        public static let codeBorder = Color(hex: 0x242424)
        public static let codeText = Color(hex: 0xCFCFCF)
        public static let quoteBar = Color(hex: 0x363636)
        /// Sohbet satırının hover'ı.
        public static let rowHover = Color(hex: 0x1E1E1E)
        /// Düğme ve menü satırı hover'ı.
        public static let hover = Color(hex: 0x404040)
        public static let menuHover = Color(hex: 0x404040)
        /// Arama eşleşmesi ve aramanın seçili mesajındaki eşleşme.
        public static let findMatch = Color(hex: 0xFACC15).opacity(0.5)
        public static let findCurrentMatch = Color(hex: 0xFB923C).opacity(0.6)
        public static let error = Color(hex: 0xFF6568)
        public static let warning = Color(hex: 0xECC54E)
        public static let success = Color(hex: 0x86EFAC)
        /// `+N` / `−N` sayaçları.
        public static let diffAdded = Color(hex: 0x81B88B)
        public static let diffRemoved = Color(hex: 0xC74E39)
        /// Fark satırı: metin işareti, zemin, satır numarası zemini, değişen karakterler.
        public static let diffAddedRow = Color(hex: 0x262F28)
        public static let diffRemovedRow = Color(hex: 0x351F1B)
        public static let diffAddedGutter = Color(hex: 0x354638)
        public static let diffRemovedGutter = Color(hex: 0x4E2721)
        public static let diffAddedEmphasis = diffAdded.opacity(0.2)
        public static let diffRemovedEmphasis = diffRemoved.opacity(0.2)
        /// Kutulu bildirim (hata, uyarı).
        public static let alertBox = Color(hex: 0x181818)
        /// Açılan alt ajan ayrıntısı.
        public static let detailBox = Color(hex: 0x1F1F1F)
        /// Tablo ve markdown ayracı; alıntının çubuğu.
        public static let tableRule = Color(hex: 0x2A2A2A)
        public static let hoverText = Color(hex: 0xF0F0F0)
        /// Kullanıcı balonunun içindeki inline kod.
        public static let bubbleCodeChip = Color(hex: 0x3F3F3F)
        /// `> [!NOTE]`, `[!IMPORTANT]`, `[!WARNING]` bildirimleri.
        public static let calloutNote = Color(hex: 0x4493F8)
        public static let calloutImportant = Color(hex: 0xAB7DF8)
        public static let calloutWarning = Color(hex: 0xEAB308)
        /// Çalışan ajan / görev.
        public static let working = Color(hex: 0xFDC700)
        /// Cevap bekleyen soru.
        public static let question = Color(hex: 0xFF6900)
        /// Okunmamış satır çizgisi.
        public static let unread = Color(hex: 0x78AFF6)

        /// AppKit metin görünümü (composer) için.
        public enum NS {
            public static let textPrimary = NSColor(hex: 0xECECEC)
            public static let accent = NSColor(hex: Hex.accent)
        }

        public enum Hex {
            public static let background: UInt32 = 0x151515
            public static let textPrimary: UInt32 = 0xD6D6D6
            public static let accent: UInt32 = 0xE5E5E5
        }

        // MARK: Opaklık

        /// Transkripte henüz düşmemiş (bekleyen) balon.
        public static let pendingOpacity = 0.55

        // MARK: Yazı — Orca'nın ölçeği (karar 214)

        /// Sohbetin yazı ayarları. `uiScale` deseni: token'lar her çizimde bunu
        /// okur, tek yazan `apply`'dır; değişince chat görünümleri `Appearance`
        /// kimliğiyle baştan kurulur (`View.chatAppearance`).
        public struct Appearance: Hashable, Sendable {
            public var textSize = 13
            public var codeSize = 12
            public var lineHeight = 1.5
            public var width = TerminalChatPreferences.Width.comfortable

            public init() {}

            public init(_ preferences: TerminalChatPreferences) {
                textSize = preferences.textSize
                codeSize = preferences.codeSize
                lineHeight = preferences.lineHeight
                width = preferences.width
            }

            /// Etiketlerin türediği punto; metin çok büyüse de etiketler 12–20'de kalır.
            fileprivate var labelBase: Double {
                textSize == Appearance().textSize ? 14 : Double(min(max(textSize, 12), 20))
            }
        }

        nonisolated(unsafe) public private(set) static var appearance = Appearance()

        public static func apply(_ preferences: TerminalChatPreferences) {
            appearance = Appearance(preferences)
        }

        /// Okunan metin: mesajlar, etkinlik satırları (13pt).
        public static var bodySize: Typography.Size { Typography.Size(CGFloat(appearance.textSize)) }
        public static var body: Font { Typography.ui(bodySize) }
        /// Saat, sayaç, etiket (12pt).
        public static var metaSize: Typography.Size { label(12) }
        public static var meta: Font { Typography.ui(metaSize) }
        /// Alt yazı (11pt).
        public static var caption: Font { Typography.ui(label(11)) }
        /// Rozet (10pt) — en küçük ayarda da okunur kalır.
        public static var badge: Font { Typography.ui(Typography.Size(max(9, label(10).points))) }
        /// Kod, komut, çıktı, fark (12pt mono).
        public static var codeSize: Typography.Size { Typography.Size(CGFloat(appearance.codeSize)) }
        public static var code: Font { Typography.mono(codeSize) }
        /// Satır başı simgesi; 14pt'lik yuvasında durur.
        public static var icon: Font { Typography.ui(.body) }

        /// Etiket basamakları 14pt'lik arayüz tabanına oranlıdır ve metni aşmaz.
        private static func label(_ points: Double) -> Typography.Size {
            Typography.Size(min(CGFloat(appearance.textSize), CGFloat(appearance.labelBase * points / 14)))
        }

        /// Gövde satırları arasına giren pay: satır yüksekliği (13 × 1,5 → 20)
        /// eksi fontun kendi satırı.
        public static var lineSpacing: CGFloat { leading(bodySize, height: appearance.lineHeight) }
        /// Kod bloğu ve fark (12 / 19,5); çıktı ve komut kutusu daha sıktır (12 / 16).
        public static var codeLineSpacing: CGFloat { leading(codeSize, height: 1.625, isMono: true) }
        public static var outputLineSpacing: CGFloat { leading(codeSize, height: 4.0 / 3, isMono: true) }

        private static func leading(_ size: Typography.Size, height: Double, isMono: Bool = false) -> CGFloat {
            let points = size.scaledPoints
            let font = isMono ? Theme.monoNSFont(size: points) : NSFont.systemFont(ofSize: points)
            let natural = (font.ascender - font.descender + font.leading).rounded(.up)
            return max(0, (points * height).rounded(.up) - natural)
        }

        // MARK: Ölçü

        /// Okuma sütunu, ortalı; composer aynı sütunda.
        public static var columnWidth: CGFloat {
            switch appearance.width {
            case .comfortable: Theme.scaled(736)
            case .wide: Theme.scaled(960)
            case .full: .infinity
            }
        }
        /// Kullanıcı balonunun sütuna oranla en fazla genişliği.
        public static let bubbleWidthRatio = 0.8
        public static var bubbleRadius: CGFloat { Theme.scaled(14) }
        /// Composer'daki ek önizlemesi.
        public static var attachmentSide: CGFloat { Theme.scaled(56) }
        public static var composerMaxLines: Int { 10 }

        // MARK: Karar 196 — ajan kartı, komutlar, arka plan görevleri

        /// Arka plan görev çipinin en fazla genişliği.
        public static var taskChipMaxWidth: CGFloat { Theme.scaled(220) }

        // MARK: Karar 211 — karar kartı, fark, yan soru

        public static var planMaxHeight: CGFloat { Theme.scaled(360) }
        public static var sidePanelWidth: CGFloat { Theme.scaled(440) }
        public static var sidePanelMaxHeight: CGFloat { Theme.scaled(300) }
        public static let panelShadowOpacity = 0.35
        /// Kayan alanların kart yüksekliğine oranla en fazla boyu.
        public static let boundedScrollFraction = 0.4
        /// Kart içi metin alanı.
        public static var fieldMaxLines: Int { 4 }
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
