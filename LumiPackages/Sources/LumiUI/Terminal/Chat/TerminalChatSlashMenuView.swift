import LumiKit
import LumiState
import SwiftUI

/// Composer'ın `/` menüsü (karar 196, 214): komutlar ve ajanın skill'leri
/// başlıklı iki grupta, yazdıkça süzülür. ↑↓ gezer, ↩ çalıştırır (argüman
/// isteyeni tamamlar), ⇥ tamamlar, Esc kapatır.
struct TerminalChatSlashMenuView: View {
    let menu: TerminalChatStore.SlashMenu
    let onPick: (TerminalChatSlashCommand) -> Void

    private var skillStart: Int { menu.commands.firstIndex(where: \.isSkill) ?? menu.commands.count }
    private var hasSkills: Bool { skillStart < menu.commands.count }

    var body: some View {
        TerminalChatPickerMenu(label: "Commands", selectedID: menu.selected?.id) {
            ForEach(Array(menu.commands.enumerated()), id: \.element.id) { index, command in
                if hasSkills, index == 0, skillStart > 0 { heading("Commands") }
                if index == skillStart { heading("Skills") }
                TerminalChatPickerRow(isSelected: index == menu.selection, action: { onPick(command) }) {
                    if command.isSkill { skill(command) } else { builtIn(command) }
                }
                .id(command.id)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.Chat.caption.weight(.semibold))
            .tracking(Theme.Typography.sectionTracking)
            .foregroundStyle(Theme.Chat.textMuted)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func builtIn(_ command: TerminalChatSlashCommand) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                token(command)
                Spacer(minLength: 0)
                if command.surface == .terminal {
                    Image(systemName: "terminal")
                        .font(Theme.Chat.caption)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .help("Opens in the terminal")
                        .accessibilityLabel("Opens in the terminal")
                }
            }
            summary(command)
        }
    }

    private func skill(_ command: TerminalChatSlashCommand) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: "shippingbox")
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                token(command)
                summary(command)
            }
        }
    }

    private func token(_ command: TerminalChatSlashCommand) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Text(command.typed)
                .font(Theme.Chat.Dock.token)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
                .layoutPriority(1)
            if let hint = command.argumentHint {
                Text(hint)
                    .font(Theme.Chat.Dock.tokenHint)
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func summary(_ command: TerminalChatSlashCommand) -> some View {
        if !command.summary.isEmpty {
            Text(command.summary)
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}
