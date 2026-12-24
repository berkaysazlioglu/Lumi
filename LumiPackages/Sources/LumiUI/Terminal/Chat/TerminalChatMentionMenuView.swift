import LumiKit
import LumiState
import SwiftUI

/// Composer'ın `@dosya` menüsü (karar 211) — `/` menüsüyle aynı dil ve
/// tuşlar: ↑↓ gezer, ↩ / ⇥ ekler, Esc kapatır.
struct TerminalChatMentionMenuView: View {
    let menu: TerminalChatComposer.MentionMenu
    let onPick: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                    ForEach(Array(menu.paths.enumerated()), id: \.element) { index, path in
                        HoverReader { isHovering in
                            row(path, isHighlighted: index == menu.selection || isHovering)
                        }
                        .id(path)
                    }
                }
            }
            .frame(maxHeight: Theme.Chat.slashMenuMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: menu.selected) { _, path in
                guard let path else { return }
                proxy.scrollTo(path)
            }
        }
        .accessibilityLabel("Files")
    }

    private func row(_ path: String, isHighlighted: Bool) -> some View {
        let name = (path as NSString).lastPathComponent
        let directory = (path as NSString).deletingLastPathComponent
        return Button { onPick(path) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                Text(name)
                    .font(Theme.Typography.mono(.body, weight: .medium))
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(directory)
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isHighlighted ? Theme.Chat.hover : .clear,
                in: RoundedRectangle(cornerRadius: Theme.Radius.md)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path)
    }
}
