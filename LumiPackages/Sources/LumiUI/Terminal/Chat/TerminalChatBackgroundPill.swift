import LumiKit
import SwiftUI

/// Arka planda koşan alt ajan ve komutlar (karar 196, 214): sohbetin sonunda
/// ortalı hap. Tık listeyi açar; satır, görevin yerine (ya da alt ajanın kendi
/// sohbetine) götürür.
struct TerminalChatBackgroundPill: View {
    let tasks: [TerminalChatBackgroundTask]
    let onPick: (TerminalChatBackgroundTask) -> Void

    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : Theme.Chat.Dock.fade) { isOpen.toggle() }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                LumiSpinner(size: .caption, color: Theme.Chat.working, label: "Running")
                Text(Self.title(tasks)).lineLimit(1)
                Image(systemName: isOpen ? "chevron.down" : "chevron.up")
                    .font(Theme.Chat.Dock.chevron)
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .accessibilityHidden(true)
            }
            .font(Theme.Chat.Dock.control)
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(height: Theme.Chat.Dock.chipHeight)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Chat.Dock.radius)
                    .strokeBorder(Theme.Chat.Dock.separator, lineWidth: Theme.Stroke.hairline)
            )
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textStrong,
            hoverForeground: Theme.Chat.textStrong,
            background: Theme.Chat.composer,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Chat.Dock.radius
        ))
        .accessibilityLabel("Background tasks: \(Self.title(tasks))")
        .accessibilityHint(isOpen ? "Collapse" : "Expand")
        .overlay(alignment: .top) {
            // Kılavuz koşulun DIŞINDADIR: içeride kalınca panel hapın üstüne biniyordu.
            Group { if isOpen { panel } }
                .alignmentGuide(.top) { $0[.bottom] + Theme.Spacing.md }
        }
        .onExitCommand { isOpen = false }
        .onChange(of: tasks.isEmpty) { _, isEmpty in if isEmpty { isOpen = false } }
    }

    /// `1 subagent · 2 commands`
    static func title(_ tasks: [TerminalChatBackgroundTask]) -> String {
        let agents = tasks.filter { $0.kind == .agent }.count
        let commands = tasks.count - agents
        return [
            agents > 0 ? "\(agents) \(agents == 1 ? "subagent" : "subagents")" : nil,
            commands > 0 ? "\(commands) \(commands == 1 ? "command" : "commands")" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private var panel: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    TerminalChatPopoverRow(action: { pick(task) }) { row(task) }
                }
            }
            .padding(Theme.Chat.Dock.popoverPadding)
        }
        .frame(width: Theme.Chat.Dock.backgroundPanelWidth)
        .frame(maxHeight: Theme.Chat.Dock.backgroundPanelMaxHeight)
        .fixedSize()
        .dockPanelChrome()
    }

    private func row(_ task: TerminalChatBackgroundTask) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: task.kind == .agent ? "sparkles" : "terminal")
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            Text(task.title.isEmpty ? (task.kind == .agent ? "Subagent" : "Command") : task.title)
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(Theme.Chat.Dock.chevron)
                .foregroundStyle(Theme.Chat.textMuted)
                .accessibilityHidden(true)
        }
        .font(Theme.Chat.Dock.control)
        .help(task.title)
    }

    private func pick(_ task: TerminalChatBackgroundTask) {
        isOpen = false
        onPick(task)
    }
}
