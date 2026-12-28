import Foundation
import LumiKit
import LumiTestSupport
@testable import LumiState
import XCTest

/// Karar 214: okurun gelip gitmesi ("NEW" çizgisi), chat'in terminali kapladığı
/// haberi ve alt ajanın kendi sohbeti.
@MainActor
final class TerminalChatReadingTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var meta: TerminalMeta!
    private let window = UUID()
    private let left = Date(timeIntervalSince1970: 1_000)
    private let back = Date(timeIntervalSince1970: 2_000)

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        meta = spawn()
    }

    private func spawn() -> TerminalMeta {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid", provider: .claude
        )
        terminals.apply(.spawned(meta))
        return meta
    }

    private func record(
        _ id: String, _ role: TerminalTranscriptRecord.Role, _ text: String, at time: TimeInterval = 1_500
    ) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: Date(timeIntervalSince1970: time), parts: [.text(text)])
    }

    private func openStore(_ source: any TerminalChatTranscriptSourcing = FakeTerminalChatSource(events: [])) -> TerminalChatStore {
        let store = TerminalChatStore(source: source, terminals: terminals, images: FakeTerminalChatImages())
        store.toggle(meta.id)
        store.apply(.snapshot([record("u1", .user, "soru", at: 500), record("a1", .assistant, "ilk", at: 600)]), to: meta.id)
        store.setWatching(true, by: window, in: meta.id, at: left)
        return store
    }

    // MARK: - NEW çizgisi

    func testMarkerAppearsOnReturnAndGoesWhenTheReaderAnswers() {
        let store = openStore()
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.apply(.append([record("a2", .assistant, "yokken geldi")]), to: meta.id)
        XCTAssertNil(store.newMarkerRow(meta.id), "okur dönene kadar çizgi yok")

        store.setWatching(true, by: window, in: meta.id, at: back)
        let row = store.session(for: meta.id)?.entries.last?.id
        XCTAssertNotNil(row)
        XCTAssertEqual(store.newMarkerRow(meta.id), row)

        store.apply(.append([record("a3", .assistant, "canlı", at: 2_100)]), to: meta.id)
        store.transcriptChanged(meta.id, at: back)
        XCTAssertEqual(store.newMarkerRow(meta.id), row, "çizgi yerinde kalır")

        store.dismissNewMarker(meta.id)
        XCTAssertNil(store.newMarkerRow(meta.id))
    }

    /// Ekrandan çıkan kart transkripti izlemez: dönüşte satırlar az sonra gelir.
    func testRowsCatchingUpAfterTheReturnAreMarkedButLiveOnesAreNot() {
        let store = openStore()
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.setWatching(true, by: window, in: meta.id, at: back)
        XCTAssertNil(store.newMarkerRow(meta.id))

        store.apply(.append([record("a2", .assistant, "dönüşten sonra yazıldı", at: 2_001)]), to: meta.id)
        store.transcriptChanged(meta.id, at: back.addingTimeInterval(1))
        XCTAssertNil(store.newMarkerRow(meta.id))

        store.apply(.append([record("a3", .assistant, "ayrıyken yazıldı", at: 1_900)]), to: meta.id)
        store.transcriptChanged(meta.id, at: back.addingTimeInterval(1))
        XCTAssertNotNil(store.newMarkerRow(meta.id))
    }

    func testCatchingUpStopsAfterAMoment() {
        let store = openStore()
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.setWatching(true, by: window, in: meta.id, at: back)
        store.transcriptChanged(meta.id, at: back.addingTimeInterval(TerminalChatStore.catchUpWindow + 1))
        XCTAssertNil(store.reader(for: meta.id).mark)
    }

    /// Grid ⇄ maximize: yeni görünüm eskisi gitmeden gelir — okur hiç ayrılmadı.
    func testRebuildingTheCardIsNotAnAbsence() {
        let store = openStore()
        let rebuilt = UUID()
        store.setWatching(true, by: rebuilt, in: meta.id, at: left)
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.apply(.append([record("a2", .assistant, "yeni")]), to: meta.id)
        store.transcriptChanged(meta.id, at: back)
        XCTAssertNil(store.newMarkerRow(meta.id))
    }

    /// Chat kapalıyken gelenler: satırlar bırakılır, dönüşte baştan okunur.
    func testClosingTheChatCountsAsAway() {
        let store = openStore()
        store.toggle(meta.id)
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.toggle(meta.id)
        store.setWatching(true, by: UUID(), in: meta.id, at: back)
        store.apply(.snapshot([
            record("u1", .user, "soru", at: 500), record("a1", .assistant, "ilk", at: 600), record("a2", .assistant, "terminaldeyken"),
        ]), to: meta.id)
        store.transcriptChanged(meta.id, at: back.addingTimeInterval(60))

        let entries = store.session(for: meta.id)?.entries ?? []
        XCTAssertEqual(entries.first { $0.id == store.newMarkerRow(meta.id) }?.text, "terminaldeyken")
    }

    func testMarkerIsOffWhenThePreferenceIsOff() {
        let store = openStore()
        var preferences = TerminalChatPreferences()
        preferences.marksNewMessages = false
        store.applyPreferences(preferences)
        store.setWatching(false, by: window, in: meta.id, at: left)
        store.apply(.append([record("a2", .assistant, "yeni")]), to: meta.id)
        store.setWatching(true, by: window, in: meta.id, at: back)
        XCTAssertNil(store.newMarkerRow(meta.id))
    }

    // MARK: - Terminalin üstünün kaplanması

    /// Kapanış haberi sohbet kapanmadan önce, odak terminale dönmeden gelir.
    func testCoverageIsReportedWithEveryToggleAndNeverWritesToTheTerminal() {
        let store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages()
        )
        var log: [(TerminalID, Bool, wasOpen: Bool)] = []
        store.onCoverageChange = { [unowned store] id, isCovered in log.append((id, isCovered, store.isOpen(id))) }

        for _ in 0..<50 { store.toggle(meta.id) }

        XCTAssertEqual(log.map(\.1), (0..<50).map { $0 % 2 == 0 })
        XCTAssertTrue(log.allSatisfy { $0.0 == meta.id && $0.1 != $0.wasOpen }, "durum değişmeden önce bildirilir")
        XCTAssertTrue(service.writtenTexts.isEmpty, "geçiş PTY'ye tek bayt yazmaz")
        XCTAssertTrue(service.resizeCalls.isEmpty)
        XCTAssertTrue(service.killedIDs.isEmpty)
        XCTAssertEqual(service.spawnAttempts, 0)
    }

    func testTerminalOpeningInChatStartsCovered() {
        let store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages()
        )
        var covered: [Bool] = []
        store.onCoverageChange = { covered.append($1) }
        store.applyOpensByDefault(true)
        store.terminalSpawned(spawn())
        XCTAssertEqual(covered, [true])
    }

    // MARK: - Alt ajan

    private func agentRecords(_ agentID: String?) -> [TerminalTranscriptRecord] {
        [TerminalTranscriptRecord(id: "call", role: .assistant, timestamp: left, parts: [.agentUse(
            TerminalChatAgentRun(toolUseID: "tool-1", agentID: agentID, description: "Review", prompt: "Şunu incele")
        )])]
    }

    func testSubagentHasItsOwnUnfoldedConversationOnTheSameMachinery() async {
        let cursor = TerminalChatTranscriptCursor(offset: 10, lineIndex: 1)
        let source = FakeResumableTerminalChatSource(scripts: [
            [.init(event: .snapshot([record("s1", .user, "Şunu incele"), record("s2", .assistant, "bakıyorum")]), cursor: cursor)],
            [.init(event: .append([record("s3", .assistant, "bitti")]), cursor: cursor)],
        ])
        let store = openStore(source)
        store.apply(.append(agentRecords("agent-9")), to: meta.id)
        let mainEntries = store.session(for: meta.id)?.entries

        store.openSubagent("agent-9", in: meta.id)
        guard let thread = store.reader(for: meta.id).subagentPath.last else { return XCTFail("açılmadı") }
        XCTAssertEqual(store.subagentRun(thread)?.description, "Review")
        XCTAssertEqual(store.shownConversation(meta.id), thread.id, "⌘F alt ajanda arar")
        XCTAssertTrue(store.isReadOnlyConversation(thread.id))
        XCTAssertFalse(store.isReadOnlyConversation(meta.id))

        await store.followSubagent(thread, agentID: "agent-9")
        XCTAssertEqual(store.session(for: thread.id)?.entries.map(\.text), ["Şunu incele", "bakıyorum"])
        XCTAssertEqual(store.session(for: meta.id)?.entries, mainEntries, "ana sohbet değişmez")

        store.closeSubagent(meta.id)
        XCTAssertTrue(store.reader(for: meta.id).subagentPath.isEmpty)
        XCTAssertEqual(store.shownConversation(meta.id), meta.id)

        store.openSubagent("agent-9", in: meta.id)
        XCTAssertEqual(store.reader(for: meta.id).subagentPath.last, thread, "aynı oturuma dönülür")
        await store.followSubagent(thread, agentID: "agent-9")
        XCTAssertEqual(store.session(for: thread.id)?.entries.count, 3)
        XCTAssertEqual(source.requests.last?.cursor, cursor, "kalınan yerden sürer")
    }

    /// İç içe alt ajanda Esc bir düzey yukarı çıkar; menü doğrudan geçer.
    func testNestedSubagentsGoUpOneLevelAtATime() {
        let store = openStore()
        store.apply(.append(agentRecords("agent-1")), to: meta.id)
        store.openSubagent("agent-1", in: meta.id)
        guard let outer = store.reader(for: meta.id).subagentPath.last else { return XCTFail("açılmadı") }
        store.apply(.snapshot(agentRecords("agent-2")), to: outer.id)

        store.openSubagent("agent-2", in: outer.id)
        XCTAssertEqual(store.reader(for: meta.id).subagentPath.map(\.key), ["agent-1", "agent-2"])
        XCTAssertEqual(store.subagentRun(store.reader(for: meta.id).subagentPath[1])?.agentID, "agent-2")

        store.closeSubagent(meta.id)
        XCTAssertEqual(store.reader(for: meta.id).subagentPath, [outer])
        store.switchSubagent("agent-7", in: meta.id)
        XCTAssertEqual(store.reader(for: meta.id).subagentPath.map(\.key), ["agent-7"])
        store.closeAllSubagents(meta.id)
        XCTAssertTrue(store.reader(for: meta.id).subagentPath.isEmpty)
    }

    /// Transkriptini henüz bilmediğimiz ajan çağrısının kimliğiyle açılır.
    func testSubagentWithoutAnAgentIDStillOpens() {
        let store = openStore()
        store.apply(.append(agentRecords(nil)), to: meta.id)
        store.openSubagent("tool-1", in: meta.id)
        guard let thread = store.reader(for: meta.id).subagentPath.last else { return XCTFail("açılmadı") }
        XCTAssertEqual(store.subagentRun(thread)?.prompt, "Şunu incele")
        XCTAssertNil(store.subagentRun(thread)?.agentID)
    }

    /// Chat kapanınca alt ajan oturumları bırakılır; başka terminalin budaması
    /// açık olanı düşürmez.
    func testSubagentSessionsLiveAsLongAsTheChat() {
        let store = openStore()
        store.apply(.append(agentRecords("agent-1")), to: meta.id)
        store.openSubagent("agent-1", in: meta.id)
        let thread = store.reader(for: meta.id).subagentPath[0]

        store.toggle(spawn().id)
        XCTAssertNotNil(store.session(for: thread.id), "terminal olmaması kapanmış demek değildir")

        store.toggle(meta.id)
        XCTAssertNil(store.session(for: thread.id))
        XCTAssertTrue(store.reader(for: meta.id).subagentPath.isEmpty)
    }
}
