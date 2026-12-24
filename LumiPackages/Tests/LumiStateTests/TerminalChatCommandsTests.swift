import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 196: chat composer'ının `/` menüsü, model seçici ve transkriptten
/// türeyen composer verisi (model adı, skill'ler, arka plan görevleri).
@MainActor
final class TerminalChatCommandsTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var scheduler: RecordingScheduler!
    private let createdAt = Date(timeIntervalSince1970: 1_000)

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        scheduler = RecordingScheduler()
    }

    private var written: [String] { service.writtenTexts.map(\.1) }

    /// Açık chat'li bir Claude terminali; `events` verilirse transkript okunmuştur.
    private func makeChat(
        launchedDirectly: Bool = true,
        events: [TerminalChatTranscriptEvent] = []
    ) async -> (TerminalChatStore, TerminalID) {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: createdAt,
            claudeSessionID: "sid", launchedClaudeDirectly: launchedDirectly, provider: .claude
        )
        terminals.apply(.spawned(meta))
        let store = TerminalChatStore(
            source: FakeTerminalChatSource(events: events), terminals: terminals,
            images: FakeTerminalChatImages(), scheduler: scheduler
        )
        store.toggle(meta.id)
        if !events.isEmpty { await store.follow(meta.id, sessionID: "sid", repoPath: "/repo") }
        return (store, meta.id)
    }

    private func record(_ id: String, _ role: TerminalTranscriptRecord.Role, _ parts: [TerminalTranscriptRecord.Part],
                        at seconds: Double? = nil, model: String? = nil) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(
            id: id, role: role, timestamp: seconds.map(Date.init(timeIntervalSince1970:)), parts: parts, model: model
        )
    }

    // MARK: - `/` menüsü

    func testMenuOpensWhileTypingACommandNameAndFilters() async {
        let (store, id) = await makeChat()
        let composer = store.composer(for: id)
        XCTAssertNil(store.slashMenu(for: id), "boş taslakta menü yok")
        composer.draft = "/"
        XCTAssertEqual(store.slashMenu(for: id)?.commands.count, TerminalChatSlashCommands.builtIn.count)
        composer.draft = "/comp"
        XCTAssertEqual(store.slashMenu(for: id)?.commands.map(\.name), ["compact"])
        composer.draft = "/compact kısa tut"
        XCTAssertNil(store.slashMenu(for: id), "argüman yazılırken menü kapanır")
        composer.draft = "/yok-böyle-komut"
        XCTAssertNil(store.slashMenu(for: id))
    }

    func testSessionSkillsJoinTheMenu() async {
        let (store, id) = await makeChat(events: [.snapshot([
            record("s1", .system, [.skills([.init(name: "codex:rescue", summary: "Delegate")], isInitial: true)]),
        ])])
        store.composer(for: id).draft = "/resc"
        let command = store.slashMenu(for: id)?.selected
        XCTAssertEqual(command?.name, "codex:rescue")
        XCTAssertEqual(command?.isSkill, true)
    }

    func testSelectionWrapsAndResetsWhenTheDraftChanges() async {
        let (store, id) = await makeChat()
        let composer = store.composer(for: id)
        composer.draft = "/co"
        let names = store.slashMenu(for: id)?.commands.map(\.name) ?? []
        XCTAssertEqual(names, ["compact", "context", "cost", "config"])
        store.moveSlashSelection(by: -1, in: id)
        XCTAssertEqual(store.slashMenu(for: id)?.selected?.name, "config", "yukarı baştan sona sarar")
        store.moveSlashSelection(by: 1, in: id)
        store.moveSlashSelection(by: 1, in: id)
        XCTAssertEqual(store.slashMenu(for: id)?.selected?.name, "context")
        composer.draft = "/con"
        XCTAssertEqual(store.slashMenu(for: id)?.selection, 0)
    }

    func testEscapeClosesTheMenuUntilTheDraftChanges() async {
        let (store, id) = await makeChat()
        let composer = store.composer(for: id)
        composer.draft = "/co"
        store.dismissSlashMenu(id)
        XCTAssertNil(store.slashMenu(for: id))
        composer.draft = "/com"
        XCTAssertNotNil(store.slashMenu(for: id))
    }

    func testTabCompletesAndEnterSendsUnlessAnArgumentIsRequired() async throws {
        let (store, id) = await makeChat()
        let composer = store.composer(for: id)
        let catalog = TerminalChatSlashCommands.builtIn
        let compact = try XCTUnwrap(catalog.first { $0.name == "compact" })
        let addDir = try XCTUnwrap(catalog.first { $0.name == "add-dir" })

        store.completeSlashCommand(compact, in: id)
        XCTAssertEqual(composer.draft, "/compact ")
        XCTAssertNil(store.slashMenu(for: id))
        XCTAssertEqual(written, [])

        let completedOnly = await store.acceptSlashCommand(addDir, in: id)
        XCTAssertFalse(completedOnly)
        XCTAssertEqual(composer.draft, "/add-dir ")
        XCTAssertEqual(written, [], "zorunlu argüman yazılmadan gönderilmez")

        let sent = await store.acceptSlashCommand(compact, in: id)
        XCTAssertTrue(sent)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/compact"), "\r"])
        XCTAssertEqual(composer.draft, "")
        XCTAssertTrue(store.isOpen(id), "sonucu transkripte düşen komut chat'te kalır")
    }

    func testCompactShowsAsRunningUntilItsResultLandsInTheTranscript() async {
        let (store, id) = await makeChat(events: [.snapshot([record("u1", .user, [.text("selam")])])])
        XCTAssertEqual(store.session(for: id)?.isCompacting, false)

        store.composer(for: id).draft = "/compact kısa tut"
        await store.send(id)
        XCTAssertEqual(store.session(for: id)?.isCompacting, true, "Claude sıkıştırırken hiçbir şey yazmaz")

        store.apply(.append([
            record("b1", .system, [.compaction(TerminalChatCompaction(trigger: .manual))]),
            record("c1", .user, [.command(name: "compact", args: "kısa tut")]),
        ]), to: id)
        XCTAssertEqual(store.session(for: id)?.isCompacting, false)
        XCTAssertEqual(store.session(for: id)?.entries.map(\.kind), [.message, .command, .compaction])
    }

    func testCommandThatOpensATerminalScreenFlipsBackToTheTerminal() async {
        let (store, id) = await makeChat()
        store.composer(for: id).draft = "/config"
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/config"), "\r"])
        XCTAssertFalse(store.isOpen(id), "TUI ekranı chat'te görünmez")
    }

    // MARK: - Model

    func testModelSwitchSendsTheModelCommandOnlyWhileIdle() async {
        let (store, id) = await makeChat()
        XCTAssertTrue(store.canSwitchModel(id))
        terminals.apply(.statusChanged(id, .working))
        await store.switchModel(to: .opus, in: id)
        XCTAssertEqual(written, [], "çalışırken model komutu yazılmaz")
        terminals.apply(.statusChanged(id, .idle))
        store.composer(for: id).draft = "yarım mesaj"
        await store.switchModel(to: .opus, in: id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/model opus"), "\r"])
        XCTAssertEqual(store.composer(for: id).draft, "yarım mesaj", "taslağa dokunulmaz")
        XCTAssertTrue(store.isOpen(id))
    }

    func testModelSwitchIsNotOfferedForWrappedLaunches() async {
        let (store, id) = await makeChat(launchedDirectly: false)
        XCTAssertFalse(store.canSwitchModel(id), "özel model kaydı başka sunucuya konuşur")
        await store.switchModel(to: .sonnet, in: id)
        XCTAssertEqual(written, [])
    }

    /// Karar 209: effort modelle aynı kapıdan geçer.
    func testEffortSwitchSendsTheEffortCommandOnlyWhileIdle() async {
        let (store, id) = await makeChat()
        terminals.apply(.statusChanged(id, .working))
        await store.switchEffort(to: .xhigh, in: id)
        XCTAssertEqual(written, [], "çalışırken effort komutu yazılmaz")
        terminals.apply(.statusChanged(id, .idle))
        await store.switchEffort(to: .xhigh, in: id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/effort xhigh"), "\r"])
        XCTAssertTrue(store.isOpen(id), "argümanlı komut terminale döndürmez")
    }

    func testEffortSwitchIsNotOfferedForWrappedLaunches() async {
        let (store, id) = await makeChat(launchedDirectly: false)
        await store.switchEffort(to: .low, in: id)
        XCTAssertEqual(written, [])
    }

    func testSessionCarriesTheCurrentEffort() async {
        let (store, id) = await makeChat(events: [.snapshot([
            TerminalTranscriptRecord(id: "a1", role: .assistant, timestamp: nil, parts: [.text("x")], effort: .medium),
        ])])
        XCTAssertEqual(store.session(for: id)?.effort, .medium)
    }

    // MARK: - Transkriptten türeyen composer verisi

    func testSessionCarriesModelNameAndRunningBackgroundTasks() async {
        let launch = TerminalChatToolResult(toolUseID: "ag1", agent: .init(agentID: "task-1", isLaunch: true))
        let staleLaunch = TerminalChatToolResult(toolUseID: "ag0", agent: .init(agentID: "task-0", isLaunch: true))
        let (store, id) = await makeChat(events: [.snapshot([
            // Terminal doğmadan (1000) önce başlatılan görev: süreci artık yok.
            record("a0", .assistant, [.agentUse(TerminalChatAgentRun(toolUseID: "ag0", description: "eski"))], at: 900),
            record("r0", .user, [.toolResult(staleLaunch)], at: 901),
            record("a1", .assistant, [.agentUse(TerminalChatAgentRun(toolUseID: "ag1", description: "yeni"))],
                   at: 1_100, model: "claude-fable-5-2"),
            record("r1", .user, [.toolResult(launch)], at: 1_101),
        ])])
        let session = store.session(for: id)
        XCTAssertEqual(session?.modelName, "Fable 5.2")
        XCTAssertEqual(session?.backgroundTasks.map(\.title), ["yeni"])
        XCTAssertEqual(session?.entries.first?.agent?.status, .stopped)

        store.toggle(id)
        XCTAssertEqual(store.session(for: id)?.backgroundTasks, [], "kapanınca şerit boşalır")
    }

    /// Karar 207: yakındaki satır için pencere o yöne uzar; görünen satır pencereyi oynatmaz.
    func testRevealWidensTheWindowToShowANearbyEarlyRow() async {
        let page = TerminalChatWindow.maximumPageEntries
        let count = page * 2 + 10
        let records = (0..<count).map { record("m\($0)", .user, [.text("mesaj \($0)")]) }
        let (store, id) = await makeChat(events: [.snapshot(records)])
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "m\(count - page)")

        store.reveal(entryID: "m40", in: id)
        XCTAssertTrue(store.session(for: id)?.visibleEntries.contains { $0.id == "m40" } == true)
        XCTAssertEqual(store.session(for: id)?.window.followsTail, true, "kuyruk yerinde: pencere yalnız yukarı uzadı")
        let range = store.session(for: id)?.window.range

        store.reveal(entryID: "m\(count - 1)", in: id)
        XCTAssertEqual(store.session(for: id)?.window.range, range, "görünen satır pencereyi oynatmaz")
    }
}
