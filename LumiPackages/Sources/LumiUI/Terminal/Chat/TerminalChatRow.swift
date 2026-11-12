import LumiKit
import SwiftUI

/// Tek chat balonu (karar 152): kullanıcı sağda dolgulu balon, Claude solda
/// markdown. Hover'da altta saat + kopyala.
struct TerminalChatRow: View {
    /// Kullanıcı balonunun en fazla genişliği — dar balon hızlı kaydırırken
    /// sağ kenarda ayrı bir şerit olarak seçilir.
    private static var userBubbleMaxWidth: CGFloat { Theme.scaled(520) }
    private static let matchRingOpacity = 0.9

    let entry: TerminalChatEntry
    let highlight: MarkdownTextHighlight?
    let isCurrentMatch: Bool
    let documents: TerminalChatDocumentCache

    @Shell private var shell

    var body: some View {
        HoverReader { isHovering in
            VStack(alignment: entry.author == .user ? .trailing : .leading, spacing: Theme.Spacing.xs) {
                message
                footer.opacity(isHovering ? 1 : 0)
            }
            .frame(maxWidth: .infinity, alignment: entry.author == .user ? .trailing : .leading)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.author == .user ? "You" : "Claude")
    }

    @ViewBuilder
    private var message: some View {
        switch entry.author {
        case .user:
            Text(userText)
                .lineSpacing(Theme.Spacing.xs)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.md)
                // Dolu accent zemin: kaydırırken kendi mesajların göze çarpar.
                .background(Theme.accentDeep)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                .overlay { matchRing }
                // Kısa mesaj içeriği kadar; uzun mesaj bu genişlikte sarılır.
                .frame(maxWidth: Self.userBubbleMaxWidth, alignment: .trailing)
        case .assistant:
            MarkdownBlocksView(
                blocks: documents.document(for: entry, parser: shell.markdownParser).blocks,
                context: context
            )
            .padding(.horizontal, isCurrentMatch ? Theme.Spacing.md : 0)
            .padding(.vertical, isCurrentMatch ? Theme.Spacing.sm : 0)
            .overlay { matchRing }
        }
    }

    private var context: MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: shell.highlighter)
        context.highlight = highlight
        context.showsCodeCopy = true
        return context
    }

    private var userText: AttributedString {
        var text = AttributedString(entry.text)
        text.font = Theme.Typography.ui(.base)
        text.foregroundColor = Color.white
        return highlight?.apply(to: text) ?? text
    }

    /// Aramanın seçili balonu sarı çerçeve alır.
    @ViewBuilder
    private var matchRing: some View {
        if isCurrentMatch {
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .stroke(Theme.warning.opacity(Self.matchRingOpacity), lineWidth: Theme.Stroke.graph)
                .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if let timestamp = entry.timestamp {
                Text(timestamp, format: .dateTime.hour().minute())
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
            }
            CopyIconButton(text: entry.text, label: "Copy message")
        }
    }
}
