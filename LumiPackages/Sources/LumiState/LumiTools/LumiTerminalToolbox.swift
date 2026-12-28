import Foundation
import LumiKit

/// `LumiTerminalTools`'un yürütücüsü (karar 155): bu Mac'teki terminalleri
/// listeler, okur, açar, mesaj gönderir, tuş basar ve kapatır. Her sağlayıcıyla
/// çalışır; onay kapısı Claude Code'un kendi araç izni sorusudur.
@MainActor
public final class LumiTerminalToolbox: MCPToolHandling {
    private let terminals: TerminalListStore
    private let workspaces: ProjectWorkspaceStore
    private let repos: RepoStore
    private let transcripts: any TerminalTranscriptReading
    private let screenText: @MainActor (TerminalID) -> String
    private let trust: (any ClaudeWorkspaceTrusting)?
    /// Settings ▸ Agent ▸ Models kayıtları (karar 177).
    private let customModels: @MainActor () -> [CustomModel]
    private let directoryExists: (String) -> Bool
    private let now: @MainActor () -> Date

    public init(
        terminals: TerminalListStore,
        workspaces: ProjectWorkspaceStore,
        repos: RepoStore,
        transcripts: any TerminalTranscriptReading,
        screenText: @escaping @MainActor (TerminalID) -> String,
        trust: (any ClaudeWorkspaceTrusting)? = nil,
        customModels: @escaping @MainActor () -> [CustomModel] = { [] },
        directoryExists: @escaping (String) -> Bool = LumiProjectToolbox.isDirectory,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.terminals = terminals
        self.workspaces = workspaces
        self.repos = repos
        self.transcripts = transcripts
        self.screenText = screenText
        self.trust = trust
        self.customModels = customModels
        self.directoryExists = directoryExists
        self.now = now
    }

    public func call(name: String, arguments: Data) async -> MCPToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiTerminalTools.listTerminals: return try await listTerminals(args)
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

    private func listTerminals(_ args: [String: Any]) async throws -> MCPToolResult {
        let locations = terminalLocations()
        let filter = LumiToolSupport.string(args, "query")?.lowercased() ?? ""
        let date = now()
        // Karar 179: `view` verilirse yalnız o Custom View'ın üyeleri, view'daki sırayla.
        let viewName = LumiToolSupport.string(args, "view")
        let candidates = try viewName.map { try viewMembers(named: $0) }
            ?? terminals.terminals.sorted { $0.lastActivityAt > $1.lastActivityAt }
        var rows: [[String: Any]] = candidates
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
                if let sessionID = meta.claudeSessionID { row["session_id"] = sessionID }
                return row
            }
        guard !rows.isEmpty else {
            if let viewName { return MCPToolResult(text: "No terminal in view \"\(viewName)\" matches.") }
            return MCPToolResult(text: filter.isEmpty ? "No terminals are open in Lumi." : "No terminal matches \"\(filter)\".")
        }
        // Transkript okumak pahalı: yalnız view'ın (birkaç) terminali için.
        if viewName != nil {
            let metas = Dictionary(candidates.map { ($0.id.description, $0) }, uniquingKeysWith: { first, _ in first })
            for index in rows.indices {
                guard let id = rows[index]["id"] as? String, let meta = metas[id] else { continue }
                if let state = await conversationState(of: meta) { rows[index]["conversation"] = state }
            }
        }
        return MCPToolResult(text: LumiToolFormat.json(["terminals": rows]))
    }

    private func viewMembers(named name: String) throws -> [TerminalMeta] {
        terminals.customViews.members(of: try customView(named: name).id, among: terminals.terminals)
    }

    private func customView(named name: String) throws -> CustomTerminalView {
        let views = terminals.customViews.views
        guard let view = views.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            let names = views.map(\.name).joined(separator: ", ")
            throw LumiToolFailure("No custom view named \(name)." + (names.isEmpty ? "" : " Views: \(names)."))
        }
        return view
    }

    /// Claude terminalinin konuşması: `empty` (yeni ya da `/clear` sonrası — `/clear`
    /// yeni oturum kimliği getirir, transkripti henüz mesajsızdır) ya da `started`.
    /// Oturum kimliği bilinmeyen terminalde `nil`.
    private func conversationState(of meta: TerminalMeta) async -> String? {
        guard meta.provider == .claude, let sessionID = meta.claudeSessionID else { return nil }
        let messages = await transcripts.recentClaudeMessages(sessionID: sessionID, cwd: meta.repoPath)
        return messages.contains { $0.role == .user || $0.role == .assistant } ? "started" : "empty"
    }

    // MARK: - read_terminal

    private func readTerminal(_ args: [String: Any]) async throws -> MCPToolResult {
        let meta = try terminal(args)
        let header = LumiToolFormat.header(for: meta, status: LumiToolSupport.status(of: meta, in: terminals))
        if let sessionID = meta.claudeSessionID {
            let messages = await transcripts.recentClaudeMessages(sessionID: sessionID, cwd: meta.repoPath)
            if !messages.isEmpty {
                let limit = Self.limit(args["limit"], default: LumiTerminalTools.defaultMessageLimit)
                return MCPToolResult(text: header + "\n\n" + LumiToolFormat.transcript(messages, limit: limit))
            }
        }
        let lines = Self.limit(args["limit"], default: LumiTerminalTools.defaultScreenLines)
        let tail = RemoteMCPFormat.screenTail(screenText(meta.id), lines: lines)
        return MCPToolResult(text: header + "\n\nLast screen lines:\n" + (tail.isEmpty ? "(screen is empty)" : tail))
    }

    // MARK: - start_terminal

    /// Açılacak terminalin komutu ve kart başlığı.
    private struct Launch {
        let label: String
        let command: String?
        let task: String?
        let needsTrust: Bool
    }

    private func startTerminal(_ args: [String: Any]) throws -> MCPToolResult {
        let path = try LumiToolSupport.path(args)
        guard directoryExists(path) else { throw LumiToolFailure("\(path) is not an existing folder.") }
        let launch = try launch(args)
        // Bilinmeyen view terminal açılmadan reddedilir; üyelik `.spawned` olayında yazılır.
        let view = try LumiToolSupport.string(args, "view").map { try customView(named: $0) }
        // İlk prompt ilk-açılış güven menüsünde takılmasın (karar 89 ile aynı).
        if launch.needsTrust { trust?.markTrusted(repoPath: path) }
        // Aracı çağıran ajan başka bir terminalde çalışıyor: yeni terminal seçimi
        // ve klavyeyi ondan almaz (seçili terminal yoksa alır).
        guard let meta = terminals.spawn(
            in: path, command: launch.command, task: launch.task, joining: view?.id, inBackground: true
        ) else {
            throw LumiToolFailure("Lumi could not open a terminal in \(path).")
        }
        let joined = view.map { " in view \"\($0.name)\"" } ?? ""
        return MCPToolResult(text: "Started \(launch.label) at \(path)\(joined) — terminal id \(meta.id).")
    }

    private func launch(_ args: [String: Any]) throws -> Launch {
        let kind = LumiToolSupport.string(args, "kind") ?? "claude"
        let prompt = LumiToolSupport.string(args, "prompt")
        let model = try LumiToolSupport.string(args, "model").map { raw in
            guard let alias = ClaudeModelAlias(rawValue: raw) else { throw LumiToolFailure("Unknown model \(raw).") }
            return alias
        }
        if model != nil, kind != "claude" { throw LumiToolFailure("model applies to kind \"claude\" only.") }
        let customName = LumiToolSupport.string(args, "custom_model")
        if customName != nil, kind != "custom" { throw LumiToolFailure("custom_model applies to kind \"custom\" only.") }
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
            guard let record = customModels().first(where: { $0.isDeepSeek && $0.apiKey != nil }) else {
                throw LumiToolFailure("DeepSeek is not set up; the user adds it in Lumi ▸ Settings ▸ Agent ▸ Models.")
            }
            return Launch(label: record.name, command: withPrompt(record.launchCommand), task: record.name, needsTrust: true)
        case "custom":
            let record = try customModel(named: customName)
            return Launch(label: record.name, command: withPrompt(record.launchCommand), task: record.name, needsTrust: true)
        case "shell":
            if prompt != nil { throw LumiToolFailure("A shell takes no prompt; start it, then use send_to_terminal.") }
            return Launch(label: "a shell", command: nil, task: "Bash", needsTrust: false)
        default:
            throw LumiToolFailure("Unknown kind \(kind); use claude, codex, deepseek, custom or shell.")
        }
    }

    private func customModel(named name: String?) throws -> CustomModel {
        let records = customModels()
        let names = records.map(\.name).joined(separator: ", ")
        let available = records.isEmpty
            ? "No models are set up; the user adds them in Lumi ▸ Settings ▸ Agent ▸ Models."
            : "Available: \(names)."
        guard let name else { throw LumiToolFailure("kind \"custom\" needs custom_model. \(available)") }
        guard let record = records.first(where: { $0.name.compare(name, options: .caseInsensitive) == .orderedSame })
        else { throw LumiToolFailure("No model named \(name). \(available)") }
        return record
    }

    // MARK: - send_to_terminal / press_key / close_terminal

    private func sendToTerminal(_ args: [String: Any]) throws -> MCPToolResult {
        let meta = try terminal(args)
        guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LumiToolFailure("text is required.")
        }
        let title = "\"\(meta.displayTitle)\""
        guard args["submit"] as? Bool ?? true else {
            guard terminals.paste(text, into: meta.id) else { throw LumiToolFailure("Writing to \(title) failed.") }
            return MCPToolResult(text: "Pasted into \(title) without pressing Enter.")
        }
        // Karar 198: prompt kuyruğu kalktı — meşgul ya da karar bekleyen ajana
        // hiçbir şey yazılmaz. Shell'in durumu turn taşımaz, ona hep yazılır.
        if meta.provider != nil, !LumiToolSupport.isReadyForPrompt(meta, in: terminals) {
            let status = LumiToolSupport.status(of: meta, in: terminals)
            throw LumiToolFailure(
                "\(title) is not waiting for input (status: \(status)); nothing was sent. "
                    + "Try again once list_terminals shows it waiting or idle."
            )
        }
        guard terminals.submit(text, to: meta.id) else { throw LumiToolFailure("Writing to \(title) failed.") }
        return MCPToolResult(text: "Sent to \(title) (\(meta.id)).")
    }

    private func pressKey(_ args: [String: Any]) throws -> MCPToolResult {
        let meta = try terminal(args)
        guard let key = LumiToolSupport.string(args, "key").flatMap(TerminalKey.init(rawValue:)) else {
            throw LumiToolFailure("key must be one of: \(TerminalKey.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard terminals.press(key, in: meta.id) else { throw LumiToolFailure("Writing to \"\(meta.displayTitle)\" failed.") }
        return MCPToolResult(text: "Pressed \(key.rawValue) in \"\(meta.displayTitle)\".")
    }

    private func closeTerminal(_ args: [String: Any]) throws -> MCPToolResult {
        let meta = try terminal(args)
        terminals.close(meta.id)
        return MCPToolResult(text: "Closed \"\(meta.displayTitle)\" (\(meta.id)).")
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
