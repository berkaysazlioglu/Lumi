import Foundation

/// Bir çağrının şu anki hâli. Biten turda sonucu gelmemiş çağrı koşmuyordur:
/// `unknown` — ne nabız atar ne tik alır.
public enum TerminalChatCallState: Sendable, Equatable {
    case running
    case done
    case failed
    case interrupted
    case unknown

    public init(_ call: TerminalChatToolCall, isTurnRunning: Bool) {
        if call.isInterrupted {
            self = .interrupted
        } else if call.isError {
            self = .failed
        } else if call.isFinished {
            self = .done
        } else {
            self = isTurnRunning ? .running : .unknown
        }
    }
}

/// Araç satırındaki sözcükler (karar 214): fiil + hedef — `Read  parser.ts`,
/// `Tried to edit  a.swift`, `Linear / list issues  …`; komutta yalnız komut.
public struct TerminalChatToolPhrase: Sendable, Equatable {
    public struct Integration: Sendable, Equatable {
        public let server: String
        public let tool: String
    }

    /// Soluk ilk sözcük; komutta ve entegrasyonda `nil`.
    public let verb: String?
    public let integration: Integration?
    public let target: String
    /// Hedef tıklanınca açılacak dosya.
    public let filePath: String?
    public let isCommand: Bool
    /// Satır komutu kısalttı ya da yerine açıklamasını yazdı: tamamı.
    public let fullCommand: String?

    /// Kutuya gerek bırakmayan en uzun komut.
    private static let maxInlineCommandLength = 80

    public init(_ call: TerminalChatToolCall, isTurnRunning: Bool) {
        let state = TerminalChatCallState(call, isTurnRunning: isTurnRunning)
        isCommand = call.category == .command
        guard !isCommand else {
            let command = call.detail.isEmpty ? call.label : call.detail
            let row = Self.commandRow(call)
            verb = nil
            integration = nil
            filePath = nil
            target = row
            fullCommand = row == command && row.count <= Self.maxInlineCommandLength ? nil : command
            return
        }
        integration = call.category == .mcp ? Self.integration(call) : nil
        verb = integration == nil ? Self.verb(call.category, state) ?? call.name : nil
        filePath = call.category == .read || call.category == .fileChange ? call.filePath : nil
        target = Self.target(call)
        fullCommand = nil
    }

    /// Komut satırının metni: ajanın açıklaması, yoksa komutun ilk gerçek satırı.
    public static func commandRow(_ call: TerminalChatToolCall) -> String {
        let command = call.detail.isEmpty ? call.label : call.detail
        let summary = TerminalChatCommandText.collapsed(call.summary ?? "")
        guard summary.isEmpty || summary == TerminalChatCommandText.collapsed(command) else { return summary }
        return TerminalChatCommandText.row(command)
    }

    /// Canlı araç satırının yanındaki son çağrı: komut metni ya da `Read parser.ts`.
    public static func preview(_ call: TerminalChatToolCall) -> String {
        guard call.category != .command else { return commandRow(call) }
        let name = call.category == .mcp ? integration(call).map { "\($0.server) / \($0.tool)" } : nil
        return [name ?? call.name, target(call)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func target(_ call: TerminalChatToolCall) -> String {
        switch call.category {
        case .read, .fileChange:
            return call.filePath.map { ($0 as NSString).lastPathComponent } ?? call.label
        case .webFetch:
            return call.label.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
        case .subagent:
            return call.summary ?? call.label
        default:
            return call.label
        }
    }

    // MARK: - Fiiller

    private static func verb(_ category: TerminalChatToolCategory, _ state: TerminalChatCallState) -> String? {
        let verbs: (running: String, done: String, failed: String)
        switch category {
        case .read: verbs = ("Reading", "Read", "Tried to read")
        case .fileChange: verbs = ("Editing", "Edited", "Tried to edit")
        case .search: verbs = ("Searching", "Searched", "Tried to search")
        case .listFiles: verbs = ("Listing", "Listed", "Tried to list")
        case .webSearch: verbs = ("Searching the web", "Searched the web", "Tried to search the web")
        case .webFetch: verbs = ("Fetching", "Fetched", "Tried to fetch")
        case .plan: verbs = ("Updating the plan", "Updated the plan", "Tried to update the plan")
        case .subagent: return "Subagent"
        case .command, .browser, .mcp, .other: return nil
        }
        switch state {
        case .running: return verbs.running
        case .done: return verbs.done
        case .failed: return verbs.failed
        case .interrupted, .unknown: return nil
        }
    }

    // MARK: - Entegrasyon adı

    /// Sunucu adının önündeki dağıtım ekleri (`claude_ai_Linear`, `plugin_slack_slack`).
    private static let serverPrefix = #"^(?:claude_ai_|plugin_[^_]+_)"#

    static func integration(_ call: TerminalChatToolCall) -> Integration? {
        guard let server = call.server, !server.isEmpty else { return nil }
        let name = words(server.replacingOccurrences(of: serverPrefix, with: "", options: .regularExpression))
        return Integration(server: name.prefix(1).uppercased() + name.dropFirst(), tool: words(call.name))
    }

    private static func words(_ identifier: String) -> String {
        identifier.split(whereSeparator: { "_-. ".contains($0) }).joined(separator: " ")
    }
}

public extension TerminalChatToolCategory {
    /// Türün simgesi (SF Symbol adı).
    var iconName: String {
        switch self {
        case .read: "eye"
        case .search: "magnifyingglass"
        case .listFiles: "folder"
        case .command: "apple.terminal"
        case .fileChange: "pencil"
        case .webSearch, .webFetch, .browser: "globe"
        case .mcp: "powerplug"
        case .subagent: "cpu"
        case .plan: "checklist"
        case .other: Self.genericIconName
        }
    }

    static var genericIconName: String { "wrench" }
}
