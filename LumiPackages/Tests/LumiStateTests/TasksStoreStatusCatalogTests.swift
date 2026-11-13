import Foundation
import LumiKit
import LumiTestSupport
import XCTest

@testable import LumiState

/// Durum kataloğu (karar 137 eki): store'un davranışı durum kimliğine değil
/// türe bakar — Start, teslim, yeni task, kolona bırakma, kolon daraltma.
@MainActor
final class TasksStoreStatusCatalogTests: XCTestCase {
    private let me = TaskUser(id: "me", name: "Me")

    /// Genel isimli, sekiz türün yedisini kullanan katalog.
    private let catalog = TaskStatusCatalog(statuses: [
        TaskStatusDefinition(id: TaskStatus("new"), name: "New", kind: .todo),
        TaskStatusDefinition(id: TaskStatus("doing"), name: "Doing", kind: .inProgress),
        TaskStatusDefinition(id: TaskStatus("built"), name: "Built", kind: .inReview),
        TaskStatusDefinition(id: TaskStatus("tested"), name: "Tested", kind: .qa),
        TaskStatusDefinition(id: TaskStatus("shipped"), name: "Shipped", kind: .done),
        TaskStatusDefinition(id: TaskStatus("dropped"), name: "Dropped", kind: .canceled),
        TaskStatusDefinition(id: TaskStatus("shelved"), name: "Shelved", kind: .archived),
    ])!

    /// İnceleme türü olmayan katalog.
    private let noReview = TaskStatusCatalog(statuses: [
        TaskStatusDefinition(id: TaskStatus("open"), name: "Open", kind: .todo),
        TaskStatusDefinition(id: TaskStatus("closed"), name: "Closed", kind: .done),
    ])!

    private func store(
        _ tasks: [TaskItem],
        catalog: TaskStatusCatalog,
        runner: FakeTaskAgentRunner = FakeTaskAgentRunner(),
        config: FakeConfigService = FakeConfigService()
    ) async -> (TasksStore, FakeTaskProvider) {
        let provider = FakeTaskProvider(info: .fakeFull(me: me, statuses: catalog), tasks: tasks, users: [me])
        let store = TasksStore(
            factory: FakeTaskProviderFactory(providers: [.demo: provider]), config: config,
            credentials: FakeTaskCredentialStore(), images: FakeTaskImageLoader(), agents: runner,
            toasts: ToastStore(autoDismissAfter: 60), now: { Date(timeIntervalSince1970: 500) },
            sleep: { _ in throw CancellationError() }, debounce: TasksStoreTests.neverFires
        )
        store.beginConnect()
        store.selectConnectKind(.demo)
        await store.verifyConnect()
        await store.finishConnect()
        return (store, provider)
    }

    private func request(_ key: TaskKey) -> TaskAgentRequest {
        TaskAgentRequest(task: key, taskTitle: "t", checkout: .existing(path: "/p"), agent: TaskAgentChoice(), prompt: "go")
    }

    func testColumnsAreTheSourcesCatalogAndUnknownStatusIsFlagged() async {
        let (store, _) = await store([.fake(id: "1", status: TaskStatus("tested")), .fake(id: "2", status: TaskStatus("blocked"))], catalog: catalog)

        XCTAssertEqual(store.columns.map(\.title), ["New", "Doing", "Built", "Tested", "Shipped", "Dropped", "Shelved"])
        XCTAssertEqual(store.columns.first { $0.title == "Tested" }?.entries.map(\.item.id), ["1"])
        let blocked = store.entry(TaskKey(source: store.sources[0].id, id: "2"))
        XCTAssertEqual(blocked?.item.needsAttention, true)
        XCTAssertEqual(blocked.map(store.statusName), "blocked", "ham değer gösterilir")
        XCTAssertEqual(store.columns[0].entries.map(\.item.id), ["2"], "kataloğun varsayılan kolonu")
    }

    func testStartAndSubmitUseTheFirstStatusOfTheirKind() async {
        let runner = FakeTaskAgentRunner(script: [.started(nil), .state(.submitted(summary: "ok"))])
        let (store, provider) = await store([.fake(id: "1", status: TaskStatus("new"))], catalog: catalog, runner: runner)
        let key = store.entries[0].key

        store.start(request(key), moveToInProgress: true, assignToMe: false)
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("doing"))
        XCTAssertEqual(runner.requests.first?.reviewStatus, "Built")
        XCTAssertTrue(runner.requests.first?.submitReply.contains("now Built") == true)

        while store.agentLink(for: key)?.state != .submitted(summary: "ok") { await Task.yield() }
        while store.hasPendingWrites { await Task.yield() }
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("built"))
        let last = await provider.updates.last
        XCTAssertEqual(last?.patch.status, TaskStatus("built"))
        XCTAssertTrue(store.agentPrompt(for: key).contains("moves the task to Built"))
    }

    func testSourceWithoutReviewKeepsTheStatusOnSubmit() async {
        let runner = FakeTaskAgentRunner(script: [.started(nil), .state(.submitted(summary: "ok"))])
        let (store, _) = await store([.fake(id: "1", status: TaskStatus("open"))], catalog: noReview, runner: runner)
        let key = store.entries[0].key

        store.start(request(key), moveToInProgress: true, assignToMe: false)
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("open"), "in_progress türü yok")
        XCTAssertNil(runner.requests.first?.reviewStatus)
        XCTAssertTrue(runner.requests.first?.submitReply.contains("no review status") == true)
        while store.agentLink(for: key)?.state != .submitted(summary: "ok") { await Task.yield() }
        await store.flushAll()
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("open"))
        XCTAssertNil(store.reviewStatus(for: key.source))
    }

    func testStartIsOfferedOnlyOnOpenNotYetSubmittedKinds() async {
        let (store, _) = await store(
            [.fake(id: "a", status: TaskStatus("new")), .fake(id: "b", status: TaskStatus("tested")), .fake(id: "c", status: TaskStatus("dropped"))],
            catalog: catalog
        )
        let source = store.sources[0].id
        XCTAssertTrue(store.canStartAgent(on: TaskKey(source: source, id: "a")))
        XCTAssertFalse(store.canStartAgent(on: TaskKey(source: source, id: "b")))
        XCTAssertFalse(store.canStartAgent(on: TaskKey(source: source, id: "c")))
        XCTAssertTrue(store.isClosed(TaskKey(source: source, id: "c")))
    }

    func testDropOnColumnAndNewTaskInColumn() async {
        let (store, _) = await store([.fake(id: "1", status: TaskStatus("new"))], catalog: catalog)
        let key = store.entries[0].key

        XCTAssertTrue(store.move(key, toColumn: .status(TaskStatus("tested"))))
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("tested"))
        XCTAssertTrue(store.move(key, toColumn: .kind(.canceled)))
        XCTAssertEqual(store.entry(key)?.item.status, TaskStatus("dropped"))
        XCTAssertFalse(store.move(key, toColumn: .kind(.backlog)), "kaynakta o tür yok")

        store.beginNewTask(in: .status(TaskStatus("shipped")))
        XCTAssertEqual(store.newTaskForm?.status, TaskStatus("shipped"))
        store.beginNewTask()
        XCTAssertEqual(store.newTaskForm?.status, TaskStatus("new"), "varsayılan: ilk todo")
    }

    func testCollapsedColumnsDefaultToArchivedAndPersist() async {
        let config = FakeConfigService()
        let (store, _) = await store([], catalog: catalog, config: config)
        let shelved = store.columns.first { $0.kind == .archived }!
        let shipped = store.columns.first { $0.kind == .done }!
        XCTAssertTrue(store.isCollapsed(shelved))
        XCTAssertFalse(store.isCollapsed(shipped))

        store.setCollapsed(shelved, false)
        store.setCollapsed(shipped, true)
        XCTAssertFalse(store.isCollapsed(shelved))
        XCTAssertTrue(store.isCollapsed(shipped))
        var saved: [String: Bool]?
        while saved?.count != 2 { saved = await config.uiState().taskCollapsedColumns; await Task.yield() }
        let source = store.sources[0].id.rawValue
        XCTAssertEqual(saved, ["\(source)/shelved": false, "\(source)/shipped": true])
    }

    func testVerifyWritesTheSourcesOwnReviewStatus() async {
        let (_, provider) = await store([], catalog: catalog)
        let created = await provider.created
        XCTAssertEqual(created.first?.status, TaskStatus("new"))
        let updates = await provider.updates
        XCTAssertEqual(updates.first?.patch.status, TaskStatus("built"))
    }
}
