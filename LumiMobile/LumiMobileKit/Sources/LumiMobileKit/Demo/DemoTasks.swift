import Foundation

/// Demo mode's Tasks board (Mac decision 137, mobile addendum): a small board
/// the fake Mac answers `task_*` commands against, so the phone UI can be
/// tried without a Mac. Agent links point at existing demo sessions, so
/// `Open Chat` lands in a real-looking conversation.
struct DemoTaskBoard: Sendable {
    static let sourceID = "demo-source"
    private static let me = TaskUserRef(id: "u_me", name: "Demo User")
    private static let ada = TaskUserRef(id: "u_ada", name: "Ada Lovelace")
    private static let linus = TaskUserRef(id: "u_linus", name: "Linus Park")

    /// The Mac demo source's catalog: all eight kinds, two review statuses.
    static let statuses: [RemoteTaskStatusDefinition] = [
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("backlog"), name: "Backlog", kind: .backlog),
        RemoteTaskStatusDefinition(id: .todo, name: "Todo", kind: .todo),
        RemoteTaskStatusDefinition(id: .inProgress, name: "In Progress", kind: .inProgress),
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("code_review"), name: "Code Review", kind: .inReview),
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("design_review"), name: "Design Review", kind: .inReview, color: "pink"),
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("qa"), name: "QA", kind: .qa),
        RemoteTaskStatusDefinition(id: .done, name: "Done", kind: .done),
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("wont_do"), name: "Won't Do", kind: .canceled),
        RemoteTaskStatusDefinition(id: RemoteTaskStatus("archived"), name: "Archived", kind: .archived),
    ]

    private(set) var tasks: [RemoteTask]
    private var bodies: [String: String]
    private var nextID = 20

    init(nowMs: Double) {
        func ago(_ hours: Double) -> Double { nowMs - hours * 3_600_000 }
        let game = RemoteTask.ProjectRef(key: "word-puzzle", name: "Word Puzzle")
        let lumi = RemoteTask.ProjectRef(key: "lumi", name: "Lumi")
        tasks = [
            RemoteTask(source: Self.sourceID, id: "WP-12", title: "Daily rewards calendar screen", status: .inProgress,
                       priority: "high", labels: ["ui"], assignees: [Self.me], project: game, updatedAt: ago(1),
                       imageCount: 2, hasBody: true,
                       agent: RemoteTaskAgent(state: .needsInput, title: "Claude Opus", checkout: "daily-rewards",
                                              terminalId: DemoIDs.rewards)),
            RemoteTask(source: Self.sourceID, id: "WP-14", title: "Tile drop animation stutters on iPhone SE", status: .todo,
                       priority: "urgent", labels: ["bug", "perf"], assignees: [Self.ada, Self.linus], project: game, updatedAt: ago(3),
                       hasBody: true),
            RemoteTask(source: Self.sourceID, id: "LM-7", title: "Relay reconnect backoff", status: RemoteTaskStatus("code_review"),
                       priority: "medium", labels: ["relay"], assignees: [Self.me], project: lumi, updatedAt: ago(5),
                       hasBody: true,
                       agent: RemoteTaskAgent(state: .submitted, title: "Claude Sonnet", checkout: "Lumi",
                                              terminalId: DemoIDs.relay,
                                              summary: "Added exponential backoff with jitter (max 30 s) and a test for the reconnect loop.")),
            RemoteTask(source: Self.sourceID, id: "WP-15", title: "Localize the shop", status: .todo,
                       priority: "low", project: game, updatedAt: ago(20)),
            RemoteTask(source: Self.sourceID, id: "LM-5", title: "Fix flaky orchestrator test", status: .todo,
                       priority: "medium", labels: ["ci"], assignees: [Self.linus], project: lumi, updatedAt: ago(26),
                       needsAttention: true),
            RemoteTask(source: Self.sourceID, id: "WP-16", title: "Shop icons retina pass", status: RemoteTaskStatus("design_review"),
                       priority: "low", labels: ["art"], assignees: [Self.ada], project: game, updatedAt: ago(8)),
            RemoteTask(source: Self.sourceID, id: "WP-11", title: "Undo after level complete", status: RemoteTaskStatus("qa"),
                       priority: "medium", assignees: [Self.linus], project: game, updatedAt: ago(12)),
            RemoteTask(source: Self.sourceID, id: "WP-18", title: "Seasonal themes", status: RemoteTaskStatus("backlog"),
                       project: game, updatedAt: ago(90)),
            RemoteTask(source: Self.sourceID, id: "WP-9", title: "Hint button cooldown", status: .done,
                       assignees: [Self.me], project: game, updatedAt: ago(48)),
            RemoteTask(source: Self.sourceID, id: "LM-3", title: "Windows build", status: RemoteTaskStatus("wont_do"),
                       project: lumi, updatedAt: ago(70)),
        ]
        bodies = [
            "WP-12": "Show a 7-day calendar with the current streak.\n\n- Claim button glows on the current day\n- Missed days are greyed out",
            "WP-14": "Profiling shows a spike in `TileDropAnimator.update`. Repro: level 12 on iPhone SE (3rd gen).",
            "LM-7": "The relay client retries immediately after a drop. Add exponential backoff with jitter.",
        ]
    }

    var snapshot: TasksSnapshot {
        TasksSnapshot(
            sources: [TaskSourceSummary(
                id: Self.sourceID, name: "Team Board", kind: "custom", phase: .ready,
                capabilities: ["create", "delete", "users", "multipleAssignees"],
                fields: ["body": "rw", "priority": "rw", "labels": "r", "assignee": "rw", "project": "r", "images": "r"],
                canAssign: true, me: Self.me, users: [Self.me, Self.ada, Self.linus], statuses: Self.statuses
            )],
            tasks: tasks
        )
    }

    func detail(_ id: String) -> [String: String]? {
        guard let task = tasks.first(where: { $0.id == id }) else { return nil }
        var data = ["prompt": "Work on task \(task.id): \(task.title)\n\nWhen the work is complete and verified (builds, tests), call the `submit_for_review` tool from the lumi MCP server with a short summary of what you changed."]
        if let body = bodies[id] { data["body"] = body }
        return data
    }

    mutating func move(_ id: String, to status: RemoteTaskStatus) -> Bool {
        guard Self.statuses.contains(where: { $0.id == status }) else { return false }
        return update(id) { $0.status = status }
    }

    mutating func assign(_ id: String, to userIDs: [String]) -> Bool {
        let people = [Self.me, Self.ada, Self.linus]
        let users = userIDs.compactMap { userID in people.first { $0.id == userID } }
        guard users.count == userIDs.count else { return false }
        return update(id) { $0.assignees = users }
    }

    mutating func create(title: String, status: RemoteTaskStatus, nowMs: Double) -> String {
        nextID += 1
        let id = "WP-\(nextID)"
        tasks.insert(RemoteTask(source: Self.sourceID, id: id, title: title, status: status, updatedAt: nowMs), at: 0)
        return id
    }

    /// Starting links the task to the live demo session (`tiles`).
    mutating func start(_ id: String, model: String?) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }), tasks[index].agent?.state.isActive != true else { return false }
        let old = tasks[index]
        tasks[index] = RemoteTask(
            source: old.source, id: old.id, title: old.title, status: .inProgress, priority: old.priority,
            labels: old.labels, assignees: old.isAssigned(to: Self.me.id) ? old.assignees : old.assignees + [Self.me], project: old.project, updatedAt: old.updatedAt,
            imageCount: old.imageCount, hasBody: old.hasBody, url: old.url,
            agent: RemoteTaskAgent(state: .working, title: model.map { "Claude \($0.capitalized)" } ?? "Claude",
                                   checkout: "task/\(old.id.lowercased())", terminalId: DemoIDs.tiles)
        )
        return true
    }

    private mutating func update(_ id: String, _ change: (inout RemoteTask) -> Void) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        change(&tasks[index])
        return true
    }
}
