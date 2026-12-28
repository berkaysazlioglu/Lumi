import LumiKit
import LumiState
import SwiftUI

/// Composer'ın `@dosya` menüsü (karar 211): dosya adı, yanında klasörü. ↑↓
/// gezer, ↩ / ⇥ ekler, Esc kapatır.
struct TerminalChatMentionMenuView: View {
    let menu: TerminalChatComposer.MentionMenu
    let onPick: (String) -> Void

    var body: some View {
        TerminalChatPickerMenu(label: "Files", selectedID: menu.selected) {
            ForEach(Array(menu.paths.enumerated()), id: \.element) { index, path in
                TerminalChatPickerRow(isSelected: index == menu.selection, action: { onPick(path) }) { row(path) }
                    .id(path)
                    .help(path)
            }
        }
    }

    private func row(_ path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        let directory = (path as NSString).deletingLastPathComponent
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: path.hasSuffix("/") ? "folder" : "doc")
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            Text(name)
                .font(Theme.Chat.body)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
                .layoutPriority(1)
            Text(directory)
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textMuted)
                .lineLimit(1)
                .truncationMode(.head)
        }
    }
}
