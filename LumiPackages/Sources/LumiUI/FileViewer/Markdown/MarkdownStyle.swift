import SwiftUI

/// Markdown render'ının renk ve çizgi seçenekleri (karar 192). Varsayılan
/// `.document` FileViewer'ın GitHub düzenidir (karar 109) ve değişmez; chat
/// görünümü `.chat` ile kendi diline geçer — render ağacı fork'lanmaz, yalnız
/// bu değerler farklıdır.
struct MarkdownStyle {
    enum TableRules {
        /// Her hücre çerçeveli, başlık zeminli, satırlar zebra (GitHub).
        case grid
        /// Yuvarlak köşeli tek çerçeve, hücreler arasında tek ince çizgi (chat).
        case rounded
    }

    /// Karar 214: bloklar arası boşluk.
    enum Rhythm {
        /// Her blok arasında aynı (`MarkdownBlocksView.spacing`).
        case uniform
        /// İki bloğun türüne göre (`MarkdownChatRhythm`).
        case chat
    }

    var text: Color
    var secondaryText: Color
    /// Paragraf satır aralığı.
    var proseLineSpacing: CGFloat
    /// H1/H2 rengi.
    var headingAccent: Color
    /// H1/H2 altındaki çizgi.
    var showsHeadingRule: Bool
    var rule: Color
    var link: Color
    var bullet: Color
    var checkbox: Color
    var inlineCode: Color
    var inlineCodeBackground: Color
    var codeBlockBackground: Color
    var codeBlockBorder: Color
    var codeLanguage: Color
    var quoteBar: Color
    var quoteBarWidth: CGFloat
    var tableRules: TableRules
    var tableHeaderBackground: Color
    var tableRowBackground: Color
    var tableStripeBackground: Color

    // MARK: Karar 214 — chat düzeni; varsayılanlar `.document`'ın davranışıdır

    var rhythm = Rhythm.uniform
    /// Satır payının uçlara düşen yarısı: tek satırlık metin de satır yüksekliğinde durur.
    var proseInset: CGFloat = 0
    /// Kalın yazının rengi (başlık, link ve tablo başlığında uygulanmaz); `nil` = metnin rengi.
    var strongText: Color?
    var strongWeight = Font.Weight.bold
    /// Inline kod çevresindeki metnin rengini alır (`inlineCode` kullanılmaz).
    var inlineCodeInheritsText = false
    var usesCodeChips = false
    var linkUnderline: Color?
    /// `nil` = metinden bir basamak küçük.
    var inlineCodeSize: Theme.Typography.Size?
    var usesChatHeadings = false
    /// Dil etiketi, satır sarma ve kopyala düğmeli kod bloğu (`TerminalChatCodeBlock`).
    var usesChatCodeBlock = false
    /// `> [!NOTE]` alıntısı renkli bildirim olur.
    var showsCallouts = false
    /// Madde işaretinin sütunu; `nil` = GitHub girintisi.
    var listMarkerWidth: CGFloat?
    /// Madde işareti ile metin arası; `nil` = 4pt.
    var listMarkerGap: CGFloat?

    /// FileViewer — önceki sabit değerlerin birebir aynısı.
    static var document: MarkdownStyle {
        MarkdownStyle(
            text: Theme.textPrimary,
            secondaryText: Theme.textSecondary,
            proseLineSpacing: Theme.Spacing.xs,
            headingAccent: Theme.accentPrimary,
            showsHeadingRule: true,
            rule: Theme.border,
            link: Theme.accentPrimary,
            bullet: Theme.accentCyan,
            checkbox: Theme.accentPrimary,
            inlineCode: Theme.accentCyan,
            inlineCodeBackground: Theme.bgElevated,
            codeBlockBackground: Theme.bgDeep,
            codeBlockBorder: Theme.border,
            codeLanguage: Theme.textMuted,
            quoteBar: Theme.accentPrimary.opacity(documentQuoteBarOpacity),
            quoteBarWidth: Theme.scaled(3),
            tableRules: .grid,
            tableHeaderBackground: Theme.bgElevated,
            tableRowBackground: Theme.bgSurface,
            tableStripeBackground: Theme.bgDeep.opacity(documentStripeOpacity)
        )
    }

    private static let documentQuoteBarOpacity = 0.5
    private static let documentStripeOpacity = 0.5
}
