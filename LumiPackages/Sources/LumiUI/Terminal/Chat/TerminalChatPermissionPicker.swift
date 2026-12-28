import LumiState
import SwiftUI

/// İzin modu: yalnız ikon; menü adları açıklamalarıyla sunar. Plan modu burada
/// değil, kendi çipindedir.
struct TerminalChatPermissionPicker: View {
    let state: TerminalChatPermissionState
    let onPick: (String) -> Void

    @State private var isOpen = false

    var body: some View {
        TerminalChatIconButton(
            systemName: state.current.icon.isEmpty ? "hand.raised" : state.current.icon,
            label: "Permissions: \(state.current.title)", side: Theme.Chat.Dock.iconSide, size: .base
        ) { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .top) {
                TerminalChatPermissionList(state: state) {
                    isOpen = false
                    onPick($0)
                }
                .frame(width: Theme.Chat.Dock.permissionWidth)
                .background(Theme.Chat.popover)
            }
    }
}

/// Modların listesi — kendi menüsünde ve dar kartın `…` panelinde aynıdır.
struct TerminalChatPermissionList: View {
    let state: TerminalChatPermissionState
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            TerminalChatPopoverHeading(text: "Permissions")
            ForEach(state.options) { option in row(option) }
            if !state.options.contains(where: { $0.id == state.current.id }) {
                note("This session runs in \(state.current.title), set when it started.")
            } else if !state.isEnabled {
                note("Changing…")
            }
        }
        .padding(Theme.Chat.Dock.popoverPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Permissions")
    }

    private func row(_ option: TerminalChatOption) -> some View {
        let isCurrent = option.id == state.current.id
        return TerminalChatPopoverRow(isSelected: isCurrent, action: { onPick(option.id) }) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                Image(systemName: option.icon)
                    .foregroundStyle(option.isWarning ? Theme.Chat.Dock.caution : Theme.Chat.textSecondary)
                    .frame(width: Theme.Chat.Dock.glyphColumn)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxxs) {
                    Text(option.title)
                        .foregroundStyle(option.isWarning ? Theme.Chat.Dock.caution : Theme.Chat.textStrong)
                    if !option.detail.isEmpty {
                        Text(option.detail)
                            .font(Theme.Chat.caption)
                            .foregroundStyle(Theme.Chat.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                TerminalChatPopoverCheck(isShown: isCurrent)
            }
        }
        .disabled(!state.isEnabled)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.caption)
            .foregroundStyle(Theme.Chat.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
    }
}

// MARK: - Açılır panellerin ortak satırları

struct TerminalChatPopoverHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Chat.caption.weight(.semibold))
            .foregroundStyle(Theme.Chat.textSecondary)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xxs)
            .accessibilityAddTraits(.isHeader)
    }
}

struct TerminalChatPopoverRow<Content: View>: View {
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HoverReader { isHovering in
            Button(action: action) {
                content
                    .font(Theme.Chat.body)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isHovering && isEnabled ? Theme.Chat.hover : .clear,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.lg)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct TerminalChatPopoverCheck: View {
    let isShown: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .font(Theme.Typography.ui(.caption, weight: .bold))
            .foregroundStyle(Theme.Chat.textSecondary)
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(true)
    }
}
