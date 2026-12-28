import LumiKit
import SwiftUI

/// Sohbetin markdown dili (karar 214): başlıklar düz ve çizgisiz, inline kod
/// küçük gri çip, alıntı ince çubuk + soluk metin, tablo yuvarlak tek çerçeve.
extension MarkdownStyle {
    static var chat: MarkdownStyle {
        var style = MarkdownStyle(
            text: Theme.Chat.textPrimary,
            secondaryText: Theme.Chat.textSecondary,
            proseLineSpacing: Theme.Chat.lineSpacing,
            headingAccent: Theme.Chat.textPrimary,
            showsHeadingRule: false,
            rule: Theme.Chat.tableRule,
            link: Theme.Chat.link,
            bullet: Theme.Chat.textPrimary,
            checkbox: Theme.Chat.textSecondary,
            inlineCode: Theme.Chat.codeChipText,
            inlineCodeBackground: Theme.Chat.codeChip,
            codeBlockBackground: Theme.Chat.codeBlock,
            codeBlockBorder: Theme.Chat.codeBorder,
            codeLanguage: Theme.Chat.textMuted,
            quoteBar: Theme.Chat.quoteBar,
            quoteBarWidth: Theme.scaled(2),
            tableRules: .rounded,
            tableHeaderBackground: Theme.Chat.detailBox,
            tableRowBackground: .clear,
            tableStripeBackground: .clear
        )
        style.rhythm = .chat
        style.proseInset = Theme.Chat.lineSpacing / 2
        style.strongText = Theme.Chat.textStrong
        style.inlineCodeInheritsText = true
        style.usesCodeChips = true
        style.linkUnderline = Theme.Chat.link.opacity(linkUnderlineOpacity)
        style.inlineCodeSize = Theme.Chat.codeSize
        style.usesChatHeadings = true
        style.usesChatCodeBlock = true
        style.showsCallouts = true
        style.listMarkerWidth = Theme.scaled(12)
        style.listMarkerGap = Theme.Spacing.md
        return style
    }

    private static let linkUnderlineOpacity = 0.4

    /// Kullanıcı balonu: kalın yazı ayrı renk almaz, çip balondan açık durur.
    static var chatBubble: MarkdownStyle {
        var style = chat
        style.text = Theme.Chat.textStrong
        style.bullet = Theme.Chat.textStrong
        style.strongWeight = .semibold
        style.strongText = nil
        style.inlineCodeBackground = Theme.Chat.bubbleCodeChip
        return style
    }

    /// Düşünce: başlık, link ve kod dahil her şey soluk.
    static var chatMuted: MarkdownStyle {
        var style = chat
        style.text = Theme.Chat.textMuted
        style.secondaryText = Theme.Chat.textMuted
        style.bullet = Theme.Chat.textMuted
        style.link = Theme.Chat.textMuted
        style.linkUnderline = nil
        style.strongWeight = .semibold
        style.strongText = nil
        return style
    }
}

extension MarkdownRenderContext {
    @MainActor
    static func chat(
        _ highlighter: any SyntaxHighlighting, highlight: MarkdownTextHighlight? = nil, memoryKey: String? = nil,
        style: MarkdownStyle = .chat
    ) -> MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: highlighter)
        context.size = Theme.Chat.bodySize
        context.style = style
        context.highlight = highlight
        context.memoryKey = memoryKey
        return context
    }

    @MainActor
    static func chatBubble(
        _ highlighter: any SyntaxHighlighting, highlight: MarkdownTextHighlight?, memoryKey: String
    ) -> MarkdownRenderContext {
        var context = chat(highlighter, highlight: highlight, memoryKey: memoryKey, style: .chatBubble)
        context.fillsWidth = false
        context.keepsLineBreaks = true
        return context
    }
}

/// Sohbet markdown'ının ölçüleri: CSS'in çöken marjları gibi iki bloğun
/// istediği boşlukların büyüğü geçerlidir.
enum MarkdownChatRhythm {
    static var listItemGap: CGFloat { Theme.scaled(3) }

    private static let headingScales = [1: 1.286, 2: 1.143, 3: 1.071]

    static func headingSize(_ level: Int, base: Theme.Typography.Size) -> Theme.Typography.Size {
        Theme.Typography.Size(base.points * (headingScales[level] ?? 1))
    }

    /// Blok başına üst boşluk; ilk blokta sıfır.
    static func gaps(_ blocks: [MarkdownBlock], isNested: Bool) -> [CGFloat] {
        blocks.indices.map { index in
            guard index > 0 else { return 0 }
            let above = blocks[index - 1]
            let below = blocks[index]
            if isNested, case .list = below { return listItemGap }
            // Kalın tek satır, ardından bir blok geliyorsa başlık gibi durur.
            let isTitle = isBoldLine(below) && index < blocks.count - 1 && !isBoldLine(above) && !isHeading(above)
            let top = isTitle ? headingTop : margins(below).top
            return Theme.scaled(max(margins(above).bottom, top))
        }
    }

    private static let headingTop: Double = 20

    private static func margins(_ block: MarkdownBlock) -> (top: Double, bottom: Double) {
        switch block {
        case .heading: (headingTop, 10)
        case .paragraph, .list, .html: (10, 10)
        case .blockQuote, .codeBlock, .table: (12, 12)
        case .thematicBreak: (16, 16)
        }
    }

    private static func isHeading(_ block: MarkdownBlock) -> Bool {
        if case .heading = block { return true }
        return false
    }

    private static func isBoldLine(_ block: MarkdownBlock) -> Bool {
        guard case .paragraph(let inlines) = block, inlines.count == 1, case .strong = inlines[0] else { return false }
        return true
    }
}

/// `> [!NOTE]` bildirimi: renkli çubuk + simgeli başlık, gövdesi düz metin.
struct TerminalChatCallout: View {
    let callout: MarkdownCallout
    let context: MarkdownRenderContext

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.lg) {
            Rectangle().fill(color).frame(width: context.style.quoteBarWidth)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: icon).font(Theme.Chat.icon).accessibilityHidden(true)
                    Text(callout.kind.title).font(Theme.Chat.body.weight(.medium))
                }
                .foregroundStyle(color)
                MarkdownBlocksView(blocks: callout.blocks, context: context)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var icon: String {
        switch callout.kind {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    private var color: Color {
        switch callout.kind {
        case .note: Theme.Chat.calloutNote
        case .tip: Theme.Chat.success
        case .important: Theme.Chat.calloutImportant
        case .warning: Theme.Chat.calloutWarning
        case .caution: Theme.Chat.error
        }
    }
}
