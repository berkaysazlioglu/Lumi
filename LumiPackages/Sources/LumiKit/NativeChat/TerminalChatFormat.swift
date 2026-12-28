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

    /// Turun süresi, saniyesine kadar: `42s`, `4m 11s`, `1h 2m 3s`.
    public static func clock(seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let rest = "\(total % 60)s"
        if hours > 0 { return "\(hours)h \(minutes)m \(rest)" }
        return minutes > 0 ? "\(minutes)m \(rest)" : rest
    }

    /// Tek çağrının süresi: `850ms`, `4s`, `1m 3s`.
    public static func callDuration(milliseconds: Int) -> String {
        milliseconds < 1_000 ? "\(max(0, milliseconds))ms" : clock(seconds: milliseconds / 1_000)
    }

    /// Tur çubuğu: `Worked for 4m 11s`. Süren turun saati ayrı çizilir
    /// (`Working for` + akan süre); süresi bilinmeyen turda yalnız sonuç yazar.
    public static func turnTitle(_ turn: TerminalChatTurn) -> String {
        let verb = switch turn.outcome {
        case .running: "Working"
        case .completed: "Worked"
        case .interrupted: "Interrupted"
        case .failed: "Failed"
        }
        guard turn.outcome != .running, let elapsedMs = turn.elapsedMs else { return verb }
        let joint = turn.outcome == .completed ? "for" : "after"
        return "\(verb) \(joint) \(clock(seconds: max(1, elapsedMs / 1_000)))"
    }

    /// Düşünce satırı: `Thought for 12s`; başı / sonu bilinmiyorsa `Thought`.
    public static func thoughtTitle(_ thought: TerminalChatReasoning) -> String {
        guard let start = thought.startedAt, let end = thought.endedAt, end >= start else { return "Thought" }
        return "Thought for \(clock(seconds: max(1, Int(end.timeIntervalSince(start)))))"
    }

    /// Çağrının sağındaki künye: `exit 1 · 4s` (başarılı kod yazılmaz).
    public static func callMetadata(_ call: TerminalChatToolCall) -> (exit: String?, duration: String?) {
        let exit = call.exitCode.flatMap { $0 == 0 ? nil : "exit \($0)" }
        return (exit, call.durationMs.map { callDuration(milliseconds: $0) })
    }

    /// Ajan kartının alt satırı: `26 tool uses · 122k tokens · 6m 51s`.
    public static func agentStats(_ run: TerminalChatAgentRun) -> String {
        var parts: [String] = []
        if let toolUses = run.toolUses { parts.append(toolUses == 1 ? "1 tool use" : "\(toolUses) tool uses") }
        if let tokens = run.tokens { parts.append("\(self.tokens(tokens)) tokens") }
        if let durationMs = run.durationMs { parts.append(duration(milliseconds: durationMs)) }
        return parts.joined(separator: " · ")
    }

    /// Sıkıştırma ayracı: `Context compacted · 329k → 21k tokens`.
    public static func compactionTitle(_ compaction: TerminalChatCompaction) -> String {
        let title = compaction.trigger == .automatic ? "Context auto-compacted" : "Context compacted"
        switch (compaction.preTokens, compaction.postTokens) {
        case (let before?, let after?): return "\(title) · \(tokens(before)) → \(tokens(after)) tokens"
        case (let before?, nil): return "\(title) · from \(tokens(before)) tokens"
        case (nil, let after?): return "\(title) · now \(tokens(after)) tokens"
        case (nil, nil): return title
        }
    }

    private static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))" : "\(rounded)"
    }
}
