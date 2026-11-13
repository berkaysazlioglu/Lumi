import Foundation
import LumiKit

/// `LumiTaskTools`'un yürütücüsü (karar 155): Tasks ekranının store'unu sürer.
/// Yapılabilenler kaynağın beyanıyla sınırlıdır (karar 137); yazımlar birleşik
/// `PATCH` gecikmesini beklemeden gönderilir ki araç sonucu sunucunun cevabını
/// söylesin. Ajana verme, telefonun Start'ıyla aynı köprüden geçer.
@MainActor
public final class LumiTaskToolbox: OrchestratorToolHandling {
    /// Start akışı (proje eşleşmesi + checkout seçimi) — `RemoteTasksBridge`'in `task_start`'ı.
    public typealias AgentStarter = @MainActor (TaskKey, [String: Any]) async -> RemoteTaskCommandOutcome

    private let tasks: TasksStore
    private let startAgent: AgentStarter?

    public init(tasks: TasksStore, startAgent: AgentStarter? = nil) {
        self.tasks = tasks
        self.startAgent = startAgent
    }

    public func call(name: String, arguments: Data) async -> OrchestratorToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiTaskTools.listTaskSources: return listSources()
            case LumiTaskTools.addTaskSource: return try await addSource(args)
            case LumiTaskTools.removeTaskSource: return try removeSource(args)
            case LumiTaskTools.listTasks: return try await listTasks(args)
            case LumiTaskTools.getTask: return try getTask(args)
            case LumiTaskTools.updateTask: return try await updateTask(args)
            case LumiTaskTools.createTask: return try await createTask(args)
            case LumiTaskTools.startTaskAgent: return try await startTaskAgent(args)
            default: return .failure("Unknown tool \(name).")
            }
        } catch let failure as LumiToolFailure {
            return .failure(failure.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - Kaynaklar

    private func listSources() -> OrchestratorToolResult {
        guard tasks.hasSources else {
            return OrchestratorToolResult(text: "No task source is connected. Connect one with add_task_source.")
        }
        let rows: [[String: Any]] = tasks.sources.map { state in
            var row: [String: Any] = [
                "id": state.id.rawValue,
                "name": state.source.name,
                "kind": state.source.kind.rawValue,
                "state": Self.describe(state.phase),
                "tasks": tasks.entries.filter { $0.source == state.id }.count,
            ]
            if let url = state.source.baseURL { row["url"] = url }
            if let info = state.info {
                row["allows"] = info.capabilities.map(\.rawValue).sorted()
                row["writableFields"] = TaskField.allCases.filter(info.canWrite).map(\.rawValue)
                if let me = info.me { row["me"] = me.name }
            }
            row["statuses"] = tasks.catalog(of: state.id).statuses.map { ["id": $0.id.rawValue, "name": $0.name, "kind": $0.kind.rawValue] }
            return row
        }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(["sources": rows]))
    }

    private func addSource(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let url = try LumiToolSupport.requiredString(args, "url")
        let token = try LumiToolSupport.requiredString(args, "token")
        switch await tasks.connectSource(address: url, token: token, name: LumiToolSupport.string(args, "name") ?? "") {
        case .failure(let problem):
            throw LumiToolFailure(problem.message)
        case .success(let source):
            let count = tasks.entries.filter { $0.source == source.id }.count
            return OrchestratorToolResult(text: "Connected \"\(source.name)\" (id \(source.id.rawValue)) — \(count) task(s) loaded.")
        }
    }

    private func removeSource(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let state = try source(try LumiToolSupport.requiredString(args, "source"))
        tasks.removeSource(state.id)
        return OrchestratorToolResult(text: "Disconnected \"\(state.source.name)\". Its tasks on the server are untouched.")
    }

    // MARK: - Okuma

    private func listTasks(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        guard tasks.hasSources else { throw LumiToolFailure("No task source is connected. Connect one with add_task_source.") }
        let scope = try LumiToolSupport.string(args, "source").map(source)
        let status = LumiToolSupport.string(args, "status")
        if let status, !tasks.sources.contains(where: { (scope == nil || $0.id == scope?.id) && tasks.catalog(of: $0.id).resolving(status) != nil }) {
            throw LumiToolFailure("Unknown status \(status); use a status id from list_task_sources.")
        }
        // Tazeleme yalnız Tasks ekranı açıkken koşar (karar 137); araç her çağrıda tazeler.
        await tasks.refreshAll()
        let query = LumiToolSupport.string(args, "query")?.lowercased()
        let assignee = LumiToolSupport.string(args, "assignee")?.lowercased()
        let matches = tasks.entries.filter { entry in
            if let scope, entry.source != scope.id { return false }
            if let status, tasks.catalog(of: entry.source).resolving(status) != entry.item.status { return false }
            if let query, !Self.haystack(entry.item).contains(query) { return false }
            if let assignee, !matchesAssignee(entry, assignee) { return false }
            return true
        }
        let limit = min(max((args["limit"] as? NSNumber)?.intValue ?? LumiTaskTools.defaultListLimit, 1), LumiTaskTools.maxListLimit)
        var payload: [String: Any] = ["tasks": matches.prefix(limit).map(row)]
        if matches.count > limit { payload["more"] = "\(matches.count - limit) more — narrow the filters or raise limit." }
        let offline = tasks.sources.filter { $0.phase != .ready }.map { "\($0.source.name): \(Self.describe($0.phase))" }
        if !offline.isEmpty { payload["sourceProblems"] = offline }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(payload))
    }

    private func getTask(_ args: [String: Any]) throws -> OrchestratorToolResult {
        let entry = try task(args)
        var payload = row(entry)
        let item = entry.item
        if tasks.info(of: entry.source)?.canRead(.body) == true, let body = item.body, !body.isEmpty { payload["body"] = body }
        if let url = item.url { payload["url"] = url.absoluteString }
        if let due = item.dueDate { payload["dueDate"] = Self.date(due) }
        if let created = item.createdAt { payload["createdAt"] = Self.date(created) }
        if !item.images.isEmpty { payload["images"] = item.images.map(\.url.absoluteString) }
        return OrchestratorToolResult(text: OrchestratorToolFormat.json(payload))
    }

    // MARK: - Yazma

    private func updateTask(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let entry = try task(args)
        let key = entry.key
        let info = tasks.info(of: key.source)
        var changed: [String] = []
        if let status = try status(args, in: key.source) {
            tasks.move(key, to: status)
            changed.append("status")
        }
        if let title = LumiToolSupport.string(args, "title") {
            tasks.rename(key, to: title)
            changed.append("title")
        }
        if let raw = LumiToolSupport.string(args, "priority") {
            guard let priority = TaskPriority(rawValue: raw) else { throw LumiToolFailure("Unknown priority \(raw).") }
            guard info?.canWrite(.priority) == true else { throw LumiToolFailure("This source does not accept priority changes.") }
            tasks.setPriority(key, to: priority)
            changed.append("priority")
        }
        if let assignees = try assigneeChange(args, current: entry.item.assignees, in: key.source) {
            guard info?.canAssign == true else { throw LumiToolFailure("This source does not allow assigning from Lumi.") }
            tasks.setAssignees(key, to: assignees)
            changed.append("assignees")
        }
        guard !changed.isEmpty else { throw LumiToolFailure("Nothing to change: give status, title, priority or assignees.") }
        let failuresBefore = tasks.failureLog.first?.id
        await tasks.flushAll()
        if let latest = tasks.failureLog.first, latest.id != failuresBefore, latest.source == key.source {
            throw LumiToolFailure("The server rejected the change; the task is unchanged. \(latest.failure.summary)")
        }
        guard let updated = tasks.entry(key) else { throw LumiToolFailure("The task no longer exists.") }
        return OrchestratorToolResult(text: "Updated \(changed.joined(separator: ", ")).\n" + OrchestratorToolFormat.json(row(updated)))
    }

    private func createTask(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        let state = try sourceOrOnly(args)
        guard let info = state.info, info.supports(.create) else {
            throw LumiToolFailure("\"\(state.source.name)\" does not allow creating tasks.")
        }
        let title = try LumiToolSupport.requiredString(args, "title")
        let priority = try LumiToolSupport.string(args, "priority").map { raw in
            guard let value = TaskPriority(rawValue: raw) else { throw LumiToolFailure("Unknown priority \(raw).") }
            return value
        }
        let body = LumiToolSupport.string(args, "body")
        let assignees = try people(args, "assignees", in: state.id) ?? []
        if !assignees.isEmpty, !info.canAssign { throw LumiToolFailure("\"\(state.source.name)\" does not allow assigning from Lumi.") }
        let draft = TaskDraft(
            title: title,
            body: info.canWrite(.body) ? body : nil,
            status: try status(args, in: state.id) ?? tasks.catalog(of: state.id).defaultStatus.id,
            priority: info.canWrite(.priority) && priority != TaskPriority.none ? priority : nil,
            assignees: info.fittingAssignees(assignees)
        )
        switch await tasks.createTask(draft, in: state.id) {
        case .success(let key):
            return OrchestratorToolResult(text: "Created task \(key.id) in \"\(state.source.name)\".")
        case .failure(let failure):
            throw LumiToolFailure("Couldn't create the task: \(failure.summary)")
        }
    }

    private func startTaskAgent(_ args: [String: Any]) async throws -> OrchestratorToolResult {
        guard let startAgent else { throw LumiToolFailure("Starting task agents is not available.") }
        let entry = try task(args)
        var payload: [String: Any] = [:]
        if let project = LumiToolSupport.string(args, "project_path") { payload["projectPath"] = OrchestratorToolbox.normalizedPath(project) }
        if let checkout = LumiToolSupport.string(args, "checkout_path") { payload["checkoutPath"] = OrchestratorToolbox.normalizedPath(checkout) }
        if let model = LumiToolSupport.string(args, "model") {
            guard ClaudeModelAlias(rawValue: model) != nil else { throw LumiToolFailure("Unknown model \(model).") }
            payload["model"] = model
        }
        let outcome = await startAgent(entry.key, payload)
        guard outcome.ok else {
            let reason = outcome.error == "no_project"
                ? "Lumi could not match the task to a project; pass project_path from list_projects."
                : outcome.error ?? "unknown error"
            throw LumiToolFailure("Couldn't start an agent: \(reason)")
        }
        let project = outcome.data?["projectPath"].map { " in \($0)" } ?? ""
        return OrchestratorToolResult(
            text: "Started a Claude agent on \"\(entry.item.title)\"\(project). The task moved to In Progress; find its terminal with list_terminals."
        )
    }

    // MARK: - Çözümleme

    /// Kimlik ya da ad (büyük/küçük harf duyarsız).
    private func source(_ raw: String) throws -> TasksStore.SourceState {
        if let exact = tasks.sources.first(where: { $0.id.rawValue == raw }) { return exact }
        let matches = tasks.sources.filter { $0.source.name.caseInsensitiveCompare(raw) == .orderedSame }
        guard matches.count == 1, let match = matches.first else {
            throw LumiToolFailure(matches.isEmpty ? "No task source named \(raw); see list_task_sources." : "Several sources are named \(raw); use the id.")
        }
        return match
    }

    /// `source` verilmediyse tek bağlı kaynak.
    private func sourceOrOnly(_ args: [String: Any]) throws -> TasksStore.SourceState {
        if let raw = LumiToolSupport.string(args, "source") { return try source(raw) }
        guard tasks.sources.count == 1, let only = tasks.sources.first else {
            throw LumiToolFailure(tasks.hasSources ? "Several sources are connected; pass source." : "No task source is connected.")
        }
        return only
    }

    private func task(_ args: [String: Any]) throws -> TaskEntry {
        let id = try LumiToolSupport.requiredString(args, "task_id")
        let scope = try LumiToolSupport.string(args, "source").map(source)
        let matches = tasks.entries.filter { $0.item.id == id && (scope == nil || $0.source == scope?.id) }
        guard matches.count == 1, let match = matches.first else {
            throw LumiToolFailure(matches.isEmpty ? "No task \(id); use an id from list_tasks." : "Task id \(id) exists in several sources; pass source.")
        }
        return match
    }

    /// Kaynağın kataloğundaki durum (karar 156); legacy dört değer o türün ilk durumuna çözülür.
    private func status(_ args: [String: Any], in source: TaskSourceID) throws -> TaskStatus? {
        guard let raw = LumiToolSupport.string(args, "status") else { return nil }
        let catalog = tasks.catalog(of: source)
        guard let status = catalog.resolving(raw) else {
            let ids = catalog.statuses.map(\.id.rawValue).joined(separator: ", ")
            throw LumiToolFailure("Unknown status \(raw); this source has: \(ids).")
        }
        return status
    }

    /// `assignees` (bütün liste) / `add_assignees` / `remove_assignees` →
    /// yeni liste; hiçbiri yoksa nil.
    private func assigneeChange(_ args: [String: Any], current: [TaskUser], in source: TaskSourceID) throws -> [TaskUser]? {
        let replacing = try people(args, "assignees", in: source)
        let adding = try people(args, "add_assignees", in: source)
        let removing = try people(args, "remove_assignees", in: source)
        guard replacing != nil || adding != nil || removing != nil else { return nil }
        let dropped = Set((removing ?? []).map(\.id))
        return ((replacing ?? current) + (adding ?? [])).filter { !dropped.contains($0.id) }
    }

    private func people(_ args: [String: Any], _ key: String, in source: TaskSourceID) throws -> [TaskUser]? {
        guard let value = args[key] else { return nil }
        guard let list = value as? [Any] else { throw LumiToolFailure("\(key) must be an array of names or ids.") }
        return try list.map { element in
            guard let raw = element as? String else { throw LumiToolFailure("\(key) must be an array of names or ids.") }
            return try user(raw, in: source)
        }
    }

    /// `me`, kimlik ya da ad.
    private func user(_ raw: String, in source: TaskSourceID) throws -> TaskUser {
        let needle = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { throw LumiToolFailure("An empty name is not a user; pass assignees: [] to unassign.") }
        if needle.lowercased() == "me", let me = tasks.info(of: source)?.me { return me }
        let users = tasks.assignOptions(for: source).map(\.user)
        if let match = users.first(where: { $0.id == needle || $0.name.caseInsensitiveCompare(needle) == .orderedSame }) {
            return match
        }
        throw LumiToolFailure("No user \(needle) in this source. Known: \(users.map(\.name).joined(separator: ", ")).")
    }

    private func matchesAssignee(_ entry: TaskEntry, _ needle: String) -> Bool {
        let assignees = entry.item.assignees
        guard !assignees.isEmpty else { return needle == "unassigned" }
        if needle == "me" {
            guard let me = tasks.info(of: entry.source)?.me else { return false }
            return entry.item.isAssigned(to: me.id)
        }
        return assignees.contains { $0.id.lowercased() == needle || $0.name.lowercased().contains(needle) }
    }

    // MARK: - Biçim

    private func row(_ entry: TaskEntry) -> [String: Any] {
        let item = entry.item
        var row: [String: Any] = [
            "id": item.id,
            "title": item.title,
            "status": item.status.rawValue,
            "statusName": tasks.statusName(of: entry),
            "updatedAt": Self.date(item.updatedAt),
        ]
        if tasks.sources.count > 1, let name = tasks.state(of: entry.source)?.source.name { row["source"] = name }
        if let priority = item.priority, priority != .none { row["priority"] = priority.rawValue }
        if !item.assignees.isEmpty { row["assignees"] = item.assignees.map(\.name) }
        if let project = item.project { row["project"] = project.name ?? project.key }
        if !item.labels.isEmpty { row["labels"] = item.labels }
        if item.needsAttention { row["needsAttention"] = true }
        if let link = tasks.agentLink(for: entry.key) { row["agent"] = link.state.title }
        return row
    }

    private static func haystack(_ item: TaskItem) -> String {
        ([item.id, item.title, item.project?.name ?? "", item.project?.key ?? ""] + item.labels)
            .joined(separator: " ").lowercased()
    }

    private static func date(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static func describe(_ phase: TasksStore.Phase) -> String {
        switch phase {
        case .loading: "loading"
        case .ready: "ready"
        case .offline(let detail): "offline — \(detail)"
        case .failing(let detail): "server error — \(detail)"
        case .reconnect: "token rejected — the user reconnects it in Lumi ▸ Tasks"
        case .unsupported(let detail): "unsupported — \(detail)"
        }
    }
}
