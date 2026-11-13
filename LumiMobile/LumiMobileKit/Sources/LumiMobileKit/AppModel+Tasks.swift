import Foundation
import LumiWire

/// Start-from-phone progress (the Tasks start sheet observes it).
public enum TaskStartState: Sendable, Equatable {
    case idle
    case sending
    case succeeded
    /// `needsProject`: the Mac found no Lumi project for the task — pick one.
    case failed(String, needsProject: Bool = false)
}

/// An optimistic edit shown until the Mac's snapshot agrees or the command fails.
struct PendingTaskEdit: Sendable, Equatable {
    var status: RemoteTaskStatus?
    var assignees: [TaskUserRef]?
    var commandIds: Set<String>
}

enum TaskCommandKind: Sendable {
    case edit(TaskRef)
    case detail(TaskRef)
    case start
    case create
    case other
}

/// Tasks on the phone (Mac decision 137, mobile addendum).
///
/// The phone is a window onto the Mac's board: it never talks to the task
/// server. While the Tasks screen is visible it holds a viewer lease on the Mac
/// (`tasks_subscribe`, renewed every 30 s) so the Mac keeps the board fresh —
/// nobody looking means no server requests (Mac user decision 6).
extension AppModel {
    // MARK: - Derived

    /// The snapshot with optimistic edits applied.
    public var displayedTasks: [RemoteTask] {
        (tasksSnapshot?.tasks ?? []).map { task in
            guard let edit = pendingTaskEdits[task.key.identity] else { return task }
            var copy = task
            if let status = edit.status { copy.status = status }
            if let assignees = edit.assignees { copy.assignees = assignees }
            return copy
        }
    }

    public var taskSources: [TaskSourceSummary] { tasksSnapshot?.sources ?? [] }

    public func task(_ ref: TaskRef) -> RemoteTask? {
        displayedTasks.first { $0.key == ref }
    }

    public func taskSource(_ id: String) -> TaskSourceSummary? {
        tasksSnapshot?.source(id)
    }

    /// The source's catalog (the four defaults when the source is unknown).
    public func taskStatuses(of source: String) -> [RemoteTaskStatusDefinition] {
        taskSource(source)?.statuses ?? RemoteTaskStatusDefinition.legacy
    }

    /// Where the task sits in its source's catalog (default status when missing).
    public func statusDefinition(of task: RemoteTask) -> RemoteTaskStatusDefinition {
        (taskSource(task.source) ?? TaskSourceSummary(id: task.source, name: "")).placement(of: task.status)
    }

    /// The status name shown for a task — the raw value when it's not in the catalog.
    public func statusName(of task: RemoteTask) -> String {
        (taskSource(task.source) ?? TaskSourceSummary(id: task.source, name: "")).statusName(of: task.status)
    }

    // MARK: - Visibility lease

    /// The Tasks screen appeared/disappeared.
    public func setTasksVisible(_ visible: Bool) {
        guard visible != tasksVisible else { return }
        tasksVisible = visible
        tasksRenewTask?.cancel()
        tasksRenewTask = nil
        guard visible else {
            sendTaskCommand(.tasksUnsubscribe, kind: .other)
            return
        }
        sendTasksSubscribe()
        let interval = tasksRenewInterval
        tasksRenewTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                self?.sendTasksSubscribe()
            }
        }
    }

    func sendTasksSubscribe() {
        sendTaskCommand(.tasksSubscribe, kind: .other)
    }

    // MARK: - Commands

    public func moveTask(_ ref: TaskRef, to status: RemoteTaskStatus) {
        guard task(ref)?.status != status else { return }
        let id = sendTaskCommand(.taskMove(source: ref.source, taskId: ref.id, status: status), kind: .edit(ref))
        var edit = pendingTaskEdits[ref.identity] ?? PendingTaskEdit(commandIds: [])
        edit.status = status
        edit.commandIds.insert(id)
        pendingTaskEdits[ref.identity] = edit
    }

    /// Writes the whole list (`[]` unassigns); a single-assignee source keeps the first.
    public func setTaskAssignees(_ ref: TaskRef, to users: [TaskUserRef]) {
        var seen: Set<String> = []
        var list = users.filter { seen.insert($0.id).inserted }
        if taskSource(ref.source)?.allowsMultipleAssignees != true { list = Array(list.prefix(1)) }
        guard list.map(\.id) != task(ref)?.assignees.map(\.id) else { return }
        let id = sendTaskCommand(.taskAssign(source: ref.source, taskId: ref.id, userIds: list.map(\.id)), kind: .edit(ref))
        var edit = pendingTaskEdits[ref.identity] ?? PendingTaskEdit(commandIds: [])
        edit.assignees = list
        edit.commandIds.insert(id)
        pendingTaskEdits[ref.identity] = edit
    }

    /// One person, replacing the list (`nil` unassigns).
    public func assignTask(_ ref: TaskRef, to user: TaskUserRef?) {
        setTaskAssignees(ref, to: user.map { [$0] } ?? [])
    }

    /// Multi-assignee pickers: adds or removes the person.
    public func toggleTaskAssignee(_ ref: TaskRef, _ user: TaskUserRef) {
        guard let current = task(ref)?.assignees else { return }
        let isAssigned = current.contains { $0.id == user.id }
        setTaskAssignees(ref, to: isAssigned ? current.filter { $0.id != user.id } : current + [user])
    }

    /// "Assign to Me": joins the others on a multi-assignee source, replaces otherwise.
    public func addTaskAssignee(_ ref: TaskRef, _ user: TaskUserRef) {
        guard let current = task(ref)?.assignees, !current.contains(where: { $0.id == user.id }) else { return }
        setTaskAssignees(ref, to: current + [user])
    }

    public func loadTaskDetail(_ ref: TaskRef) {
        sendTaskCommand(.taskDetail(source: ref.source, taskId: ref.id), kind: .detail(ref))
    }

    public func detail(for ref: TaskRef) -> TaskDetail? {
        taskDetails[ref.identity]
    }

    public func startTask(_ ref: TaskRef, model: ClaudeModelAlias?, projectPath: String?, existingCheckout: Bool) {
        taskStartState = .sending
        sendTaskCommand(
            .taskStart(source: ref.source, taskId: ref.id, model: model, projectPath: projectPath, existingCheckout: existingCheckout),
            kind: .start
        )
    }

    public func resetTaskStart() {
        taskStartState = .idle
    }

    /// `status` nil → the source's default (first `todo`-kind status).
    public func createTask(source: String, title: String, status: RemoteTaskStatus? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let status = status ?? taskSource(source)?.defaultStatus.id ?? .todo
        sendTaskCommand(.taskCreate(source: source, title: trimmed, status: status), kind: .create)
    }

    public func clearTaskError() {
        taskError = nil
    }

    // MARK: - Inbound

    func applyTasks(_ snapshot: TasksSnapshot) {
        tasksSnapshot = snapshot
        // An optimistic edit ends once the Mac shows it (or the task is gone).
        for (identity, edit) in pendingTaskEdits {
            guard let task = snapshot.tasks.first(where: { $0.key.identity == identity }) else {
                pendingTaskEdits[identity] = nil
                continue
            }
            if edit.commandIds.isEmpty, Self.isReflected(edit, in: task) { pendingTaskEdits[identity] = nil }
        }
    }

    /// Returns true when the result belonged to a task command.
    func handleTaskResult(_ result: CommandResult) -> Bool {
        guard let kind = taskCommands.removeValue(forKey: result.commandId) else { return false }
        switch kind {
        case .edit(let ref):
            pendingTaskEdits[ref.identity]?.commandIds.remove(result.commandId)
            if !result.ok {
                pendingTaskEdits[ref.identity] = nil
                taskError = Self.describeTaskError(result.error)
            } else if let edit = pendingTaskEdits[ref.identity], edit.commandIds.isEmpty,
                      let task = tasksSnapshot?.tasks.first(where: { $0.key == ref }),
                      Self.isReflected(edit, in: task) {
                pendingTaskEdits[ref.identity] = nil
            }
        case .detail(let ref):
            if result.ok {
                taskDetails[ref.identity] = TaskDetail(body: result.data?["body"], prompt: result.data?["prompt"])
            }
        case .start:
            if result.ok {
                taskStartState = .succeeded
            } else if result.error == "no_project" {
                taskStartState = .failed("No Lumi project matches this task — pick one.", needsProject: true)
            } else {
                taskStartState = .failed(Self.describeTaskError(result.error))
            }
        case .create:
            if !result.ok { taskError = Self.describeTaskError(result.error) }
        case .other:
            break
        }
        return true
    }

    /// The Mac's task already shows every field of the optimistic edit.
    static func isReflected(_ edit: PendingTaskEdit, in task: RemoteTask) -> Bool {
        let statusDone = edit.status.map { $0 == task.status } ?? true
        let assigneeDone = edit.assignees.map { $0.map(\.id) == task.assignees.map(\.id) } ?? true
        return statusDone && assigneeDone
    }

    static func describeTaskError(_ raw: String?) -> String {
        switch raw {
        case nil: "The Mac couldn't do that."
        case "tasks_unavailable": "Tasks aren't available on this Mac — update Lumi on the Mac."
        case "task_not_found": "This task no longer exists."
        case "unknown_user": "That person isn't on this task source."
        case "invalid_status": "Unknown status."
        case "missing_title": "A task needs a title."
        case "no connection": "No connection to your Mac."
        case let message?: message
        }
    }

    @discardableResult
    func sendTaskCommand(_ action: CommandAction, kind: TaskCommandKind) -> String {
        commandCounter += 1
        let commandId = "ph-\(commandCounter)"
        taskCommands[commandId] = kind
        Task {
            let ok = await client.send(command: OutgoingCommand(commandId: commandId, action: action))
            if !ok {
                _ = handleTaskResult(CommandResult(commandId: commandId, ok: false, error: "no connection"))
            }
        }
        return commandId
    }
}
