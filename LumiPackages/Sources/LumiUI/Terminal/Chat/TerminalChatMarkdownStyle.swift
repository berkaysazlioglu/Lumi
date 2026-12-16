import SwiftUI

/// Claude desktop app'in markdown dili (karar 192): başlıklar düz ve çizgisiz,
/// inline kod küçük gri çip, alıntı solda kalın çubuk + soluk metin, tablolar
/// yalnız satır arası ince çizgilerle.
extension MarkdownStyle {
    static var chat: MarkdownStyle {
        MarkdownStyle(
            text: Theme.Chat.textPrimary,
            secondaryText: Theme.Chat.textSecondary,
            proseLineSpacing: Theme.Chat.lineSpacing,
            headingAccent: Theme.Chat.textPrimary,
            showsHeadingRule: false,
            rule: Theme.Chat.divider,
            link: Theme.Chat.link,
            bullet: Theme.Chat.textSecondary,
            checkbox: Theme.Chat.accent,
            inlineCode: Theme.Chat.codeChipText,
            inlineCodeBackground: Theme.Chat.codeChip,
            codeBlockBackground: Theme.Chat.codeBlock,
            codeBlockBorder: Theme.Chat.composerBorder,
            codeLanguage: Theme.Chat.textMuted,
            quoteBar: Theme.Chat.quoteBar,
            quoteBarWidth: Theme.scaled(4),
            tableRules: .rowDividers,
            tableHeaderBackground: .clear,
            tableRowBackground: .clear,
            tableStripeBackground: .clear
        )
    }
}
