import LumiKit
import LumiState
import SwiftUI

/// Composer'ın `/` menüsü (karar 196, Claude desktop app'in komut menüsü):
/// taslak `/` ile başlayınca kutunun üst kısmında açılır — yerleşik komutlar
/// + oturumun skill'leri, yazdıkça süzülür. ↑↓ gezer, ↩ çalıştırır (argüman
/// isteyeni tamamlar), ⇥ tamamlar, Esc kapatır; tuşlar metin alanından gelir
/// (`ComposerTextView.onMenuKey`).
struct TerminalChatSlashMenuView: View {
    let menu: TerminalChatStore.SlashMenu
    let onPick: (TerminalChatSlashCommand) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                    ForEach(Array(menu.commands.enumerated()), id: \.element.id) { index, command in
                        // Hover seçimi DEĞİŞTİRMEZ: ↑↓ listeyi kaydırırken imlecin
                        // altından geçen satır klavye seçimini çalardı.
                        HoverReader { isHovering in
                            row(command, isHighlighted: index == menu.selection || isHovering)
                        }
                        .id(command.id)
                    }
                }
            }
            .frame(maxHeight: Theme.Chat.slashMenuMaxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: menu.selected?.id) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
        .accessibilityLabel("Commands")
    }

    private func row(_ command: TerminalChatSlashCommand, isHighlighted: Bool) -> some View {
        Button {
            onPick(command)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                Text(command.typed)
                    .font(Theme.Typography.mono(.body, weight: .medium))
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let hint = command.argumentHint {
                    Text(hint)
                        .font(Theme.Typography.mono(.label))
                        .foregroundStyle(Theme.Chat.textMuted)
                        .lineLimit(1)
                }
                Text(command.summary)
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if command.surface == .terminal {
                    Image(systemName: "terminal")
                        .font(Theme.Chat.caption)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .help("Opens in the terminal")
                        .accessibilityLabel("Opens in the terminal")
                }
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
    }
}
