import LumiKit
import LumiState
import SwiftUI

/// Kullanıcının çalıştırdığı slash komutu (karar 196): sağda, kullanıcı
/// balonuyla aynı zeminde ama mono yazıyla — `/model opus`.
struct TerminalChatCommandRow: View {
    let entry: TerminalChatEntry
    let columnWidth: CGFloat

    private static let lineLimit = 3

    var body: some View {
        Text(entry.text)
            .font(Theme.Chat.code)
            .chatLeading()
            .foregroundStyle(Theme.Chat.textStrong)
            .lineLimit(Self.lineLimit)
            .textSelection(.enabled)
            .padding(.horizontal, Theme.Chat.bubblePaddingX)
            .padding(.vertical, Theme.Spacing.sm)
            .background(Theme.Chat.bubble, in: RoundedRectangle(cornerRadius: Theme.Chat.bubbleRadius))
            .frame(maxWidth: columnWidth * Theme.Chat.bubbleWidthRatio, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Command \(entry.text)")
    }
}

/// Yerel komutun çıktısı (`Set model to Opus 5.5`): kutusuz mono metin; uzun
/// çıktı katlanır.
struct TerminalChatNoticeRow: View {
    let entry: TerminalChatEntry

    private static let collapsedLines = 8

    private var isLong: Bool { entry.text.lazy.filter(\.isNewline).count >= Self.collapsedLines }

    var body: some View {
        TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(entry.text)
                    .font(Theme.Chat.code)
                    .lineSpacing(Theme.Chat.outputLineSpacing)
                    .foregroundStyle(entry.isError ? Theme.Chat.error : Theme.Chat.textMuted)
                    .lineLimit(isOpen.wrappedValue ? nil : Self.collapsedLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if isLong { TerminalChatShowMoreButton(isOpen: isOpen) }
            }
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

    @Shell private var shell

    var body: some View {
        if let report = entry.report {
            TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    markdown(report.overview, part: "overview")
                    if !report.details.isEmpty {
                        if isOpen.wrappedValue {
                            markdown(report.details, part: "details")
                        }
                        TerminalChatShowMoreButton(isOpen: isOpen)
                    }
                }
            }
            .padding(Theme.Spacing.lg)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Chat.boxRadius)
                    .strokeBorder(Theme.Chat.codeBorder, lineWidth: Theme.Stroke.hairline)
                    .allowsHitTesting(false)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Command output")
        }
    }

    private func markdown(_ text: String, part: String) -> some View {
        MarkdownBlocksView(
            blocks: documents.document(id: "\(entry.id):\(part)", text: text, parser: shell.markdownParser).blocks,
            context: .chat(shell.highlighter, memoryKey: entry.id)
        )
    }
}

/// Sıkıştırma sınırı (karar 196, 214): ortada iki kısa çizginin arasında
/// `Context compacted · 329k → 21k tokens`. Tık, ajanın devraldığı özeti açar.
struct TerminalChatCompactionRow: View {
    let entry: TerminalChatEntry
    let documents: TerminalChatDocumentCache

    @Shell private var shell

    private var title: String { TerminalChatFormat.compactionTitle(entry.compaction ?? TerminalChatCompaction()) }

    var body: some View {
        if let summary = entry.compaction?.summary, !summary.isEmpty {
            TerminalChatDisclosure(key: TerminalChatRowKey.make(entry)) { isOpen in
                VStack(alignment: .leading, spacing: 0) {
                    TerminalChatRowButton(isOpen: isOpen) { isHovering in
                        TerminalChatCompactionLabel(title: title, isOpen: isOpen.wrappedValue, isHovering: isHovering)
                    }
                    .accessibilityHint("Show the summary the agent continued from")
                    if isOpen.wrappedValue { summaryBox(summary).transition(.opacity) }
                }
            }
        } else {
            TerminalChatCompactionLabel(title: title)
        }
    }

    private func summaryBox(_ summary: String) -> some View {
        TerminalChatScrollBox(maxHeight: Theme.Chat.reasoningMaxHeight) {
            MarkdownBlocksView(
                blocks: documents.document(id: entry.id + ":summary", text: summary, parser: shell.markdownParser).blocks,
                context: .chat(shell.highlighter, memoryKey: entry.id)
            )
            .padding(Theme.Spacing.lg)
        }
        .chatCodeBox()
    }
}

/// Sıkıştırma satırının sözcükleri; sürerken nabız atar.
struct TerminalChatCompactionLabel: View {
    let title: String
    var isOpen: Bool?
    var isHovering = false
    var isRunning = false

    private static var ruleWidth: CGFloat { Theme.scaled(28) }
    private static var spacing: CGFloat { Theme.scaled(10) }

    var body: some View {
        HStack(spacing: Self.spacing) {
            rule(from: .leading)
            HStack(spacing: Theme.Spacing.sm) {
                icon
                Text(title).lineLimit(1)
            }
            .font(Theme.Chat.meta)
            .monospacedDigit()
            .foregroundStyle(isHovering ? Theme.Chat.textPrimary : Theme.Chat.textMuted)
            .attentionPulse(isRunning, floor: Theme.Chat.livePulseFloor)
            rule(from: .trailing)
        }
        .padding(.vertical, Theme.Spacing.lg)
        .frame(maxWidth: .infinity)
    }

    /// Açılabilen satırda simgenin yerini hover'da ok alır: satır ortalı kalır.
    @ViewBuilder
    private var icon: some View {
        if let isOpen, isOpen || isHovering {
            TerminalChatChevron(isOpen: isOpen)
        } else {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(Theme.Chat.badge)
                .frame(width: Theme.Chat.iconSlot, height: Theme.Chat.iconSlot)
                .accessibilityHidden(true)
        }
    }

    /// Dış ucundan sözcüklere doğru beliren kısa çizgi.
    private func rule(from edge: UnitPoint) -> some View {
        LinearGradient(
            colors: [.clear, Theme.Chat.composerBorder], startPoint: edge, endPoint: edge == .leading ? .trailing : .leading
        )
        .frame(width: Self.ruleWidth, height: Theme.Stroke.hairline)
        .accessibilityHidden(true)
    }
}

/// Katlanmış uzun metnin altındaki `Show more` / `Show less`.
struct TerminalChatShowMoreButton: View {
    @Binding var isOpen: Bool

    var body: some View {
        Button { isOpen.toggle() } label: {
            Text(isOpen ? "Show less" : "Show more").font(Theme.Chat.meta.weight(.medium))
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textPrimary, hoverForeground: Theme.Chat.textStrong,
            background: .clear, hoverBackground: .clear, cornerRadius: Theme.Radius.sm
        ))
    }
}
