import Foundation
import LumiKit

/// Bellek içi örnek kaynak (Tasks planı, Faz 1).
///
/// Board'u gerçek bir sunucu olmadan denemek içindir: tüm yetenekleri ve
/// alanları beyan eder, her çağrıda kısa bir ağ gecikmesi taklit eder. Veri
/// uygulama kapanınca gider.
public actor DemoTaskProvider: TaskProviding, TaskProviderSimulating {
    /// Ağ gecikmesi taklidi — iyimser güncellemenin ve yükleme durumlarının
    /// gözle görülebilmesi için.
    private let latency: Duration
    private let me: TaskUser
    private let users: [TaskUser]
    private let projects: [TaskProjectRef]
    private var tasks: [TaskItem]
    private var nextID: Int
    /// "Simulate" menüsünden açılan hata taklidi.
    private var simulatedFailure: TaskSimulatedFailure?

    public init(latency: Duration = .milliseconds(350), meName: String = NSFullUserName(), now: Date = Date()) {
        self.latency = latency
        let me = TaskUser(id: "u_me", name: meName.isEmpty ? "Me" : meName, email: nil)
        let users = [
            me,
            TaskUser(id: "u_ada", name: "Ada Lovelace", email: "ada@example.com"),
            TaskUser(id: "u_linus", name: "Linus Park", email: "linus@example.com"),
            TaskUser(id: "u_grace", name: "Grace Hopper", email: "grace@example.com"),
        ]
        let projects = [
            TaskProjectRef(key: "lumi", name: "Lumi"),
            TaskProjectRef(key: "api", name: "Backend API"),
            TaskProjectRef(key: "web", name: "Marketing site"),
        ]
        self.me = me
        self.users = users
        self.projects = projects
        tasks = Self.sampleTasks(users: users, projects: projects, images: DemoTaskImages.make(), now: now)
        nextID = tasks.count + 1
    }

    public func setSimulatedFailure(_ failure: TaskSimulatedFailure?) {
        simulatedFailure = failure
    }

    public func discover() async throws -> TaskSourceInfo {
        try await simulateLatency()
        try failIfSimulated(.discover, request: "GET /lumi/v1")
        return TaskSourceInfo(
            name: "Demo board",
            capabilities: Set(TaskCapability.allCases),
            fields: [
                .body: .readWrite, .project: .readWrite, .priority: .readWrite, .labels: .read,
                .assignee: .readWrite, .dueDate: .read, .url: .read, .images: .read,
            ],
            me: me,
            statuses: Self.catalog
        )
    }

    /// Sekiz türün hepsini kullanan katalog; iki durum aynı türü paylaşır
    /// (Start/teslim türün ilkini seçer).
    static let catalog = TaskStatusCatalog(statuses: [
        TaskStatusDefinition(id: Status.backlog, name: "Backlog", kind: .backlog),
        TaskStatusDefinition(id: .todo, name: "Todo", kind: .todo),
        TaskStatusDefinition(id: .inProgress, name: "In Progress", kind: .inProgress),
        TaskStatusDefinition(id: Status.codeReview, name: "Code Review", kind: .inReview),
        TaskStatusDefinition(id: Status.designReview, name: "Design Review", kind: .inReview, color: .pink),
        TaskStatusDefinition(id: Status.qa, name: "QA", kind: .qa),
        TaskStatusDefinition(id: .done, name: "Done", kind: .done),
        TaskStatusDefinition(id: Status.wontDo, name: "Won't Do", kind: .canceled),
        TaskStatusDefinition(id: Status.archived, name: "Archived", kind: .archived),
    ]) ?? .legacy

    private enum Status {
        static let backlog = TaskStatus("backlog")
        static let codeReview = TaskStatus("code_review")
        static let designReview = TaskStatus("design_review")
        static let qa = TaskStatus("qa")
        static let wontDo = TaskStatus("wont_do")
        static let archived = TaskStatus("archived")
    }

    public func listTasks(since syncToken: String?) async throws -> TaskListing {
        try await simulateLatency()
        try failIfSimulated(.listTasks, request: "GET /lumi/v1/tasks")
        return TaskListing(tasks: tasks)
    }

    public func update(taskID: String, patch: TaskPatch) async throws -> TaskItem {
        try await simulateLatency()
        try failIfSimulated(.update, request: "PATCH /lumi/v1/tasks/\(taskID)", taskID: taskID)
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { throw TaskProviderError.notFound }
        tasks[index] = patch.applied(to: tasks[index], now: Date())
        return tasks[index]
    }

    public func create(_ draft: TaskDraft) async throws -> TaskItem {
        try await simulateLatency()
        try failIfSimulated(.create, request: "POST /lumi/v1/tasks")
        let now = Date()
        let item = TaskItem(
            id: "DEMO-\(nextID)",
            title: draft.title,
            status: draft.status,
            updatedAt: now,
            createdAt: now,
            body: draft.body,
            project: draft.projectKey.flatMap { key in projects.first { $0.key == key } ?? TaskProjectRef(key: key) },
            priority: draft.priority,
            assignees: draft.assignees
        )
        nextID += 1
        tasks.append(item)
        return item
    }

    public func delete(taskID: String) async throws {
        try await simulateLatency()
        try failIfSimulated(.delete, request: "DELETE /lumi/v1/tasks/\(taskID)", taskID: taskID)
        guard tasks.contains(where: { $0.id == taskID }) else { throw TaskProviderError.notFound }
        tasks.removeAll { $0.id == taskID }
    }

    public func listUsers() async throws -> [TaskUser] {
        try await simulateLatency()
        return users
    }

    public func listProjects() async throws -> [TaskProjectRef] {
        try await simulateLatency()
        return projects
    }

    /// Gerçek HTTP adapter'ının fırlatacağı ayrıntı düzeyinde sahte hata —
    /// hata görünümleri demo'da gerçeğiyle aynı görünsün.
    private func failIfSimulated(_ operation: TaskOperation, request: String, taskID: String? = nil) throws {
        switch simulatedFailure {
        case nil:
            return
        case .rejectWrites:
            guard [.update, .create, .delete].contains(operation) else { return }
            throw TaskRequestFailure(
                kind: .invalidResponse("validation failed"), operation: operation, request: request,
                httpStatus: 422, serverCode: "validation_failed",
                serverMessage: "status must be one of the published statuses",
                responseExcerpt: #"{"error":{"code":"validation_failed","message":"status must be one of the published statuses"}}"#,
                taskID: taskID
            )
        case .serverErrorOnList:
            guard operation == .listTasks else { return }
            throw TaskRequestFailure(
                kind: .invalidResponse("server error"), operation: operation, request: request,
                httpStatus: 500, serverMessage: "Internal Server Error",
                responseExcerpt: "<html><body><h1>Application Error</h1><p>TypeError: Cannot read properties of undefined (reading 'map') at routes/tasks.js:42</p></body></html>"
            )
        case .unauthorized:
            throw TaskRequestFailure(
                kind: .unauthorized, operation: operation, request: request, httpStatus: 401,
                serverCode: "unauthorized", serverMessage: "invalid token", taskID: taskID
            )
        case .offline:
            throw TaskRequestFailure(
                kind: .unreachable("The request timed out."), operation: operation, request: request, taskID: taskID
            )
        }
    }

    private func simulateLatency() async throws {
        guard latency > .zero else { return }
        try await Task.sleep(for: latency)
    }

    // MARK: - Örnek veri

    private static func sampleTasks(users: [TaskUser], projects: [TaskProjectRef], images: [TaskImage], now: Date) -> [TaskItem] {
        let me = users[0], ada = users[1], linus = users[2], grace = users[3]
        let lumi = projects[0], api = projects[1], web = projects[2]
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        func ahead(_ days: Double) -> Date { now.addingTimeInterval(days * 86400) }
        var items: [TaskItem] = [
            TaskItem(
                id: "DEMO-1", title: "Board drag & drop between columns", status: .inProgress,
                updatedAt: ago(1), body: """
                Cards move between the source's columns by dragging.

                - Optimistic update, reverted on failure
                - Keep the card's position stable while the request is in flight
                """,
                project: lumi, priority: .high, labels: ["ui", "tasks"], assignees: [me, ada], dueDate: ahead(2),
                url: URL(string: "https://example.com/tasks/DEMO-1"), images: images
            ),
            TaskItem(
                id: "DEMO-2", title: "Rate limit the public tasks endpoint", status: .todo, updatedAt: ago(5),
                body: "Return `429` with `Retry-After` when a token exceeds 60 requests/minute.",
                project: api, priority: .urgent, labels: ["security"], assignees: [linus, grace, me]
            ),
            TaskItem(
                id: "DEMO-3", title: "Token rotation endpoint", status: .todo, updatedAt: ago(20),
                body: "Let users rotate their Lumi token without redeploying.",
                project: api, priority: .medium, labels: ["auth"]
            ),
            TaskItem(
                id: "DEMO-4", title: "Pricing page copy review", status: Status.designReview, updatedAt: ago(3),
                project: web, priority: .low, labels: ["copy"], assignees: [grace],
                url: URL(string: "https://example.com/tasks/DEMO-4"), images: Array(images.prefix(1))
            ),
            TaskItem(
                id: "DEMO-5", title: "Paginate GET /tasks", status: Status.codeReview, updatedAt: ago(7),
                body: "Cursor based: `?cursor=&limit=` → `{ tasks, nextCursor }`.",
                project: api, priority: .high, labels: ["protocol"], assignees: [me]
            ),
            TaskItem(
                id: "DEMO-6", title: "Empty state illustration", status: .todo, updatedAt: ago(30),
                project: web, priority: TaskPriority.none, assignees: [ada]
            ),
            TaskItem(
                id: "DEMO-7", title: "Investigate flaky orchestrator test", status: .inProgress, updatedAt: ago(2),
                body: "Fails roughly 1 in 20 runs on CI. Probably a fixed sleep somewhere.",
                project: lumi, priority: .medium, labels: ["ci"], assignees: [ada]
            ),
            TaskItem(
                id: "DEMO-8", title: "Status came back as \"blocked\"", status: TaskStatus("blocked"), updatedAt: ago(9),
                body: "The server sent a status that isn't in its own catalog, so this task is flagged.",
                project: lumi
            ),
            TaskItem(
                id: "DEMO-9", title: "Dark mode for the docs site", status: Status.backlog, updatedAt: ago(70),
                project: web, priority: .low, labels: ["ui"]
            ),
            TaskItem(
                id: "DEMO-10", title: "Retry failed webhook deliveries", status: Status.qa, updatedAt: ago(4),
                body: "Exponential backoff, five attempts. Needs a run against the staging queue.",
                project: api, priority: .medium, labels: ["reliability"], assignees: [grace]
            ),
            TaskItem(
                id: "DEMO-11", title: "SOAP export", status: Status.wontDo, updatedAt: ago(50),
                project: api, priority: TaskPriority.none
            ),
            TaskItem(
                id: "DEMO-12", title: "Old landing page experiment", status: Status.archived, updatedAt: ago(400),
                project: web
            ),
        ]
        let doneTitles = [
            "Discovery endpoint", "Bearer token middleware", "Task model migration", "Seed demo data",
            "Health check route", "CORS for localhost", "Deploy to staging", "Error envelope",
        ]
        for (offset, title) in doneTitles.enumerated() {
            items.append(TaskItem(
                id: "DEMO-\(items.count + 1)", title: title, status: .done,
                updatedAt: ago(Double(24 + offset * 11)),
                project: offset.isMultiple(of: 2) ? api : lumi,
                assignees: [[me, ada, linus, grace][offset % 4]]
            ))
        }
        return items
    }
}
