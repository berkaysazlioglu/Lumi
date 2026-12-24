import LumiKit
import LumiState
import SwiftUI

/// Kullanıcının çalıştırdığı slash komutu (karar 196): sağda, kullanıcı
/// balonuyla aynı zeminde ama mono yazıyla — `/model opus`.
struct TerminalChatCommandRow: View {
    let entry: TerminalChatEntry
    let columnWidth: CGFloat

    var body: some View {
        Text(entry.text)
            .font(Theme.Typography.mono(.body))
            .foregroundStyle(Theme.Chat.textSecondary)
            .lineLimit(3)
            .textSelection(.enabled)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.sm)
            .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.bubbleRadius))
            .frame(maxWidth: columnWidth * Theme.Chat.bubbleWidthRatio, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Command \(entry.text)")
    }
}

/// Yerel komutun çıktısı (`Set model to Opus 5.5`): solda
/// ince çizgili, soluk mono metin. Uzun çıktı katlanır.
struct TerminalChatNoticeRow: View {
    let entry: TerminalChatEntry

    @State private var isExpanded = false

    private var isLong: Bool {
        entry.text.split(whereSeparator: \.isNewline).count > Theme.Chat.noticeCollapsedLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(entry.text)
                .font(Theme.Typography.mono(.label))
                .foregroundStyle(entry.isError ? Theme.Chat.error : Theme.Chat.textSecondary)
                .lineLimit(isExpanded ? nil : Theme.Chat.noticeCollapsedLines)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if isLong {
                TerminalChatDisclosureLink(isExpanded: $isExpanded)
            }
        }
        .padding(.leading, Theme.Spacing.md)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Chat.quoteBar).frame(width: Theme.Stroke.hairline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.isError ? "Command error" : "Command output")
    }
}

/// Komutun tablolu dökümü (karar 212, `/context`): özet kartta durur, uzun
/// araç / skill listeleri istenince açılır.
struct TerminalChatReportRow: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    @State private var isExpanded = false

    var body: some View {
        if let report = entry.report {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                TerminalChatMarkdown(id: entry.id + ":overview", text: report.overview, documents: documents)
                if !report.details.isEmpty {
                    if isExpanded {
                        TerminalChatMarkdown(id: entry.id + ":details", text: report.details, documents: documents)
                    }
                    TerminalChatDisclosureLink(isExpanded: $isExpanded)
                }
            }
            .padding(Theme.Spacing.lg)
            .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.cardRadius))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Command output")
        }
    }
}

/// Sıkıştırma sınırı (karar 196): ortalı ayraç — `Conversation compacted ·
/// 329k → 21k tokens`. Tık, Claude'un devraldığı özeti açar.
struct TerminalChatCompactionRow: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    @Shell private var shell
    @State private var isExpanded: Bool

    init(entry: TerminalChatEntry, documents: TerminalChatDocumentCache, startsExpanded: Bool = false) {
        self.entry = entry
        self.documents = documents
        _isExpanded = State(initialValue: startsExpanded)
    }

    private var compaction: TerminalChatCompaction { entry.compaction ?? TerminalChatCompaction() }
    private var hasSummary: Bool { !(compaction.summary ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.md) {
                rule
                label
                rule
            }
            if isExpanded, let summary = compaction.summary {
                MarkdownBlocksView(
                    blocks: documents.document(id: entry.id + ":summary", text: summary, parser: shell.markdownParser).blocks,
                    context: summaryContext,
                    spacing: Theme.Spacing.md
                )
                .padding(Theme.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.cardRadius))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var rule: some View {
        Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
    }

    @ViewBuilder
    private var label: some View {
        let title = HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "rectangle.compress.vertical")
                .font(Theme.Chat.caption)
                .accessibilityHidden(true)
            Text(TerminalChatFormat.compactionTitle(compaction))
                .font(Theme.Chat.caption.weight(.medium))
                .lineLimit(1)
            if hasSummary {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(Theme.Typography.ui(.caption, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .fixedSize()
        if hasSummary {
            Button {
                withAnimation(Theme.Motion.standardEase) { isExpanded.toggle() }
            } label: {
                title
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, Theme.Spacing.xxs)
            }
            .buttonStyle(HoverButtonStyle(
                foreground: Theme.Chat.textMuted,
                hoverForeground: Theme.Chat.textPrimary,
                background: .clear,
                hoverBackground: Theme.Chat.hover,
                cornerRadius: Theme.Radius.md
            ))
            .accessibilityHint(isExpanded ? "Hide summary" : "Show summary")
        } else {
            title.foregroundStyle(Theme.Chat.textMuted)
        }
    }

    private var summaryContext: MarkdownRenderContext {
        var context = MarkdownRenderContext(highlighter: shell.highlighter)
        context.size = .body
        context.style = .chat
        return context
    }
}

#if DEBUG
#Preview("Terminal chat harness rows") {
    let shell = ShellContext.preview()
    return VStack(spacing: 22) {
        TerminalChatCommandRow(
            entry: TerminalChatEntry(id: "c", author: .user, text: "/model opus", timestamp: .now, kind: .command),
            columnWidth: 820
        )
        TerminalChatNoticeRow(
            entry: TerminalChatEntry(
                id: "n", author: .assistant, text: "Set model to Opus 5.5 and saved as your default",
                timestamp: .now, kind: .notice
            )
        )
        TerminalChatCompactionRow(
            entry: TerminalChatEntry(
                id: "k", author: .assistant, text: "", timestamp: .now, kind: .compaction,
                compaction: TerminalChatCompaction(
                    trigger: .manual, preTokens: 328_854, postTokens: 21_027, summary: "1. Primary Request…"
                )
            ),
            documents: TerminalChatDocumentCache()
        )
    }
    .padding(32)
    .frame(width: 900)
    .background(Theme.Chat.background)
    .environment(\.shell, shell)
}
#endif
