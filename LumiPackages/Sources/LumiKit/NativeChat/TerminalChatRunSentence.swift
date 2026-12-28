import Foundation

/// Kapalı araç satırının cümlesi (karar 214): çağrılar türüne göre, ilk görülme
/// sırasıyla sayılır — `Read 3 files, searched 2 times, and ran 1 command`.
/// Sayılan çağrıdır, benzersiz dosya değil; tek çağrıda birden çok dosya
/// değiştiren yama (Codex `apply_patch`) dosya sayısı kadar sayılır.
public struct TerminalChatRunSentence: Sendable, Equatable {
    /// Sürüyorsa geniş zaman (`Reading 3 files`), bittiyse geçmiş zaman.
    public let text: String
    public let iconName: String
    /// Tek komutluk bitmiş satır `Ran 1 command` yerine komutun kendisini yazar.
    public let isCommandText: Bool
    /// Canlı satırın yanındaki son çağrı.
    public let latest: String?
    public let failedCount: Int
    public let interruptedCount: Int
    /// Her çağrı hatasız bitti.
    public let isSucceeded: Bool

    public init(_ steps: [TerminalChatRunStep], isLive: Bool) {
        let calls = steps.compactMap(\.call)
        let counts = Self.counts(steps)
        let lone = Self.loneCommand(steps)
        isCommandText = lone != nil && !isLive
        text = isLive ? Self.sentence(counts, isLive: true)
            : lone.map(TerminalChatToolPhrase.commandRow) ?? Self.sentence(counts, isLive: false)
        iconName = counts.count == 1 ? counts[0].category.iconName : TerminalChatToolCategory.genericIconName
        latest = isLive ? calls.last.map(TerminalChatToolPhrase.preview) : nil
        interruptedCount = calls.filter(\.isInterrupted).count
        failedCount = calls.filter { $0.isError && !$0.isInterrupted }.count
        isSucceeded = !isLive && !counts.isEmpty && calls.allSatisfy { $0.isFinished && !$0.isError && !$0.isInterrupted }
    }

    /// ` · 1 failed, 2 interrupted`; ikisi de yoksa `nil`.
    public var outcomeText: String? {
        var parts: [String] = []
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if interruptedCount > 0 { parts.append("\(interruptedCount) interrupted") }
        return parts.isEmpty ? nil : "· " + parts.joined(separator: ", ")
    }

    /// Satırın tek üyesi bir komutsa o komut.
    public static func loneCommand(_ steps: [TerminalChatRunStep]) -> TerminalChatToolCall? {
        let counts = counts(steps)
        guard counts.count == 1, counts[0].category == .command, counts[0].count == 1 else { return nil }
        return steps.lazy.compactMap(\.call).first
    }

    // MARK: - Sayım

    private typealias Count = (category: TerminalChatToolCategory, count: Int)

    private static func counts(_ steps: [TerminalChatRunStep]) -> [Count] {
        var counts: [Count] = []
        for step in steps {
            let item: Count
            switch step {
            case .call(let call) where call.category == .fileChange: item = (.fileChange, max(1, call.changes.count))
            case .call(let call): item = (call.category == .webFetch ? .webSearch : call.category, 1)
            case .plan: item = (.plan, 1)
            case .thought: continue
            }
            if let index = counts.firstIndex(where: { $0.category == item.category }) {
                counts[index].count += item.count
            } else {
                counts.append(item)
            }
        }
        return counts
    }

    private static func sentence(_ counts: [Count], isLive: Bool) -> String {
        guard !counts.isEmpty else { return isLive ? "Thinking" : "Thought" }
        let clauses = counts.enumerated().map { index, item in
            let clause = clause(item, isLive: isLive)
            return index == 0 ? clause : clause.prefix(1).lowercased() + clause.dropFirst()
        }
        switch clauses.count {
        case 1: return clauses[0]
        case 2: return "\(clauses[0]) and \(clauses[1])"
        default: return clauses.dropLast().joined(separator: ", ") + ", and " + clauses[clauses.count - 1]
        }
    }

    private static func clause(_ item: Count, isLive: Bool) -> String {
        let count = item.count
        func counted(_ one: String, _ many: String) -> String { count == 1 ? "1 \(one)" : "\(count) \(many)" }
        func times(_ phrase: String) -> String { count == 1 ? phrase : "\(phrase) \(count) times" }
        switch item.category {
        case .read: return (isLive ? "Reading " : "Read ") + counted("file", "files")
        case .search: return (isLive ? "Searching " : "Searched ") + counted("time", "times")
        case .listFiles: return (isLive ? "Listing " : "Listed ") + counted("directory", "directories")
        case .command: return (isLive ? "Running " : "Ran ") + counted("command", "commands")
        case .fileChange: return (isLive ? "Editing " : "Edited ") + counted("file", "files")
        case .webSearch, .webFetch: return (isLive ? "Searching the web " : "Searched the web ") + counted("time", "times")
        case .browser: return times(isLive ? "Using the browser" : "Used the browser")
        case .mcp: return (isLive ? "Using " : "Used ") + counted("integration", "integrations")
        case .subagent: return (isLive ? "Running " : "Ran ") + counted("agent", "agents")
        case .plan: return times(isLive ? "Updating the plan" : "Updated the plan")
        case .other: return (isLive ? "Using " : "Used ") + counted("tool", "tools")
        }
    }
}
