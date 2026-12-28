import Foundation

public extension TerminalChatSlashCommands {
    /// Yeni konuşma açar: eski satırlar hemen gizlenir (karar 214).
    static let clearName = "clear"

    /// Codex 0.180'in komutları (karar 214). Yüzey gerçek TUI'de ölçüldü:
    /// menü, pencere ya da yan panel açanlar ve cevabını yalnız terminale
    /// yazanlar `terminal`dir. `/archive`, `/delete`, `/logout` bilerek yok.
    static let codexBuiltIn: [TerminalChatSlashCommand] = [
        .init(name: "compact", summary: "Summarize the conversation to free up context"),
        .init(name: clearName, summary: "Start a new conversation"),
        .init(name: "plan", summary: "Switch to Plan mode", argumentHint: "[prompt]"),
        .init(name: "init", summary: "Create an AGENTS.md file with instructions for Codex"),
        .init(name: "approve", summary: "Approve one retry of a recent auto-review denial"),
        .init(name: "new", summary: "Start a new conversation here or in a new worktree", surface: .terminal),
        .init(name: "model", summary: "Choose the model and reasoning effort", surface: .terminal),
        .init(name: "permissions", summary: "Choose what Codex is allowed to do", surface: .terminal),
        .init(name: "review", summary: "Review the current changes and find issues", surface: .terminal),
        .init(name: "diff", summary: "Show the git diff, including untracked files", surface: .terminal),
        .init(name: "status", summary: "Show session configuration and token usage", surface: .terminal),
        .init(name: "usage", summary: "Show plan usage", surface: .terminal),
        .init(name: "goal", summary: "Work toward a goal in persistent mode", argumentHint: "[objective]", surface: .terminal),
        .init(name: "side", summary: "Start a side conversation", argumentHint: "[question]", surface: .terminal),
        .init(name: "fork", summary: "Fork this conversation", surface: .terminal),
        .init(name: "resume", summary: "Resume another conversation", surface: .terminal),
        .init(name: "rename", summary: "Rename this conversation", surface: .terminal),
        .init(name: "agents", summary: "Open the agent command center", surface: .terminal),
        .init(name: "subagents", summary: "Switch between this session's subagents", surface: .terminal),
        .init(name: "ps", summary: "List background terminals", surface: .terminal),
        .init(name: "stop", summary: "Close background terminals", surface: .terminal),
        .init(name: "skills", summary: "Manage skills", surface: .terminal),
        .init(name: "mcp", summary: "List MCP tools", surface: .terminal),
        .init(name: "plugins", summary: "Browse plugins", surface: .terminal),
        .init(name: "hooks", summary: "View and manage hooks", surface: .terminal),
        .init(name: "memories", summary: "Configure memories", surface: .terminal),
        .init(name: "export", summary: "Export the conversation as Markdown", surface: .terminal),
        .init(name: "copy", summary: "Copy the last response", surface: .terminal),
        .init(name: "worktree", summary: "Continue in a new worktree", surface: .terminal),
        .init(name: "experimental", summary: "Toggle experimental features", surface: .terminal),
        .init(name: "theme", summary: "Choose a syntax highlighting theme", surface: .terminal),
        .init(name: "statusline", summary: "Configure the status line", surface: .terminal),
        .init(name: "title", summary: "Configure the terminal title", surface: .terminal),
        .init(name: "keymap", summary: "Remap shortcuts", surface: .terminal),
        .init(name: "vim", summary: "Toggle Vim mode in the terminal prompt", surface: .terminal),
        .init(name: "fast", summary: "Toggle faster replies (uses more of your plan)", surface: .terminal),
        .init(name: "feedback", summary: "Send feedback to OpenAI", surface: .terminal),
    ]
}

/// Codex'in `apply_patch` izin isteği: `*** Begin Patch` zarfı.
struct CodexPatchRequest {
    static let toolName = "apply_patch"
    let paths: [String]
    let diff: TerminalChatDiff?

    private static let fileMarkers = ["*** Add File: ", "*** Update File: ", "*** Delete File: "]

    static func parse(_ patch: String) -> CodexPatchRequest? {
        var paths: [String] = []
        var hunks: [DiffHunk] = []
        var lines: [DiffLine] = []
        func closeHunk() {
            if !lines.isEmpty { hunks.append(DiffHunk(header: "", lines: lines)) }
            lines = []
        }
        for line in patch.components(separatedBy: "\n") {
            if let marker = fileMarkers.first(where: line.hasPrefix) {
                closeHunk()
                paths.append(String(line.dropFirst(marker.count)))
            } else if line.hasPrefix("@@") {
                closeHunk()
            } else if !paths.isEmpty, let kind = kind(of: line) {
                lines.append(DiffLine(kind: kind, oldLineNumber: nil, newLineNumber: nil, text: String(line.dropFirst())))
            }
        }
        closeHunk()
        return paths.isEmpty ? nil : CodexPatchRequest(paths: paths, diff: TerminalChatDiff(hunks: hunks))
    }

    private static func kind(of line: String) -> DiffLine.Kind? {
        switch line.first {
        case "+": .addition
        case "-": .deletion
        case " ": .context
        default: nil
        }
    }
}

/// Mesajın ajanın kutusuna yazılmaya hazır hâli.
public enum TerminalChatOutgoingText {
    private static let escape = "\u{1B}"
    private static let visibleEscape = "␛"

    /// ESC yapıştırmayı erken bitirirdi. Codex'te sondaki `$skill` / `@dosya`
    /// öneri listesini açık bırakır ve Enter göndermek yerine listeden seçerdi:
    /// ardından gelen boşluk listeyi kapatır.
    public static func prepared(_ text: String, for provider: AgentProvider?) -> String {
        let safe = text.replacingOccurrences(of: escape, with: visibleEscape)
        guard provider == .codex, let last = safe.split(whereSeparator: \.isWhitespace).last,
              last.hasPrefix("$") || last.hasPrefix("@") else { return safe }
        return safe + " "
    }
}
