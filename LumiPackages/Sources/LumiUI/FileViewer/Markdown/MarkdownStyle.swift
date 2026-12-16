import SwiftUI

/// Markdown render'ının renk ve çizgi seçenekleri (karar 192). Varsayılan
/// `.document` FileViewer'ın GitHub düzenidir (karar 109) ve değişmez; chat
/// görünümü `.chat` ile Claude desktop app diline geçer — render ağacı
/// fork'lanmaz, yalnız bu değerler farklıdır.
struct MarkdownStyle {
    enum TableRules {
        /// Her hücre çerçeveli, başlık zeminli, satırlar zebra (GitHub).
        case grid
        /// Yalnız satır arası ince çizgiler; kutu ve zemin yok (Claude app).
        case rowDividers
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

    /// FileViewer / Tasks — önceki sabit değerlerin birebir aynısı.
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
