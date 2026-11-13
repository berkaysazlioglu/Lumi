import Foundation
import LumiKit

/// `LumiTerminalTools`'un yürütücüsü (karar 155): bu Mac'teki terminalleri
/// listeler, okur, açar, mesaj gönderir, tuş basar ve kapatır. Orchestrator'ın
/// toolbox'ından farkı her sağlayıcıyla çalışması ve izleme listesine
/// dokunmamasıdır; onay kapısı Claude Code'un kendi araç izni sorusudur.
@MainActor
public final class LumiTerminalToolbox: OrchestratorToolHandling {
    private let terminals: TerminalListStore
    private let workspaces: ProjectWorkspaceStore
    private let repos: RepoStore
    private let transcripts: any TerminalTranscriptReading
    private let screenText: @MainActor (TerminalID) -> String
    private let promptQueue: PromptQueueStore?
    private let trust: (any ClaudeWorkspaceTrusting)?
    /// DeepSeek kuruluysa launch komutu (karar 54); değilse `nil`.
    private let deepSeekCommand: @MainActor () -> String?
    private let directoryExists: (String) -> Bool
    private let now: @MainActor () -> Date

    public init(
        terminals: TerminalListStore,
        workspaces: ProjectWorkspaceStore,
        repos: RepoStore,
        transcripts: any TerminalTranscriptReading,
        screenText: @escaping @MainActor (TerminalID) -> String,
        promptQueue: PromptQueueStore? = nil,
        trust: (any ClaudeWorkspaceTrusting)? = nil,
        deepSeekCommand: @escaping @MainActor () -> String? = { nil },
        directoryExists: @escaping (String) -> Bool = LumiProjectToolbox.isDirectory,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.terminals = terminals
        self.workspaces = workspaces
        self.repos = repos
        self.transcripts = transcripts
        self.screenText = screenText
        self.promptQueue = promptQueue
        self.trust = trust
        self.deepSeekCommand = deepSeekCommand
        self.directoryExists = directoryExists
        self.now = now
    }

    public func call(name: String, arguments: Data) async -> OrchestratorToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiTerminalTools.listTerminals: return listTerminals(args)
            case LumiTerminalTools.readTerminal: return try await readTerminal(args)
            case LumiTerminalTools.startTerminal: return try startTerminal(args)
            case LumiTerminalTools.sendToTerminal: return try sendToTerminal(args)
            case LumiTerminalTools.pressKey: return try pressKey(args)
            case LumiTerminalTools.closeTerminal: return try closeTerminal(args)
            default: return .failure("Unknown tool \(name).")
            }
        } catch let failure as LumiToolFailure {
            return .failure(failure.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - list_terminals

    private func listTerminals(_ args: [String: Any]) -> OrchestratorToolResult {
        let locations = terminalLocations()
        let filter = LumiToolSupport.string(args, "query")?.lowercased() ?? ""
        let date = now()
        let rows: [[String: Any]] = terminals.terminals
            .sorted { $0.lastActivityAt > $1.lastActivityAt }
            .compactMap { meta in
                let location = locations[meta.repoPath] ?? fallbackLocation(for: meta.repoPath)
                let haystack = [meta.displayTitle, meta.repoPath, location.project, location.checkout ?? "", location.branch ?? ""]
                    .joined(separator: " ").lowercased()
                guard filter.isEmpty || haystack.contains(filter) else { return nil }
                var row = LumiToolSupport.summary(meta, in: terminals, now: date)
                row["project"] = location.project
                row["path"] = meta.repoPath
                if let checkout = location.checkout { row["checkout"] = checkout }
                if let branch = location.branch { row["branch"] = branch }
                if location.isLoose { row["loose"] = true }
                if terminals.isMinimized(meta.id) { row["minimized"] = true }
                if terminals.activeTerminalID == meta.id { row["focused"] = true }
                return row
            }
        guard !rows.isEmpty else {
            return OrchestratorToolResult(text: filter.isEmpty ? "No terminals are open in Lumi." : "No terminal matches \"\(filter)\".")
        }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(["terminals": rows]))
    }

    // MARK: - read_terminal

    private func readTerminal(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let meta = try terminal(args)
        let header = OrchestratorToolFormat.header(for: meta, status: LumiToolSupport.status(of: meta, in: terminals))
        if let sessionID = meta.claudeSessionID {
            let messages = await transcripts.recentClaudeMessages(sessionID: sessionID, cwd: meta.repoPath)
            if !messages.isEmpty {
                let limit = Self.limit(args["limit"], default: LumiTerminalTools.defaultMessageLimit)
                return OrchestratorToolResult(text: header + "\n\n" + OrchestratorToolFormat.transcript(messages, limit: limit))
            }
        }
        let lines = Self.limit(args["limit"], default: LumiTerminalTools.defaultScreenLines)
        let tail = RemoteMCPFormat.screenTail(screenText(meta.id), lines: lines)
        return OrchestratorToolResult(text: header + "\n\nLast screen lines:\n" + (tail.isEmpty ? "(screen is empty)" : tail))
    }

    // MARK: - start_terminal

    /// Açılacak terminalin komutu ve kart başlığı.
    private struct Launch {
        let label: String
        let command: String?
        let task: String?
        let needsTrust: Bool
    }

    private func startTerminal(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let path = try LumiToolSupport.path(args)
        guard directoryExists(path) else { throw LumiToolFailure("\(path) is not an existing folder.") }
        let launch = try launch(args)
        // İlk prompt ilk-açılış güven menüsünde takılmasın (karar 89 ile aynı).
        if launch.needsTrust { trust?.markTrusted(repoPath: path) }
        guard let meta = terminals.spawn(in: path, command: launch.command, task: launch.task) else {
            throw LumiToolFailure("Lumi could not open a terminal in \(path).")
        }
        return OrchestratorToolResult(text: "Started \(launch.label) at \(path) — terminal id \(meta.id).")
    }

    private func launch(_ args: [String: Any]) throws -> Launch {
        let kind = LumiToolSupport.string(args, "kind") ?? "claude"
        let prompt = LumiToolSupport.string(args, "prompt")
        let model = try LumiToolSupport.string(args, "model").map { raw in
            guard let alias = ClaudeModelAlias(rawValue: raw) else { throw LumiToolFailure("Unknown model \(raw).") }
            return alias
        }
        if model != nil, kind != "claude" { throw LumiToolFailure("model applies to kind \"claude\" only.") }
        func withPrompt(_ command: String) -> String {
            prompt.map { command + " " + shellQuoted($0) } ?? command
        }
        switch kind {
        case "claude":
            let base = model?.launchCommand ?? AgentProvider.claude.launchCommand
            return Launch(label: "Claude", command: withPrompt(base), task: nil, needsTrust: true)
        case "codex":
            return Launch(label: "Codex", command: withPrompt(AgentProvider.codex.launchCommand), task: nil, needsTrust: false)
        case "deepseek":
            guard let base = deepSeekCommand() else {
                throw LumiToolFailure("DeepSeek is not set up; the user adds the API key in Lumi ▸ Settings ▸ Agent.")
            }
            return Launch(label: "DeepSeek", command: withPrompt(base), task: "DeepSeek", needsTrust: true)
        case "shell":
            if prompt != nil { throw LumiToolFailure("A shell takes no prompt; start it, then use send_to_terminal.") }
            return Launch(label: "a shell", command: nil, task: "Bash", needsTrust: false)
        default:
            throw LumiToolFailure("Unknown kind \(kind); use claude, codex, deepseek or shell.")
        }
    }

    // MARK: - send_to_terminal / press_key / close_terminal

    private func sendToTerminal(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let meta = try terminal(args)
        guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LumiToolFailure("text is required.")
        }
        let title = "\"\(meta.displayTitle)\""
        guard args["submit"] as? Bool ?? true else {
            guard terminals.paste(text, into: meta.id) else { throw LumiToolFailure("Writing to \(title) failed.") }
            return OrchestratorToolResult(text: "Pasted into \(title) without pressing Enter.")
        }
        // Kuyruk yalnız ajanın turn'ü içindir; shell'in durumu turn taşımaz.
        guard meta.provider != nil, LumiToolSupport.delivery(for: meta, in: terminals) == .queued, let promptQueue else {
            guard terminals.submit(text, to: meta.id) else { throw LumiToolFailure("Writing to \(title) failed.") }
            return OrchestratorToolResult(text: "Sent to \(title) (\(meta.id)).")
        }
        promptQueue.enqueue(text, for: meta.id)
        let paused = promptQueue.isPaused(meta.id) ? " Its queue is paused, so it waits until the user resumes it." : ""
        return OrchestratorToolResult(
            text: "\(title) is busy — queued at position \(promptQueue.count(for: meta.id)); it is sent when the agent finishes its current turn.\(paused)"
        )
    }

    private func pressKey(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let meta = try terminal(args)
        guard let key = LumiToolSupport.string(args, "key").flatMap(TerminalKey.init(rawValue:)) else {
            throw LumiToolFailure("key must be one of: \(TerminalKey.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard terminals.press(key, in: meta.id) else { throw LumiToolFailure("Writing to \"\(meta.displayTitle)\" failed.") }
        return OrchestratorToolResult(text: "Pressed \(key.rawValue) in \"\(meta.displayTitle)\".")
    }

    private func closeTerminal(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let meta = try terminal(args)
        terminals.close(meta.id)
        return OrchestratorToolResult(text: "Closed \"\(meta.displayTitle)\" (\(meta.id)).")
    }

    // MARK: - Ortak

    private func terminal(_ args: [String: Any]) throws -> TerminalMeta {
        try LumiToolSupport.resolveTerminal(try LumiToolSupport.requiredString(args, "terminal_id"), in: terminals.terminals)
    }

    static func limit(_ raw: Any?, default value: Int) -> Int {
        min(max((raw as? NSNumber)?.intValue ?? value, 1), LumiTerminalTools.maxLimit)
    }

    private struct Location {
        let project: String
        let checkout: String?
        let branch: String?
        var isLoose = false
    }

    /// Terminal yolu → Projects'teki yeri: checkout ya da `Other` dizini.
    private func terminalLocations() -> [String: Location] {
        let snapshot = ProjectTree.snapshot(
            favoritePaths: workspaces.sidebarProjectPaths,
            repos: repos.repos,
            workspaces: workspaces.records,
            terminals: terminals.terminals
        )
        var locations: [String: Location] = [:]
        for project in snapshot.projects {
            for checkout in project.checkouts {
                locations[checkout.path] = Location(project: project.name, checkout: checkout.title, branch: checkout.branch)
            }
        }
        for group in snapshot.others {
            locations[group.path] = Location(project: ProjectTree.otherTitle, checkout: group.label, branch: nil, isLoose: true)
        }
        return locations
    }

    private func fallbackLocation(for path: String) -> Location {
        Location(project: repos.repo(at: path)?.name ?? (path as NSString).lastPathComponent, checkout: nil, branch: nil)
    }
}
