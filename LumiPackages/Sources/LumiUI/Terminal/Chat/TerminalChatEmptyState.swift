import LumiKit
import SwiftUI

/// Sohbetin boş, yükleniyor ve okunamıyor hâlleri (karar 214).
struct TerminalChatEmptyState: View {
    let stage: TerminalChatStage
    /// `Claude` / `Codex`.
    let agentName: String
    /// Başka bir sohbetten dallandı.
    var isFork = false

    var body: some View {
        switch stage {
        case .conversation:
            EmptyView()
        case .loading:
            TerminalChatLoading()
        case .empty where isFork:
            message(
                "Continue in this copy",
                "\(agentName) has the whole conversation up to the fork. Send a message to go on; the original chat stays as it is."
            )
        case .empty:
            message(
                "Start a chat with \(agentName)",
                "Ask \(agentName) to inspect code, explain output, or make a change."
            )
        case .missing:
            message(
                "Can't find this conversation yet",
                "Send a message to start one, or open the terminal view to see what \(agentName) is doing."
            )
        case .noConversation:
            message("No conversation here", "This terminal is not running a recognized coding agent.")
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "bubble.left")
                .font(Theme.Typography.ui(.heading))
                .foregroundStyle(Theme.Chat.textStrong)
                .frame(width: Theme.Chat.emptyCircle, height: Theme.Chat.emptyCircle)
                .background(Theme.Chat.hover, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.ui(.base, weight: .medium))
                .foregroundStyle(Theme.Chat.textStrong)
            Text(detail)
                .font(Theme.Typography.ui(.body))
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(maxWidth: Theme.Chat.emptyTextWidth)
        }
        .multilineTextAlignment(.center)
        .padding(Theme.Spacing.xxl)
        .accessibilityElement(children: .combine)
    }
}

/// Kısa süren yüklemede gösterge hiç çizilmez.
private struct TerminalChatLoading: View {
    @State private var isShown = false

    var body: some View {
        LumiSpinner(size: .heading, color: Theme.Chat.textMuted, label: "Loading conversation")
            .opacity(isShown ? 1 : 0)
            .task {
                try? await Task.sleep(for: Theme.Motion.loadingDelay)
                isShown = !Task.isCancelled
            }
    }
}

#if DEBUG
#Preview("Terminal chat empty states") {
    VStack {
        TerminalChatEmptyState(stage: .empty, agentName: "Codex")
        TerminalChatEmptyState(stage: .missing, agentName: "Claude")
        TerminalChatEmptyState(stage: .noConversation, agentName: "Agent")
    }
    .frame(width: 600)
    .background(Theme.Chat.background)
}
#endif
