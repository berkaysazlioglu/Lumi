import LumiKit
import LumiState

/// Chat görünümünün kabuk eylemleri (karar 214).
public extension ShellContext {
    /// `Fork from this response`: konuşmanın kopyasıyla YENİ bir terminal açar ve
    /// onu chat görünümüyle gösterir. Bu terminale ve ajanına dokunmaz.
    ///
    /// Yeni terminal aynı checkout'ta, aynı hesapla doğar; açık Custom View'ın
    /// üyesinden dallanıyorsa o view'a katılır.
    func forkChat(_ meta: TerminalMeta) {
        if let remoteChat { return remoteChat.fork(meta.id) }
        guard let provider = meta.chatProvider, let sessionID = meta.chatSessionID,
              let command = TerminalChatForkCommand.command(
                  provider: provider, sessionID: sessionID,
                  arguments: terminals.liveMeta(meta.id)?.claudeLaunchArguments ?? []
              ) else {
            toasts.show(.error, title: "Can't fork this chat", message: "The agent hasn't started a conversation yet.")
            return
        }
        let scope = navigation.activeRoute.terminalScope
        let view = scope.flatMap { terminals.contains(meta, in: $0) ? $0.customViewID : nil }
        let forked = terminals.spawn(
            in: meta.repoPath, command: command, environment: TerminalChatForkCommand.environment(for: meta), joining: view
        )
        if let forked { terminalChat.openFork(forked.id) }
    }
}
