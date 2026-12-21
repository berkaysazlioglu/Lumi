import LumiKit
import LumiWire
import SwiftUI

/// Composer'ın alt satırındaki model seçici (karar 196): oturumun şu anki
/// modelini gösterir, tık `/model <takma ad>` gönderen menüyü açar. Yalnız
/// Claude boştayken değiştirilebilir.
struct TerminalChatModelPicker: View {
    let modelName: String?
    let isIdle: Bool
    let onPick: (ClaudeModelAlias) -> Void

    @State private var showsMenu = false

    var body: some View {
        Button {
            showsMenu = true
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text(modelName ?? "Model")
                    .font(Theme.Chat.meta)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(Theme.Typography.ui(.micro, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: Theme.Chat.composerButtonSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textPrimary,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.composerButtonSide / 2
        ))
        .help("Switch model")
        .accessibilityLabel("Model: \(modelName ?? "unknown")")
        .popover(isPresented: $showsMenu, arrowEdge: .top) {
            PopoverMenu(items: items, dismiss: { showsMenu = false })
        }
    }

    private var items: [PopoverMenu.Item] {
        var items: [PopoverMenu.Item] = [.section("Model")]
        items += ClaudeModelAlias.allCases.map { alias in
            .toggle(alias.displayName, isOn: isCurrent(alias), isEnabled: isIdle) { onPick(alias) }
        }
        if !isIdle {
            items.append(.note("Available when Claude is idle"))
        }
        return items
    }

    /// `Fable 5.2` ↔ `fable`.
    private func isCurrent(_ alias: ClaudeModelAlias) -> Bool {
        modelName?.lowercased().contains(alias.rawValue) == true
    }
}

/// Composer'ın üstündeki şerit (karar 196): Claude'un arka planda koşturduğu
/// ajanlar ve shell'ler. Çipe tık, listede o görevin satırına götürür.
struct TerminalChatBackgroundTasksBar: View {
    let tasks: [TerminalChatBackgroundTask]
    let onPick: (TerminalChatBackgroundTask) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.xs) {
                    LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Background tasks running")
                    Text(tasks.count == 1 ? "1 running" : "\(tasks.count) running")
                        .font(Theme.Chat.caption)
                        .foregroundStyle(Theme.Chat.textMuted)
                        .fixedSize()
                }
                ForEach(tasks) { task in
                    chip(task)
                }
            }
            .padding(.horizontal, Theme.Spacing.xs)
        }
    }

    private func chip(_ task: TerminalChatBackgroundTask) -> some View {
        Button {
            onPick(task)
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: task.kind == .agent ? "sparkles" : "terminal")
                    .font(Theme.Chat.caption)
                    .accessibilityHidden(true)
                Text(task.title.isEmpty ? (task.kind == .agent ? "Agent" : "Shell") : task.title)
                    .font(Theme.Chat.caption)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(maxWidth: Theme.Chat.taskChipMaxWidth)
            .overlay(Capsule().stroke(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline))
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textPrimary,
            background: Theme.Chat.composer,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.composerRadius
        ))
        .help(task.title)
        .accessibilityLabel("\(task.kind == .agent ? "Background agent" : "Background shell"): \(task.title)")
    }
}
