import LumiKit
import SwiftUI

/// Ardışık araç çağrılarının tek soluk satırı (karar 192, Claude desktop app'in
/// `Read  1.png ›` satırı): son çağrının adı + kısa argümanı ve kaç adım
/// olduğu. Tık çağrıların listesini açar (ad + argüman; hatalılar işaretli).
/// Araç çıktısı gösterilmez; araç sonucundaki görseller satırın altında
/// kendiliğinden açık durur.
struct TerminalChatToolRow: View {
    let entry: TerminalChatEntry

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            summary
            if isExpanded {
                callList
            }
            if !entry.images.isEmpty {
                TerminalChatImageGrid(
                    images: entry.images,
                    maxWidth: Theme.Chat.toolImageWidth,
                    maxHeight: Theme.Chat.toolImageHeight
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasError: Bool { entry.tools.contains(where: \.isError) }

    private var summary: some View {
        HoverReader { isHovering in
            Button {
                withAnimation(Theme.Motion.standardEase) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    if let title = TerminalChatToolSummary.groupTitle(entry.tools) {
                        Text(title.name)
                            .font(Theme.Chat.meta.weight(.medium))
                            .foregroundStyle(isHovering ? Theme.Chat.textSecondary : Theme.Chat.textMuted)
                        if !title.label.isEmpty {
                            Text(title.label)
                                .font(Theme.Chat.meta)
                                .foregroundStyle(Theme.Chat.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if title.steps > 1 {
                            Text("· \(title.steps) steps")
                                .font(Theme.Chat.meta)
                                .foregroundStyle(Theme.Chat.textMuted)
                                .fixedSize()
                        }
                    }
                    if hasError {
                        Image(systemName: "exclamationmark.circle")
                            .font(Theme.Chat.caption)
                            .foregroundStyle(Theme.Chat.error)
                            .accessibilityLabel("A step failed")
                    }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(Theme.Typography.ui(.caption, weight: .semibold))
                        .foregroundStyle(Theme.Chat.textMuted)
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel(isExpanded ? "Hide tool steps" : "Show tool steps")
    }

    private var callList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(entry.tools) { call in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    Image(systemName: call.isError ? "xmark.circle" : "circle.fill")
                        .font(Theme.Typography.ui(call.isError ? .caption : .micro))
                        .foregroundStyle(call.isError ? Theme.Chat.error : Theme.Chat.textMuted)
                        .accessibilityLabel(call.isError ? "Failed" : "Done")
                    Text(call.name)
                        .font(Theme.Chat.meta.weight(.medium))
                        .foregroundStyle(Theme.Chat.textSecondary)
                    Text(call.label)
                        .font(Theme.Typography.mono(.label))
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.leading, Theme.Spacing.md)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Chat.divider).frame(width: Theme.Stroke.hairline)
        }
    }
}
