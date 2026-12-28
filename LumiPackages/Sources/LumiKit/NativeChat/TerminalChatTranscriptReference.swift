import Foundation

/// Chat görünümünün okuduğu konuşma: hangi ajan, hangi oturum, nerede
/// (karar 214). Claude transkripti `~/.claude/projects/<repo>/<oturum>.jsonl`,
/// Codex rollout'u `<CODEX_HOME>/sessions/YYYY/MM/DD/rollout-…-<thread>.jsonl`.
public struct TerminalChatTranscriptReference: Codable, Sendable, Hashable {
    public let provider: AgentProvider
    /// Claude oturum kimliği ya da Codex thread kimliği.
    public let sessionID: String
    /// Ajanın çalışma dizini (Claude'da transkript klasörünün anahtarı).
    public let repoPath: String
    /// Codex'te thread'in `CODEX_HOME`'u; `nil` = kullanıcının varsayılanı.
    public let codexHome: String?
    /// Hook'un bildirdiği rollout dosyası (Codex) — varsa dizin aranmaz.
    public let transcriptPath: String?
    /// Doluysa bu oturumun alt ajanının transkripti okunur (Claude görev
    /// kimliği ya da Codex alt thread kimliği).
    public let subagentID: String?

    public init(
        provider: AgentProvider, sessionID: String, repoPath: String, codexHome: String? = nil,
        transcriptPath: String? = nil, subagentID: String? = nil
    ) {
        self.provider = provider
        self.sessionID = sessionID
        self.repoPath = repoPath
        self.codexHome = codexHome
        self.transcriptPath = transcriptPath
        self.subagentID = subagentID
    }

    public func with(transcriptPath: String?) -> Self {
        Self(provider: provider, sessionID: sessionID, repoPath: repoPath, codexHome: codexHome,
             transcriptPath: transcriptPath, subagentID: subagentID)
    }

    public func subagent(_ id: String) -> Self {
        Self(provider: provider, sessionID: sessionID, repoPath: repoPath, codexHome: codexHome, subagentID: id)
    }

    public static func claude(_ sessionID: String, in repoPath: String) -> Self {
        Self(provider: .claude, sessionID: sessionID, repoPath: repoPath)
    }

    public static func codex(_ threadID: String, in repoPath: String, home: String? = nil) -> Self {
        Self(provider: .codex, sessionID: threadID, repoPath: repoPath, codexHome: home)
    }
}

public extension TerminalMeta {
    /// Terminalin sohbeti hangi ajanın: koşan ajan; ajan çıktıysa kimliği kalan.
    var chatProvider: AgentProvider? {
        if let provider { return provider }
        if claudeSessionID != nil { return .claude }
        return codexSessionID != nil ? .codex : nil
    }

    /// Chat'in izlediği oturum kimliği. Codex yeni bir thread'in kimliğini ancak
    /// ilk turn'de bildirir: o ana dek `nil`'dir ve sohbet boştur.
    var chatSessionID: String? {
        switch chatProvider {
        case .claude: claudeSessionID
        case .codex: codexSessionID
        case nil: nil
        }
    }

    var chatTranscript: TerminalChatTranscriptReference? {
        guard let provider = chatProvider, let sessionID = chatSessionID else { return nil }
        return TerminalChatTranscriptReference(
            provider: provider, sessionID: sessionID, repoPath: repoPath,
            codexHome: provider == .codex ? codexHome : nil
        )
    }

    /// Terminal chat görünümüyle açılabilir mi (kart header'ındaki düğme).
    var supportsChat: Bool { provider == .codex || chatSessionID != nil }
}
