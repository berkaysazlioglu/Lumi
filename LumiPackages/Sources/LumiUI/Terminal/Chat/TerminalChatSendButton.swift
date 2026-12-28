import LumiState
import SwiftUI

/// Composer'ın yuvarlak ana düğmesi (karar 214): Send / Stop / Queue / Steer.
/// Çalışırken taslak varsa Send, Stop'un yerini alır (Esc yine durdurur); ⌘
/// basılıyken düğme o an ⌘↩'in yapacağını gösterir.
struct TerminalChatSendButton: View {
    enum Role: Equatable {
        case send
        case queue
        case steer
        case stop
        case stopping
        case sending

        var icon: String {
            switch self {
            case .send, .sending: "arrow.up"
            case .queue: "text.append"
            case .steer: "arrow.turn.down.right"
            case .stop, .stopping: "stop.fill"
            }
        }

        var isStop: Bool { self == .stop || self == .stopping }
    }

    let role: Role
    let help: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if role == .sending {
                    LumiSpinner(size: .base, color: Theme.Chat.textSecondary, label: "Sending")
                } else {
                    Image(systemName: role.icon)
                        .font(Theme.Typography.ui(role.isStop ? .body : .title, weight: .semibold))
                }
            }
            .frame(width: Theme.Chat.Dock.controlSide, height: Theme.Chat.Dock.controlSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: foreground,
            hoverForeground: foreground,
            background: background,
            hoverBackground: background.opacity(Self.hoverOpacity),
            cornerRadius: Theme.Chat.Dock.controlSide / 2
        ))
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private static let hoverOpacity = 0.85

    private var foreground: Color {
        if role.isStop { return isEnabled ? Theme.Chat.textStrong : Theme.Chat.textMuted }
        return isEnabled ? Theme.Chat.accentForeground : Theme.Chat.textSecondary
    }

    private var background: Color {
        if role.isStop { return Theme.Chat.Dock.stop }
        return isEnabled ? Theme.Chat.accent : Theme.Chat.Dock.sendDisabled
    }
}

/// Düğmenin o anki rolü ve ipucu — saf.
struct TerminalChatSendState: Equatable {
    let role: TerminalChatSendButton.Role
    let help: String
    let isEnabled: Bool

    /// Kutudaki bilgi; `followUp` / `alternate` ↩ ve ⌘↩'in ne yapacağıdır.
    struct Input {
        var hasContent = false
        var isWorking = false
        var isSending = false
        var isStopping = false
        /// ⌘ basılı tutuluyor.
        var showsAlternate = false
        var hasQueuedHead = false
        var followUp = TerminalChatStore.FollowUp.send
        var alternate = TerminalChatStore.FollowUp.send
        var agentName = "Claude"
    }

    static func resolve(_ input: Input) -> TerminalChatSendState {
        if input.isSending { return .init(role: .sending, help: "Sending…", isEnabled: false) }
        guard input.hasContent else {
            if input.showsAlternate, input.hasQueuedHead {
                return .init(role: input.isWorking ? .steer : .send, help: "Send the first queued message now", isEnabled: true)
            }
            guard input.isWorking else { return .init(role: .send, help: "Send", isEnabled: false) }
            return input.isStopping
                ? .init(role: .stopping, help: "Stopping…", isEnabled: false)
                : .init(role: .stop, help: "Stop \(input.agentName)  esc", isEnabled: true)
        }
        let action = input.showsAlternate ? input.alternate : input.followUp
        let role: TerminalChatSendButton.Role = switch action {
        case .send: .send
        case .queue: .queue
        case .steer: .steer
        }
        // Dururken: ↩'in anlamı okla aynı; ikon yalnız ⌘ basılıyken değişir.
        return .init(role: input.showsAlternate ? role : .send, help: title(action) + hint(input), isEnabled: true)
    }

    private static func title(_ action: TerminalChatStore.FollowUp) -> String {
        switch action {
        case .send: "Send"
        case .queue: "Queue until the turn ends"
        case .steer: "Steer — send into the running turn"
        }
    }

    private static func hint(_ input: Input) -> String {
        guard !input.showsAlternate, input.alternate != input.followUp else { return "" }
        switch input.alternate {
        case .steer: return "\n⌘⏎ to steer"
        case .queue: return "\n⌘⏎ to queue"
        case .send: return ""
        }
    }
}
