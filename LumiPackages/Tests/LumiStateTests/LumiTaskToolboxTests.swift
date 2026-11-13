import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 155: Tasks araçları Tasks ekranının store'unu sürer — kaynak beyanının
/// izin verdiği kadar, doğrulanmamış kaynağı kaydetmeden.
@MainActor
final class LumiTaskToolboxTests: XCTestCase {
    private let me = TaskUser(id: "me", name: "Me")
    private let ada = TaskUser(id: "ada", name: "Ada")
    private var provider: FakeTaskProvider!
    private var credentials: FakeTaskCredentialStore!
    private var store: TasksStore!
    private var started: [(key: TaskKey, payload: [String: Any])] = []
    private var startOutcome = RemoteTaskCommandOutcome(ok: true, data: ["projectPath": "/p/api"])
    private var toolbox: LumiTaskToolbox!

    override func setUp() async throws {
        provider = FakeTaskProvider(info: .fakeFull(me: me), tasks: [
            .fake(id: "1", title: "Fix login", status: .todo, priority: .high, assignee: ada),
            .fake(id: "2", title: "Write docs", status: .done, assignee: me),
            .fake(id: "3", title: "Ship build", status: .todo),
        ], users: [me, ada])
        credentials = FakeTaskCredentialStore()
        store = TasksStore(
            factory: FakeTaskProviderFactory(providers: [.custom: provider]),
            config: FakeConfigService(), credentials: credentials,
            images: FakeTaskImageLoader(), agents: FakeTaskAgentRunner(), toasts: ToastStore(autoDismissAfter: 60),
            now: { Date(timeIntervalSince1970: 500) },
            sleep: { _ in throw CancellationError() },
            debounce: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        started = []
        toolbox = LumiTaskToolbox(tasks: store, startAgent: { [unowned self] key, payload in
            self.started.append((key, payload))
            return self.startOutcome
        })
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> OrchestratorToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func object(_ result: OrchestratorToolResult) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
    }

    private func connect() async {
        let result = await run(LumiTaskTools.addTaskSource, ["url": "tasks.example.com", "token": " secret "])
        XCTAssertFalse(result.isError, result.text)
    }

    private func titles(_ args: [String: Any]) async throws -> [String] {
        let payload = try object(await run(LumiTaskTools.listTasks, args))
        return (payload["tasks"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
    }

    // MARK: - Kaynaklar

    func testAddVerifiesSavesTheTokenAndLoadsTasks() async throws {
        let empty = await run(LumiTaskTools.listTaskSources)
        XCTAssertTrue(empty.text.contains("No task source"))

        await connect()

        XCTAssertEqual(store.sources.map(\.source.name), ["Fake"])
        XCTAssertEqual(store.sources.first?.source.baseURL, "https://tasks.example.com")
        let saved = await credentials.token(for: store.sources[0].id)
        XCTAssertEqual(saved, .found("secret"))
        let listed = try object(await run(LumiTaskTools.listTaskSources))
        let row = try XCTUnwrap((listed["sources"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["state"] as? String, "ready")
        XCTAssertEqual(row["tasks"] as? Int, 3)
        XCTAssertNil(row["token"], "token hiçbir araçtan okunmaz")
        XCTAssertFalse(OrchestratorToolFormat.json(listed).contains("secret"))
    }

    func testAddRefusesBadAddressFailedVerificationAndDuplicates() async {
        let insecure = await run(LumiTaskTools.addTaskSource, ["url": "http://example.com", "token": "t"])
        XCTAssertTrue(insecure.text.contains("https"), insecure.text)
        let missing = await run(LumiTaskTools.addTaskSource, ["url": "x.dev"])
        XCTAssertTrue(missing.isError)

        await provider.setDiscoverError(.unauthorized)
        let rejected = await run(LumiTaskTools.addTaskSource, ["url": "x.dev", "token": "t"])
        XCTAssertTrue(rejected.isError)
        XCTAssertTrue(rejected.text.contains("verification failed"), rejected.text)
        XCTAssertTrue(store.sources.isEmpty, "doğrulanmayan kaynak kaydedilmez")

        await provider.setDiscoverError(nil)
        await connect()
        let twice = await run(LumiTaskTools.addTaskSource, ["url": "https://tasks.example.com/", "token": "t"])
        XCTAssertTrue(twice.text.contains("already connected"), twice.text)
        XCTAssertEqual(store.sources.count, 1)
    }

    func testRemoveResolvesByNameAndDisconnects() async {
        await connect()
        let unknown = await run(LumiTaskTools.removeTaskSource, ["source": "nope"])
        XCTAssertTrue(unknown.isError)
        let removed = await run(LumiTaskTools.removeTaskSource, ["source": "fake"])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertTrue(store.sources.isEmpty)
        XCTAssertTrue(store.entries.isEmpty)
    }

    // MARK: - Okuma

    func testListRefreshesAndFilters() async throws {
        await connect()
        await provider.setTasks([
            .fake(id: "1", title: "Fix login", status: .todo, priority: .high, assignee: ada),
            .fake(id: "2", title: "Write docs", status: .done, assignee: me),
            .fake(id: "3", title: "Ship build", status: .todo),
            .fake(id: "4", title: "New one", status: .inProgress),
        ])

        let all = try await titles([:])
        XCTAssertEqual(Set(all), ["Fix login", "Write docs", "Ship build", "New one"], "her çağrı tazeler")
        let todo = try await titles(["status": "todo"])
        XCTAssertEqual(Set(todo), ["Fix login", "Ship build"])
        let mine = try await titles(["assignee": "me"])
        XCTAssertEqual(mine, ["Write docs"])
        let unassigned = try await titles(["assignee": "unassigned", "status": "todo"])
        XCTAssertEqual(unassigned, ["Ship build"])
        let queried = try await titles(["query": "LOGIN"])
        XCTAssertEqual(queried, ["Fix login"])
        let limited = try object(await run(LumiTaskTools.listTasks, ["limit": 1]))
        XCTAssertNotNil(limited["more"])
        let badStatus = await run(LumiTaskTools.listTasks, ["status": "blocked"])
        XCTAssertTrue(badStatus.isError)
    }

    func testGetReturnsOneTaskAndUnknownIdFails() async throws {
        await connect()
        let task = try object(await run(LumiTaskTools.getTask, ["task_id": "1"]))
        XCTAssertEqual(task["title"] as? String, "Fix login")
        XCTAssertEqual(task["priority"] as? String, "high")
        XCTAssertEqual(task["assignees"] as? [String], ["Ada"])
        let unknown = await run(LumiTaskTools.getTask, ["task_id": "99"])
        XCTAssertTrue(unknown.isError)
    }

    // MARK: - Yazma

    func testUpdateSendsOnePatchImmediately() async throws {
        await connect()
        // Verify adımı kendi geçici task'ini yazar; yalnız sonrası sayılır.
        let before = await provider.updates.count

        let result = await run(LumiTaskTools.updateTask, [
            "task_id": "1", "status": "in_progress", "priority": "urgent", "assignees": ["me"], "title": "Fix the login",
        ])

        XCTAssertFalse(result.isError, result.text)
        let updates = await provider.updates
        XCTAssertEqual(updates.count, before + 1, "birleşik tek PATCH, gecikme beklenmeden")
        XCTAssertEqual(updates.last?.patch.status, .inProgress)
        XCTAssertEqual(updates.last?.patch.priority, .urgent)
        XCTAssertEqual(updates.last?.patch.title, "Fix the login")
        XCTAssertEqual(store.entry(TaskKey(source: store.sources[0].id, id: "1"))?.item.assignees, [me])

        let unassign = await run(LumiTaskTools.updateTask, ["task_id": "1", "assignees": [String]()])
        XCTAssertFalse(unassign.isError, unassign.text)
        XCTAssertEqual(store.entry(TaskKey(source: store.sources[0].id, id: "1"))?.item.assignees, [])
    }

    func testUpdateAddsAndRemovesAssignees() async throws {
        await connect()
        let key = TaskKey(source: store.sources[0].id, id: "1")

        let added = await run(LumiTaskTools.updateTask, ["task_id": "1", "add_assignees": ["me"]])
        XCTAssertFalse(added.isError, added.text)
        XCTAssertEqual(store.entry(key)?.item.assignees, [ada, me])
        let listed = try object(await run(LumiTaskTools.getTask, ["task_id": "1"]))
        XCTAssertEqual(listed["assignees"] as? [String], ["Ada", "Me"])
        let mine = try await titles(["assignee": "me", "status": "todo"])
        XCTAssertEqual(mine, ["Fix login"], "atananlardan biri yeter")

        let removed = await run(LumiTaskTools.updateTask, ["task_id": "1", "remove_assignees": ["Ada"]])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertEqual(store.entry(key)?.item.assignees, [me])
        let notList = await run(LumiTaskTools.updateTask, ["task_id": "1", "assignees": "me"])
        XCTAssertTrue(notList.isError)
    }

    func testUpdateReportsServerRejectionAndBadArguments() async {
        await connect()
        let nothing = await run(LumiTaskTools.updateTask, ["task_id": "1"])
        XCTAssertTrue(nothing.isError)
        let stranger = await run(LumiTaskTools.updateTask, ["task_id": "1", "add_assignees": ["Zed"]])
        XCTAssertTrue(stranger.text.contains("No user Zed"), stranger.text)

        await provider.setUpdateError(.unreachable("boom"))
        let rejected = await run(LumiTaskTools.updateTask, ["task_id": "3", "status": "done"])
        XCTAssertTrue(rejected.isError)
        XCTAssertTrue(rejected.text.contains("rejected"), rejected.text)
        XCTAssertEqual(store.entry(TaskKey(source: store.sources[0].id, id: "3"))?.item.status, .todo, "geri alındı")
    }

    func testCreateUsesTheOnlySourceAndRespectsItsDeclaration() async {
        await connect()
        let created = await run(LumiTaskTools.createTask, ["title": "Add tests", "body": "all of them", "priority": "low"])
        XCTAssertFalse(created.isError, created.text)
        let drafts = await provider.created
        XCTAssertEqual(drafts.last?.title, "Add tests")
        XCTAssertEqual(drafts.last?.body, "all of them")
        XCTAssertEqual(drafts.last?.priority, .low)
        let untitled = await run(LumiTaskTools.createTask, ["title": " "])
        XCTAssertTrue(untitled.isError)
    }

    // MARK: - Ajan

    func testStartHandsTheTaskToTheStartFlow() async {
        await connect()

        let result = await run(LumiTaskTools.startTaskAgent, ["task_id": "1", "project_path": "/p/api/", "model": "opus"])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertEqual(started.first?.key.id, "1")
        XCTAssertEqual(started.first?.payload["projectPath"] as? String, "/p/api")
        XCTAssertEqual(started.first?.payload["model"] as? String, "opus")

        startOutcome = .failure("no_project")
        let unmatched = await run(LumiTaskTools.startTaskAgent, ["task_id": "1"])
        XCTAssertTrue(unmatched.text.contains("project_path"), unmatched.text)
        let badModel = await run(LumiTaskTools.startTaskAgent, ["task_id": "1", "model": "gpt"])
        XCTAssertTrue(badModel.isError)
        XCTAssertEqual(started.count, 2, "geçersiz model akışa ulaşmaz")
    }
}
