import LumiKit
import SwiftUI

/// Chat satırı (karar 154, 192 — Claude desktop app dili): kullanıcı sağda koyu
/// gri balon (görseller balonun üstünde), Claude solda balonsuz markdown,
/// araç çağrıları soluk tek satır. Hover'da altta saat + kopyala.
struct TerminalChatRow: View {
    let entry: TerminalChatEntry
    let highlight: MarkdownTextHighlight?
    let isCurrentMatch: Bool
    let documents: TerminalChatDocumentCache
    /// Okuma sütununun genişliği — balon bunun en fazla %75'i.
    let columnWidth: CGFloat

    @Shell private var shell

    var body: some View {
        switch entry.kind {
        case .tools:
            TerminalChatToolRow(entry: entry)
        case .message:
            message
        case .agent:
            TerminalChatAgentCard(entry: entry, documents: documents)
        case .command:
            TerminalChatCommandRow(entry: entry, columnWidth: columnWidth)
        case .notice:
            TerminalChatNoticeRow(entry: entry)
        case .compaction:
            TerminalChatCompactionRow(entry: entry, documents: documents)
        }
    }

    private var isUser: Bool { entry.author == .user }

    private var message: some View {
        HoverReader { isHovering in
            VStack(alignment: isUser ? .trailing : .leading, spacing: Theme.Spacing.sm) {
                if isUser { userMessage } else { assistantMessage }
                footer.opacity(isHovering && !entry.isPending ? 1 : 0)
            }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            .contentShape(Rectangle())
        }
        .opacity(entry.isPending ? Theme.Chat.pendingOpacity : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isUser ? (entry.isPending ? "You, sending" : "You") : "Claude")
    }

    // MARK: - Kullanıcı

    @ViewBuilder
    private var userMessage: some View {
        if !entry.images.isEmpty {
            TerminalChatImageGrid(
                images: entry.images,
                maxWidth: Theme.Chat.userImageSide,
                maxHeight: Theme.Chat.userImageSide,
                badges: entry.inlineImageNumbers
            )
            .frame(maxWidth: columnWidth * Theme.Chat.bubbleWidthRatio, alignment: .trailing)
        }
        if !entry.text.isEmpty {
            Text(userText)
                .lineSpacing(Theme.Chat.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.md)
                .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.bubbleRadius))
                .overlay { matchRing(cornerRadius: Theme.Chat.bubbleRadius) }
                // Kısa mesaj içeriği kadar; uzun mesaj sütunun %75'inde sarılır.
                .frame(maxWidth: columnWidth * Theme.Chat.bubbleWidthRatio, alignment: .trailing)
        }
    }

    private var userText: AttributedString {
        var text = AttributedString(entry.text)
        text.font = Theme.Chat.body
        text.foregroundColor = Theme.Chat.textPrimary
        return highlight?.apply(to: text) ?? text
    }

    // MARK: - Claude

    private var assistantMessage: some View {
        MarkdownBlocksView(
            blocks: documents.document(for: entry, parser: shell.markdownParser).blocks,
            context: context,
            spacing: Theme.Spacing.lg
        )
        .padding(isCurrentMatch ? Theme.Spacing.sm : 0)
        .overlay { matchRing(cornerRadius: Theme.Radius.lg) }
    }

    private var context: MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: shell.highlighter)
        context.size = Theme.Chat.bodySize
        context.style = .chat
        context.highlight = highlight
        context.showsCodeCopy = true
        return context
    }

    // MARK: - Ortak

    /// Aramanın seçili balonu ince sarı çerçeve alır.
    @ViewBuilder
    private func matchRing(cornerRadius: CGFloat) -> some View {
        if isCurrentMatch {
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(Theme.Chat.matchRing, lineWidth: Theme.Stroke.graph)
                .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if let timestamp = entry.timestamp {
                Text(timestamp, format: .dateTime.hour().minute())
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
            CopyIconButton(text: entry.copyText, label: "Copy message")
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }
}

/// Chat yüzeyindeki ikon butonlarının sıcak gri tonları.
enum TerminalChatPalette {
    static var iconTint: IconButtonTint {
        IconButtonTint(
            rest: Theme.Chat.textMuted,
            hover: Theme.Chat.textPrimary,
            hoverBackground: Theme.Chat.hover,
            fill: Theme.Chat.accent
        )
    }
}

/// Satır başına parse edilmiş markdown — satır her yeniden çizildiğinde
/// (hover, arama) aynı metin yeniden parse edilmesin.
@MainActor
final class TerminalChatDocumentCache {
    private var documents: [String: (text: String, document: MarkdownDocument)] = [:]

    func document(for entry: TerminalChatEntry, parser: any MarkdownParsing) -> MarkdownDocument {
        document(id: entry.id, text: entry.text, parser: parser)
    }

    /// Satırın gövdesi dışındaki markdown'lar (ajan raporu, sıkıştırma özeti).
    func document(id: String, text: String, parser: any MarkdownParsing) -> MarkdownDocument {
        if let cached = documents[id], cached.text == text { return cached.document }
        let document = parser.parse(text)
        documents[id] = (text, document)
        return document
    }
}

#if DEBUG
#Preview("Terminal chat rows") {
    let shell = ShellContext.preview()
    return VStack(spacing: 22) {
        TerminalChatRow(
            entry: TerminalChatEntry(id: "u", author: .user, text: "Bu ekranı **düzelt**", timestamp: .now),
            highlight: nil, isCurrentMatch: false, documents: TerminalChatDocumentCache(), columnWidth: 820
        )
        TerminalChatRow(
            entry: TerminalChatEntry(
                id: "a", author: .assistant,
                text: "Tamam. `TerminalChatView` dosyasına bakıyorum:\n\n| Dosya | Durum |\n|---|---|\n| a.swift | ok |\n\n> not",
                timestamp: .now
            ),
            highlight: nil, isCurrentMatch: false, documents: TerminalChatDocumentCache(), columnWidth: 820
        )
        TerminalChatRow(
            entry: TerminalChatEntry(
                id: "t", author: .assistant, text: "", timestamp: .now, kind: .tools,
                tools: [
                    TerminalChatToolCall(id: "1", name: "Bash", label: "swift build"),
                    TerminalChatToolCall(id: "2", name: "Read", label: "1.png", isError: true),
                ]
            ),
            highlight: nil, isCurrentMatch: false, documents: TerminalChatDocumentCache(), columnWidth: 820
        )
    }
    .padding(32)
    .frame(width: 900)
    .background(Theme.Chat.background)
    .environment(\.shell, shell)
}
#endif
