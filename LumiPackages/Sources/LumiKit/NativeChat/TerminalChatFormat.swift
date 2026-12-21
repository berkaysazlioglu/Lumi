import Foundation

/// Chat kartlarındaki sayaç metinleri (karar 196) — saf.
public enum TerminalChatFormat {
    private static let thousand = 1_000
    private static let million = 1_000_000

    /// `1500` → `1.5k`, `22140` → `22k`, `328854` → `329k`, `1_250_000` → `1.3M`.
    public static func tokens(_ count: Int) -> String {
        switch count {
        case ..<thousand:
            return "\(count)"
        case ..<(10 * thousand):
            return trimmed(Double(count) / Double(thousand)) + "k"
        case ..<million:
            return "\(Int((Double(count) / Double(thousand)).rounded()))k"
        default:
            return trimmed(Double(count) / Double(million)) + "M"
        }
    }

    /// `411456` → `6m 51s`, `42000` → `42s`, `3_700_000` → `1h 1m`.
    public static func duration(milliseconds: Int) -> String {
        let seconds = max(0, milliseconds / 1_000)
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m \(seconds % 60)s" }
        return "\(seconds)s"
    }

    /// Ajan kartının alt satırı: `26 tool uses · 122k tokens · 6m 51s`.
    public static func agentStats(_ run: TerminalChatAgentRun) -> String {
        var parts: [String] = []
        if let toolUses = run.toolUses { parts.append(toolUses == 1 ? "1 tool use" : "\(toolUses) tool uses") }
        if let tokens = run.tokens { parts.append("\(self.tokens(tokens)) tokens") }
        if let durationMs = run.durationMs { parts.append(duration(milliseconds: durationMs)) }
        return parts.joined(separator: " · ")
    }

    /// Sıkıştırma ayracı: `Conversation compacted · 329k → 21k tokens`.
    public static func compactionTitle(_ compaction: TerminalChatCompaction) -> String {
        let title = compaction.trigger == .automatic ? "Conversation auto-compacted" : "Conversation compacted"
        guard let before = compaction.preTokens, let after = compaction.postTokens else { return title }
        return "\(title) · \(tokens(before)) → \(tokens(after)) tokens"
    }

    private static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : "\(rounded)"
    }
}
