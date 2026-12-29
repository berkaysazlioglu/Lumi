import LumiKit
import LumiState

/// Uzak chat'te kabuğun yerel makineye ait eylemlerinin yerini alanlar (karar 215).
public struct RemoteChatShellActions {
    let hubName: String
    let fork: @MainActor (TerminalID) -> Void
}

extension ShellContext {
    /// Chat görünümü store'ları kabuktan okur. Uzak terminalde aynı görünüm, terminal
    /// listesi ve chat store'u hub'ınki olan bir kabukla çizilir; ayarlar, viewer ve
    /// toast'lar bu Mac'inkidir.
    func forRemoteChat(_ hub: RemoteHubChat, actions remote: RemoteChatShellActions) -> ShellContext {
        let context = ShellContext(
            navigation: navigation, layout: layout, dialogs: dialogs, terminals: hub.terminals, repos: repos,
            workspaces: workspaces, quickCommands: quickCommands, favoriteFiles: favoriteFiles, git: git,
            commitAssistant: commitAssistant, agentHistory: agentHistory, fileViewer: fileViewer, settings: settings,
            remote: self.remote, remoteController: remoteController, sessionSchedule: sessionSchedule,
            looseTerminals: looseTerminals, toasts: toasts, onboarding: onboarding, usage: usage, customModels: customModels, deepSeekBalance: deepSeekBalance,
            claudeMods: claudeMods, claudeAccounts: claudeAccounts, codexAccounts: codexAccounts,
            terminalLinks: terminalLinks, terminalSearch: terminalSearch, terminalSwitcher: terminalSwitcher,
            terminalChat: hub.chat, computerAwake: computerAwake, resourceUsage: resourceUsage, appUpdate: appUpdate,
            pastedImages: pastedImages, viewProvider: viewProvider, highlighter: highlighter,
            markdownParser: markdownParser, actions: actions)
        context.remoteChat = remote
        return context
    }
}
