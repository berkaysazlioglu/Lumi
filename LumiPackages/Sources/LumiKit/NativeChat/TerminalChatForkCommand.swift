import Foundation

/// `Fork from this response` (karar 214): konuşmanın KOPYASIYLA yeni bir
/// terminalde ajan başlatır; özgün oturum dosyasına yazılmaz.
public enum TerminalChatForkCommand {
    /// `claude --resume <id> --fork-session` / `codex fork <id>`. Claude'da yeni
    /// oturumun kimliğini Lumi verir (`--session-id`, yalnız `--fork-session` ile
    /// geçerlidir): terminal hangi transkripti izleyeceğini baştan bilir. Yeni
    /// kimlik komutta ÖNCE gelir — `ClaudeSessionCommand` ilkini terminalin
    /// kimliği sayar.
    /// - Parameter arguments: koşan claude'un korunan bayrakları (karar 141).
    public static func command(
        provider: AgentProvider, sessionID: String, arguments: [String] = [],
        newSessionID: () -> String = { UUID().uuidString.lowercased() }
    ) -> String? {
        guard isSafe(sessionID) else { return nil }
        switch provider {
        case .claude:
            let flags = arguments.map { " " + quotedIfNeeded($0) }.joined()
            return "claude\(flags) --session-id \(newSessionID()) --resume \(sessionID) --fork-session"
        case .codex:
            return "codex fork \(sessionID)"
        }
    }

    /// Yeni terminal, kaynağın hesabıyla açılır (karar 190/80). `nil` = System
    /// default: seçili hesap devralınmasın diye açıkça yazılır.
    public static func environment(for meta: TerminalMeta) -> [String: String] {
        switch meta.chatProvider {
        case .claude:
            [ClaudeConfigDirectoryEnvironment.variable:
                meta.claudeConfigDir ?? ClaudeConfigDirectoryEnvironment.systemDefaultOverride]
        case .codex:
            meta.codexHome.map { ["CODEX_HOME": $0] } ?? [:]
        case nil:
            [:]
        }
    }

    private static func isSafe(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,511}$"#, options: .regularExpression) != nil
    }

    private static func quotedIfNeeded(_ argument: String) -> String {
        argument.range(of: #"^[A-Za-z0-9_./:=,@%+-]+$"#, options: .regularExpression) != nil
            ? argument : shellQuoted(argument)
    }
}
