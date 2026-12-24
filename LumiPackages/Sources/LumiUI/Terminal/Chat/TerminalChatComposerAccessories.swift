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

    var body: some View {
        TerminalChatPicker(
            section: "Model",
            value: modelName,
            help: "Switch model",
            isIdle: isIdle,
            options: ClaudeModelAlias.allCases.map { alias in
                .init(title: alias.displayName, isCurrent: isCurrent(alias)) { onPick(alias) }
            }
        )
    }

    /// `Fable 5.2` ↔ `fable`.
    private func isCurrent(_ alias: ClaudeModelAlias) -> Bool {
        modelName?.lowercased().contains(alias.rawValue) == true
    }
}

/// Model seçicinin yanındaki effort seçici (karar 209): oturumun şu anki
/// seviyesini gösterir, tık `/effort <seviye>` gönderen menüyü açar.
struct TerminalChatEffortPicker: View {
    let effort: ClaudeEffortLevel?
    let isIdle: Bool
    var isCompact = false
    let onPick: (ClaudeEffortLevel) -> Void

    var body: some View {
        TerminalChatPicker(
            section: "Effort",
            value: effort?.displayName,
            help: "Change effort",
            icon: "speedometer",
            isIdle: isIdle,
            isCompact: isCompact,
            options: ClaudeEffortLevel.allCases.map { level in
                .init(title: level.displayName, isCurrent: level == effort) { onPick(level) }
            }
        )
    }
}

/// İzin modu seçicisi (karar 211): Claude çalışırken de değişir (TUI'de ⇧⇥).
/// Bypass / Don't ask yalnız oturum öyle başlatıldıysa görünür, seçilmez.
struct TerminalChatModePicker: View {
    let mode: ClaudePermissionMode
    let isEnabled: Bool
    var isCompact = false
    let onPick: (ClaudePermissionMode) -> Void

    var body: some View {
        TerminalChatPicker(
            section: "Permission mode",
            value: mode.displayName,
            help: "Change permission mode",
            icon: icon,
            isIdle: isEnabled,
            busyNote: "Changing…",
            isCompact: isCompact,
            options: options.map { option in
                .init(title: option.displayName, isCurrent: option == mode) { onPick(option) }
            }
        )
    }

    private var options: [ClaudePermissionMode] {
        ClaudePermissionMode.switchable + (ClaudePermissionMode.switchable.contains(mode) ? [] : [mode])
    }

    private var icon: String {
        switch mode {
        case .manual: "hand.raised"
        case .acceptEdits: "pencil"
        case .plan: "list.bullet.clipboard"
        case .auto: "wand.and.stars"
        case .bypassPermissions, .dontAsk: "exclamationmark.shield"
        }
    }
}

/// Context doluluğu (karar 211). Pencere boyutu hook'tan gelir; bilinmiyorsa
/// yalnız token sayısı yazar — tahmini bir yüzde gösterilmez.
struct TerminalChatContextMeter: View {
    let tokens: Int
    let window: Int?
    let isIdle: Bool
    var isCompact = false
    let onCommand: (String) -> Void

    @State private var showsMenu = false

    private var fraction: Double? {
        guard let window, window > 0 else { return nil }
        return min(1, Double(tokens) / Double(window))
    }

    var body: some View {
        Button { showsMenu = true } label: {
            HStack(spacing: Theme.Spacing.xs) {
                if let fraction {
                    ring(fraction)
                    if !isCompact { Text("\(Int((fraction * 100).rounded()))%") }
                } else {
                    Text(TerminalChatFormat.tokens(tokens))
                }
            }
            .font(Theme.Chat.meta)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Spacing.sm)
            .frame(height: Theme.Chat.composerButtonSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textPrimary,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.composerButtonSide / 2
        ))
        .help(summary)
        .accessibilityLabel(summary)
        .popover(isPresented: $showsMenu, arrowEdge: .top) {
            PopoverMenu(items: items, dismiss: { showsMenu = false })
        }
    }

    private var summary: String {
        guard let window else { return "Context: \(TerminalChatFormat.tokens(tokens)) tokens" }
        return "Context: \(TerminalChatFormat.tokens(tokens)) of \(TerminalChatFormat.tokens(window)) tokens"
    }

    private var items: [PopoverMenu.Item] {
        [
            .section(summary),
            .action("Compact Conversation", icon: "rectangle.compress.vertical", isEnabled: isIdle) {
                onCommand("/" + TerminalChatSlashCommands.compactName)
            },
            .action("Show Details", icon: "chart.bar", isEnabled: isIdle) { onCommand("/context") },
        ] + (isIdle ? [] : [.note("Available when Claude is idle")])
    }

    private func ring(_ fraction: Double) -> some View {
        ZStack {
            Circle().stroke(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.graph)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(color(fraction), style: StrokeStyle(lineWidth: Theme.Stroke.graph, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: Theme.Chat.contextRingSide, height: Theme.Chat.contextRingSide)
        .accessibilityHidden(true)
    }

    private func color(_ fraction: Double) -> Color {
        if fraction >= Theme.Chat.contextCriticalFraction { return Theme.Chat.error }
        return fraction >= Theme.Chat.contextWarningFraction ? Theme.Chat.accent : Theme.Chat.textSecondary
    }
}

/// Claude çalışırken gönderilip henüz teslim edilmemiş mesajlar (karar 211).
/// Claude Code kuyruğu bütün olarak geri verir: `Edit` hepsini kutuya döndürür.
struct TerminalChatQueueBar: View {
    let queue: [String]
    let isEditing: Bool
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "clock")
                .accessibilityHidden(true)
            Text(queue.count == 1 ? "Queued:" : "\(queue.count) queued:")
                .fixedSize()
            Text(queue.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.joined(separator: " · "))
                .foregroundStyle(Theme.Chat.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            TerminalChatTextButton(title: "Edit", action: onEdit)
                .disabled(isEditing)
                .help("Take the queued messages back into the message box")
        }
        .font(Theme.Chat.caption)
        .foregroundStyle(Theme.Chat.textMuted)
        .padding(.horizontal, Theme.Spacing.xs)
    }
}

/// Composer'ın alt satırındaki seçicilerin ortak düğmesi + menüsü: şu anki
/// değeri (bilinmiyorsa eksenin adını) gösterir; Claude çalışırken pasiftir.
private struct TerminalChatPicker: View {
    struct Option {
        let title: String
        let isCurrent: Bool
        let pick: () -> Void
    }

    let section: String
    let value: String?
    let help: String
    var icon: String?
    let isIdle: Bool
    var busyNote = "Available when Claude is idle"
    /// Yalnız ikon (ikonu olan seçicide); değer ipucunda ve menüde okunur.
    var isCompact = false
    let options: [Option]

    @State private var showsMenu = false

    var body: some View {
        Button {
            showsMenu = true
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                if let icon {
                    Image(systemName: icon)
                        .font(Theme.Chat.caption)
                        .accessibilityHidden(true)
                }
                if !isCompact || icon == nil {
                    Text(value ?? section)
                        .font(Theme.Chat.meta)
                        .lineLimit(1)
                        .fixedSize()
                }
                Image(systemName: "chevron.down")
                    .font(Theme.Typography.ui(.micro, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, isCompact ? Theme.Spacing.sm : Theme.Spacing.md)
            .frame(height: Theme.Chat.composerButtonSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textPrimary,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.composerButtonSide / 2
        ))
        .help(isCompact ? "\(section): \(value ?? "unknown")" : help)
        .accessibilityLabel("\(section): \(value ?? "unknown")")
        .popover(isPresented: $showsMenu, arrowEdge: .top) {
            PopoverMenu(items: items, dismiss: { showsMenu = false })
        }
    }

    private var items: [PopoverMenu.Item] {
        var items: [PopoverMenu.Item] = [.section(section)]
        items += options.map { option in
            .toggle(option.title, isOn: option.isCurrent, isEnabled: isIdle, action: option.pick)
        }
        if !isIdle {
            items.append(.note(busyNote))
        }
        return items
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
