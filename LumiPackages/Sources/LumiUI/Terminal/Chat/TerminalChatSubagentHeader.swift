import LumiKit
import LumiState
import SwiftUI

/// Alt ajan görünümünün başlığı: geri, durum, ad + geçiş menüsü, süre, kapat.
struct TerminalChatSubagentHeader: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let thread: TerminalChatSubagentThread
    let run: TerminalChatAgentRun?

    @State private var isMenuOpen = false

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            button("arrow.left", "Back to \(parentName)") { store.closeSubagent(meta.id) }
            TerminalChatSubagentGlyph(status: run?.status)
            switcher
            Spacer(minLength: Theme.Spacing.md)
            state
            button("xmark", "Close") { store.closeAllSubagents(meta.id) }
        }
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: Theme.Chat.subagentHeader)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
        }
    }

    private var parentName: String {
        let path = store.reader(for: meta.id).subagentPath
        guard let parent = path.dropLast().last else { return "Main agent" }
        return store.subagentRun(parent).map(TerminalChatSubagents.name) ?? "Main agent"
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        IconButton(
            systemName: icon, label: label, size: .base, weight: .regular, side: Theme.Chat.controlSide,
            cornerRadius: Theme.Radius.lg, action: action
        )
    }

    // MARK: - Geçiş menüsü

    private var switcher: some View {
        Button { isMenuOpen.toggle() } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text(run.map(TerminalChatSubagents.name) ?? "Subagent")
                    .font(Theme.Typography.ui(.base, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(Theme.Typography.ui(.caption)).accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Spacing.xs)
            .frame(height: Theme.Chat.controlSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textStrong, hoverForeground: Theme.Chat.textStrong,
            background: .clear, hoverBackground: Theme.Chat.hover, cornerRadius: Theme.Radius.lg
        ))
        .accessibilityHint("Switch to another agent")
        .popover(isPresented: $isMenuOpen, arrowEdge: .bottom) {
            ScrollView(.vertical) {
                PopoverMenu(items: items, dismiss: { isMenuOpen = false }, width: Theme.Chat.subagentMenuWidth)
            }
            .frame(maxHeight: Theme.Chat.subagentMenuHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var items: [PopoverMenu.Item] {
        let agents = TerminalChatSubagents.items(in: store.session(for: meta.id)?.rawEntries ?? [])
        return [.action("Main agent", icon: "bubble.left") { store.closeAllSubagents(meta.id) }, .divider]
            + agents.map { agent in
                let isShown = agent.id == thread.key || agent.run.toolUseID == thread.key
                let word = isShown ? "Shown" : TerminalChatSubagents.stateWord(agent.run.status)
                return .action("\(agent.title) · \(word)", icon: TerminalChatSubagentGlyph.symbol(agent.run.status)) {
                    store.switchSubagent(agent.id, in: meta.id)
                }
            }
    }

    // MARK: - Durum

    @ViewBuilder
    private var state: some View {
        if let run {
            HStack(spacing: Theme.Spacing.xs) {
                if run.isRunning {
                    if let startedAt { TerminalChatElapsed(startedAt: startedAt) }
                } else {
                    Text(TerminalChatSubagents.stateWord(run.status))
                        .foregroundStyle(run.status == .failed ? Theme.Chat.error : Theme.Chat.textMuted)
                    if let duration = run.durationMs {
                        Text("· " + TerminalChatFormat.duration(milliseconds: duration))
                    }
                }
            }
            .font(Theme.Typography.ui(.body))
            .monospacedDigit()
            .foregroundStyle(Theme.Chat.textMuted)
            .lineLimit(1)
        }
    }

    private var startedAt: Date? {
        store.session(for: thread.parentID)?.rawEntries.first { entry in
            entry.agent.map { $0.agentID == thread.key || $0.toolUseID == thread.key } == true
        }?.timestamp
    }
}

/// Süren işin saati; saniyede bir yalnız bu yazı çizilir.
private struct TerminalChatElapsed: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: Theme.Motion.pulse)) { context in
            Text(TerminalChatFormat.duration(milliseconds: Int(context.date.timeIntervalSince(startedAt) * 1_000)))
        }
    }
}

struct TerminalChatSubagentGlyph: View {
    let status: TerminalChatAgentRun.Status?

    static func symbol(_ status: TerminalChatAgentRun.Status) -> String {
        switch status {
        case .running, .background: "circle.dotted"
        case .completed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .stopped: "circle"
        }
    }

    var body: some View {
        switch status {
        case .running, .background:
            LumiSpinner(size: .label, color: Theme.Chat.working, label: "Working")
        case let status:
            Image(systemName: Self.symbol(status ?? .stopped))
                .font(Theme.Typography.ui(.body))
                .foregroundStyle(color)
                .accessibilityHidden(true)
        }
    }

    private var color: Color {
        switch status {
        case .completed: Theme.Chat.success
        case .failed: Theme.Chat.error
        default: Theme.Chat.textMuted
        }
    }
}
