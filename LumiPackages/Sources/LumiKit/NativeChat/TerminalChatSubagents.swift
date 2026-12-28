import Foundation

/// Sohbetteki alt ajanlar — alt ajan görünümünün başlığı ve geçiş menüsü
/// (karar 214).
public enum TerminalChatSubagents {
    public struct Item: Sendable, Equatable, Identifiable {
        /// Alt ajanın anahtarı: görev kimliği, bilinmiyorsa çağrının kimliği.
        public let id: String
        /// Aynı adlılar numaralanır (`Review (2)`).
        public let title: String
        public let run: TerminalChatAgentRun

        public init(id: String, title: String, run: TerminalChatAgentRun) {
            self.id = id
            self.title = title
            self.run = run
        }
    }

    /// Satırlardaki alt ajanlar, başlatılma sırasıyla.
    public static func items(in entries: [TerminalChatEntry]) -> [Item] {
        var seen: [String: Int] = [:]
        return entries.compactMap(\.agent).map { run in
            let name = name(run)
            let ordinal = (seen[name] ?? 0) + 1
            seen[name] = ordinal
            return Item(id: key(run), title: ordinal > 1 ? "\(name) (\(ordinal))" : name, run: run)
        }
    }

    /// `key`: görev kimliği ya da onu başlatan çağrının kimliği.
    public static func run(_ key: String, in entries: [TerminalChatEntry]) -> TerminalChatAgentRun? {
        entries.lazy.compactMap(\.agent).first { $0.agentID == key || $0.toolUseID == key }
    }

    public static func key(_ run: TerminalChatAgentRun) -> String { run.agentID ?? run.toolUseID }

    public static func name(_ run: TerminalChatAgentRun) -> String {
        let name = run.description.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if !name.isEmpty { return name }
        return run.agentType.isEmpty ? "Subagent" : run.agentType
    }

    public static func stateWord(_ status: TerminalChatAgentRun.Status) -> String {
        switch status {
        case .running, .background: "Working"
        case .completed: "Completed"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }

    /// Transkripti olmayan / henüz boş alt ajanın satırı.
    public static func placeholder(_ run: TerminalChatAgentRun?) -> String {
        switch run?.status {
        case nil: "This subagent ran before the chat was cleared"
        case .running, .background: "No steps yet"
        case .stopped: "Stopped before replying"
        case .completed, .failed: "Ended without a reply"
        }
    }

    /// Altbilginin sağı: `opus · general-purpose · 31k tokens`.
    public static func details(_ run: TerminalChatAgentRun) -> String {
        var parts = [run.model ?? "", run.agentType].filter { !$0.isEmpty }
        if let tokens = run.tokens { parts.append("\(TerminalChatFormat.tokens(tokens)) tokens") }
        return parts.joined(separator: " · ")
    }

    /// Alt ajanın verilen görevi, sohbetteki gibi bir kullanıcı balonu.
    public static func promptEntry(_ run: TerminalChatAgentRun) -> TerminalChatEntry? {
        guard !run.prompt.isEmpty else { return nil }
        return TerminalChatEntry(id: "subagent-prompt", author: .user, text: run.prompt, timestamp: nil)
    }
}
