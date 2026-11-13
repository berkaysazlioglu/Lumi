import XCTest
@testable import LumiMobileKit
import LumiWire

/// Tasks on the phone (Mac decision 137, mobile addendum): wire format,
/// list shaping, optimistic edits, the viewer lease and the demo board.
@MainActor
final class TasksTests: XCTestCase {
    private func decode(_ json: String) -> ServerMessage? {
        PhoneProtocol.decodeServerMessage(json)
    }

    private func makeModel() -> (AppModel, FakeRelayClient) {
        let client = FakeRelayClient()
        let store = InMemorySecureStore()
        store.write(PairingInfo(relayUrl: "wss://r.example", token: "0123456789abcdef", serverToken: "lrs_test"))
        return (AppModel(client: client, store: store), client)
    }

    private func eventually(timeout: Duration = .seconds(2), _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private let snapshotJSON = """
    {"v":1,"type":"tasks","payload":{"generatedAt":1000,"truncatedDone":2,
     "sources":[{"id":"s","name":"Team","kind":"custom","phase":"ready","canAssign":true,
       "capabilities":["create"],"fields":{"priority":"rw"},"me":{"id":"me","name":"Me"},
       "users":[{"id":"me","name":"Me"},{"id":"z","name":"Zed"},{"id":"a","name":"Amy"}]}],
     "tasks":[
       {"source":"s","id":"1","title":"Fix","status":"in_progress","priority":"high","labels":["x"],
        "assignee":{"id":"me","name":"Me"},"updatedAt":5,"needsAttention":false,"imageCount":2,"hasBody":true,
        "agent":{"state":"needsInput","title":"Claude Opus","terminalId":"T-1"}},
       {"source":"s","id":"2","title":"Weird","status":"blocked"},
       {"broken":true}
     ]}}
    """

    // MARK: - Wire

    func testSnapshotDecodesTolerantly() {
        guard case .tasks(let snapshot)? = decode(snapshotJSON) else { return XCTFail("not decoded") }
        XCTAssertEqual(snapshot.truncatedDone, 2)
        XCTAssertEqual(snapshot.sources.first?.assignOptions.map(\.id), ["me", "a", "z"], "You first, then by name")
        XCTAssertTrue(snapshot.sources.first?.canCreate == true)
        XCTAssertEqual(snapshot.tasks.map(\.id), ["1", "2"], "broken row dropped, not the board")
        XCTAssertEqual(snapshot.tasks[0].agent?.state, .needsInput)
        XCTAssertEqual(snapshot.tasks[0].agent?.terminalId, "T-1")
        XCTAssertEqual(snapshot.tasks[1].status, RemoteTaskStatus("blocked"), "raw value kept")
        XCTAssertEqual(snapshot.sources[0].statuses, RemoteTaskStatusDefinition.legacy, "older Mac: four defaults")
        XCTAssertEqual(snapshot.sources[0].placement(of: snapshot.tasks[1].status).id, .todo, "shown under the default status")
        XCTAssertEqual(snapshot.sources[0].statusName(of: snapshot.tasks[1].status), "blocked")
    }

    func testSourceCatalogDecodesAndDrivesSwipes() {
        let json = #"{"v":1,"type":"tasks","payload":{"sources":[{"id":"s","name":"Team","statuses":[{"id":"new","name":"New","kind":"todo"},{"id":"built","name":"Built","kind":"in_review","color":"teal"},{"id":"weird","name":"Weird","kind":"stuck"},{"id":"shipped","name":"Shipped","kind":"done"},{"id":"shelved","name":"Shelved","kind":"archived"}]}],"tasks":[]}}"#
        guard case .tasks(let snapshot)? = decode(json) else { return XCTFail("not decoded") }
        let source = snapshot.sources[0]
        XCTAssertEqual(source.statuses.map(\.id.rawValue), ["new", "built", "shipped", "shelved"], "unknown kind dropped")
        XCTAssertEqual(source.statuses[1].color, "teal")
        XCTAssertEqual(source.next(after: RemoteTaskStatus("new"))?.id, RemoteTaskStatus("built"))
        XCTAssertNil(source.next(after: RemoteTaskStatus("shipped")), "never swipes into archived")
        XCTAssertEqual(source.defaultStatus.id, RemoteTaskStatus("new"))
    }

    func testCommandFramesCarryTheTask() throws {
        func payload(_ action: CommandAction) throws -> [String: Any] {
            let frame = PhoneProtocol.commandFrame(OutgoingCommand(commandId: "c", action: action))
            let object = try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any]
            return try XCTUnwrap(object?["payload"] as? [String: Any])
        }
        let move = try payload(.taskMove(source: "s", taskId: "1", status: .inReview))
        XCTAssertEqual(move["action"] as? String, "task_move")
        XCTAssertEqual(move["status"] as? String, "in_review")
        XCTAssertEqual(move["sourceId"] as? String, "s")
        let unassign = try payload(.taskAssign(source: "s", taskId: "1", userIds: []))
        XCTAssertTrue(unassign["userId"] is NSNull, "older Macs read userId")
        XCTAssertEqual(unassign["userIds"] as? [String], [])
        let many = try payload(.taskAssign(source: "s", taskId: "1", userIds: ["a", "z"]))
        XCTAssertEqual(many["userIds"] as? [String], ["a", "z"])
        XCTAssertEqual(many["userId"] as? String, "a")
        let start = try payload(.taskStart(source: "s", taskId: "1", model: .opus, projectPath: nil, existingCheckout: false))
        XCTAssertEqual(start["model"] as? String, "opus")
        XCTAssertEqual(start["checkout"] as? String, "new")
        XCTAssertNil(start["projectPath"])
        XCTAssertEqual(try payload(.tasksSubscribe)["action"] as? String, "tasks_subscribe")
    }

    func testWelcomeCarriesCachedTasks() {
        let json = #"{"v":1,"type":"welcome","payload":{"macOnline":false,"tasks":{"sources":[],"tasks":[{"source":"s","id":"1","title":"T","status":"done"}]}}}"#
        guard case .welcome(let welcome)? = decode(json) else { return XCTFail("not decoded") }
        XCTAssertEqual(welcome.tasks?.tasks.first?.status, .done)
    }

    // MARK: - List shaping

    func testSectionsFilterByStatusSourceAndMine() {
        let me = TaskUserRef(id: "me", name: "Me")
        let tasks = [
            RemoteTask(source: "s", id: "a", title: "A", status: .todo, priority: "low", updatedAt: 9),
            RemoteTask(source: "s", id: "b", title: "B", status: .todo, priority: "urgent", updatedAt: 1),
            RemoteTask(source: "s", id: "c", title: "C", status: .done, assignees: [me]),
            RemoteTask(source: "t", id: "d", title: "D", status: .inReview, assignees: [me]),
        ]
        let sources = [TaskSourceSummary(id: "s", name: "S"), TaskSourceSummary(id: "t", name: "T")]
        func sections(source: String? = nil, showClosed: Bool = false, mineOnly: Bool = false) -> [TaskList.Section] {
            TaskList.sections(tasks, sources: sources, source: source, showClosed: showClosed, mineOnly: mineOnly) { _ in "me" }
        }
        XCTAssertEqual(sections().map(\.kind), [.todo, .inReview], "several sources: merged by kind")
        XCTAssertEqual(sections()[0].tasks.map(\.id), ["b", "a"], "urgent before low")
        XCTAssertEqual(sections(source: "t").flatMap(\.tasks).map(\.id), ["d"])
        XCTAssertEqual(sections(source: "t").map(\.id), ["in_review"], "one source: its own statuses")
        XCTAssertEqual(sections(showClosed: true, mineOnly: true).flatMap(\.tasks).map(\.id), ["d", "c"], "board order: In Review before Done")
    }

    func testSingleSourceSectionsFollowItsCatalog() {
        let catalog = [
            RemoteTaskStatusDefinition(id: RemoteTaskStatus("new"), name: "New", kind: .todo),
            RemoteTaskStatusDefinition(id: RemoteTaskStatus("built"), name: "Built", kind: .inReview),
            RemoteTaskStatusDefinition(id: RemoteTaskStatus("tested"), name: "Tested", kind: .inReview),
            RemoteTaskStatusDefinition(id: RemoteTaskStatus("dropped"), name: "Dropped", kind: .canceled),
        ]
        let tasks = [
            RemoteTask(source: "s", id: "1", title: "1", status: RemoteTaskStatus("tested")),
            RemoteTask(source: "s", id: "2", title: "2", status: RemoteTaskStatus("built")),
            RemoteTask(source: "s", id: "3", title: "3", status: RemoteTaskStatus("dropped")),
            RemoteTask(source: "s", id: "4", title: "4", status: RemoteTaskStatus("mystery")),
        ]
        let source = TaskSourceSummary(id: "s", name: "S", statuses: catalog)
        let open = TaskList.sections(tasks, sources: [source], source: nil, showClosed: false, mineOnly: false) { _ in nil }
        XCTAssertEqual(open.map(\.title), ["New", "Built", "Tested"])
        XCTAssertEqual(open[0].tasks.map(\.id), ["4"], "unknown status under the default")
        let all = TaskList.sections(tasks, sources: [source], source: nil, showClosed: true, mineOnly: false) { _ in nil }
        XCTAssertEqual(all.last?.title, "Dropped")
    }

    // MARK: - Model

    func testOptimisticMoveRevertsOnRejection() async {
        let (model, client) = makeModel()
        await model.start()
        guard case .tasks(let snapshot)? = decode(snapshotJSON) else { return XCTFail() }
        model.handle(.tasks(snapshot))
        let ref = TaskRef(source: "s", id: "1")

        model.moveTask(ref, to: .done)
        XCTAssertEqual(model.task(ref)?.status, .done, "shown at once")
        let sent = await eventually { client.commands.contains { if case .taskMove = $0.action { true } else { false } } }
        XCTAssertTrue(sent)
        let command = client.commands.last!
        model.handle(.commandResult(CommandResult(commandId: command.commandId, ok: false, error: "validation failed")))
        XCTAssertEqual(model.task(ref)?.status, .inProgress, "Mac's status comes back")
        XCTAssertEqual(model.taskError, "validation failed")
    }

    func testOptimisticEditEndsWhenTheMacAgrees() async {
        let (model, client) = makeModel()
        await model.start()
        guard case .tasks(let snapshot)? = decode(snapshotJSON) else { return XCTFail() }
        model.handle(.tasks(snapshot))
        let ref = TaskRef(source: "s", id: "1")
        model.assignTask(ref, to: TaskUserRef(id: "z", name: "Zed"))
        XCTAssertEqual(model.task(ref)?.assignees.map(\.id), ["z"])
        _ = await eventually { !client.commands.isEmpty }
        model.handle(.commandResult(CommandResult(commandId: client.commands.last!.commandId, ok: true, error: nil)))
        // Until the Mac's snapshot shows it, the optimistic value stays.
        XCTAssertEqual(model.task(ref)?.assignees.map(\.id), ["z"])
    }

    func testAssigneesListWinsAndMultiSourcesToggle() async {
        let json = """
        {"v":1,"type":"tasks","payload":{"generatedAt":1,"truncatedDone":0,
         "sources":[{"id":"s","name":"Team","kind":"custom","phase":"ready","canAssign":true,
           "capabilities":["multipleAssignees"],"me":{"id":"me","name":"Me"},
           "users":[{"id":"me","name":"Me"},{"id":"z","name":"Zed"}]}],
         "tasks":[{"source":"s","id":"1","title":"Fix","status":"todo",
           "assignee":{"id":"z","name":"Zed"},"assignees":[{"id":"z","name":"Zed"},{"id":"a","name":"Amy"}]}]}}
        """
        guard case .tasks(let snapshot)? = decode(json) else { return XCTFail("not decoded") }
        XCTAssertEqual(snapshot.tasks[0].assignees.map(\.id), ["z", "a"])
        XCTAssertTrue(snapshot.sources[0].allowsMultipleAssignees)

        let (model, client) = makeModel()
        await model.start()
        model.handle(.tasks(snapshot))
        let ref = TaskRef(source: "s", id: "1")
        model.addTaskAssignee(ref, TaskUserRef(id: "me", name: "Me"))
        XCTAssertEqual(model.task(ref)?.assignees.map(\.id), ["z", "a", "me"], "Assign to Me joins the others")
        model.toggleTaskAssignee(ref, TaskUserRef(id: "z", name: "Zed"))
        XCTAssertEqual(model.task(ref)?.assignees.map(\.id), ["a", "me"])
        let sent = await eventually { client.commands.count >= 2 }
        XCTAssertTrue(sent)
        guard case .taskAssign(_, _, let ids) = client.commands.last?.action else { return XCTFail("no assign") }
        XCTAssertEqual(ids, ["a", "me"])
    }

    func testSingleAssigneeSourceKeepsTheFirstPerson() async {
        let (model, client) = makeModel()
        await model.start()
        guard case .tasks(let snapshot)? = decode(snapshotJSON) else { return XCTFail() }
        model.handle(.tasks(snapshot))
        let ref = TaskRef(source: "s", id: "1")
        model.setTaskAssignees(ref, to: [TaskUserRef(id: "z", name: "Zed"), TaskUserRef(id: "a", name: "Amy")])
        XCTAssertEqual(model.task(ref)?.assignees.map(\.id), ["z"])
        _ = await eventually { !client.commands.isEmpty }
        guard case .taskAssign(_, _, let ids) = client.commands.last?.action else { return XCTFail("no assign") }
        XCTAssertEqual(ids, ["z"])
    }

    func testViewerLeaseSubscribesRenewsAndReleases() async {
        let (model, client) = makeModel()
        model.tasksRenewInterval = .milliseconds(20)
        await model.start()
        model.setTasksVisible(true)
        let renewed = await eventually {
            client.commands.filter { $0.action == .tasksSubscribe }.count >= 2
        }
        XCTAssertTrue(renewed, "lease renewed while visible")
        model.setTasksVisible(false)
        let released = await eventually { client.commands.last?.action == .tasksUnsubscribe }
        XCTAssertTrue(released)
        let count = client.commands.filter { $0.action == .tasksSubscribe }.count
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(client.commands.filter { $0.action == .tasksSubscribe }.count, count, "no renewals after leaving")
    }

    func testStartWithoutProjectAsksToPickOne() async {
        let (model, client) = makeModel()
        await model.start()
        model.startTask(TaskRef(source: "s", id: "1"), model: nil, projectPath: nil, existingCheckout: false)
        XCTAssertEqual(model.taskStartState, .sending)
        _ = await eventually { !client.commands.isEmpty }
        model.handle(.commandResult(CommandResult(commandId: client.commands.last!.commandId, ok: false, error: "no_project")))
        guard case .failed(_, let needsProject) = model.taskStartState else { return XCTFail("\(model.taskStartState)") }
        XCTAssertTrue(needsProject)
    }

    func testDetailIsStoredFromTheResult() async {
        let (model, client) = makeModel()
        await model.start()
        let ref = TaskRef(source: "s", id: "1")
        model.loadTaskDetail(ref)
        _ = await eventually { !client.commands.isEmpty }
        model.handle(.commandResult(CommandResult(commandId: client.commands.last!.commandId, ok: true, error: nil, data: ["body": "Hello", "prompt": "Work"])))
        XCTAssertEqual(model.detail(for: ref), TaskDetail(body: "Hello", prompt: "Work"))
    }

    // MARK: - Demo

    func testDemoBoardRoundTrip() async {
        let client = DemoRelayClient(replyDelay: .zero, connectDelay: .zero, streamTick: nil)
        let model = AppModel(client: client, store: DemoSecureStore(), prefs: InMemoryPreferenceStore())
        await model.start()
        let ready = await eventually { model.tasksSnapshot?.tasks.isEmpty == false }
        XCTAssertTrue(ready)
        let ref = TaskRef(source: DemoTaskBoard.sourceID, id: "WP-14")

        model.startTask(ref, model: .opus, projectPath: nil, existingCheckout: false)
        let started = await eventually { model.taskStartState == .succeeded && model.task(ref)?.agent?.state == .working }
        XCTAssertTrue(started)
        XCTAssertEqual(model.task(ref)?.status, .inProgress)
        XCTAssertEqual(model.task(ref)?.agent?.terminalId, DemoIDs.tiles, "Open Chat lands in a live demo session")

        model.loadTaskDetail(ref)
        let loaded = await eventually { model.detail(for: ref)?.body?.contains("TileDropAnimator") == true }
        XCTAssertTrue(loaded)

        model.createTask(source: DemoTaskBoard.sourceID, title: "From the phone")
        let created = await eventually { model.displayedTasks.contains { $0.title == "From the phone" } }
        XCTAssertTrue(created)
    }
}
