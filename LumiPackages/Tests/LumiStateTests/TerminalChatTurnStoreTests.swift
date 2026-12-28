import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 214: turların katlanması store'da — ne zaman kapanır, ne zaman okurun
/// altından çekilmez, arama ve "satıra git" katlı turu nasıl açar.
@MainActor
final class TerminalChatTurnStoreTests: XCTestCase {
    typealias Record = TerminalTranscriptRecord

    private var terminals: TerminalListStore!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        terminals = TerminalListStore(service: FakeTerminalService(), toasts: ToastStore(autoDismissAfter: 60))
        id = TerminalID()
        terminals.apply(.spawned(TerminalMeta(
            id: id, name: "claude", repoPath: "/repo", createdAt: Date(timeIntervalSince1970: 0), claudeSessionID: "sid"
        )))
        store = TerminalChatStore(terminals: terminals)
        store.toggle(id)
    }

    private func user(_ id: String, _ text: String = "soru") -> Record {
        Record(id: id, role: .user, timestamp: Date(timeIntervalSince1970: 100), parts: [.text(text)])
    }

    private func say(_ id: String, _ text: String = "cevap") -> Record {
        Record(id: id, role: .assistant, timestamp: Date(timeIntervalSince1970: 101), parts: [.text(text)])
    }

    private func work(_ id: String) -> Record {
        Record(id: id, role: .assistant, timestamp: Date(timeIntervalSince1970: 102), parts: [
            .toolUse(TerminalChatToolCall(id: "t-" + id, name: "Bash", label: id, isFinished: true)),
        ])
    }

    private func end(_ id: String) -> Record {
        Record(id: id, role: .system, timestamp: Date(timeIntervalSince1970: 110), parts: [
            .turn(.ended(outcome: .completed, durationMs: 10_000)),
        ])
    }

    private var drawn: [String] { store.session(for: id)?.entries.map(\.id) ?? [] }

    // MARK: - Bitiş

    func testHistoryOpensFoldedAndTheRunningTurnFoldsWhenItSettles() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([
            user("u1"), work("w1"), say("a1"), end("e1"), user("u2"), work("w2"),
        ]), to: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a1", "u2", "turn:u2", "tools:w2"])

        store.apply(.append([say("a2"), end("e2")]), to: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a1", "u2", "turn:u2", "a2"])
        XCTAssertEqual(store.session(for: id)?.rawEntries.count, 6, "ham satırlar eksilmez")
    }

    func testATurnDoesNotCollapseWhileTheReaderIsAwayFromTheBottom() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([user("u1"), work("w1")]), to: id)
        store.setPinnedToBottom(false, for: id)
        store.apply(.append([say("a1"), end("e1")]), to: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "tools:w1", "a1"])
        XCTAssertEqual(store.session(for: id)?.expandedTurns, ["u1"])
        store.toggleTurn("u1", in: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a1"])
    }

    func testATurnWithAnOpenRowStaysOpen() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([user("u1"), work("w1")]), to: id)
        store.disclosures(for: id).set(TerminalChatDisclosures.key(turnID: "u1", "tools:w1"), isOpen: true)
        store.apply(.append([say("a1"), end("e1")]), to: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "tools:w1", "a1"])

        store.apply(.append([user("u2"), work("w2")]), to: id)
        store.apply(.append([say("a2"), end("e2")]), to: id)
        XCTAssertEqual(drawn.suffix(3), ["u2", "turn:u2", "a2"], "başka turun açık satırı bunu tutmaz")
    }

    // MARK: - Çalışma durumu

    /// Mesaj transkripte düşmeden ajan uyanır: sonu yazılmamış önceki tur
    /// yeniden "çalışıyor" görünmemeli.
    func testWakingUpDoesNotReopenThePreviousTurn() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([user("u1"), work("w1"), say("a1")]), to: id)
        store.setWorking(false, for: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a1"])

        store.setWorking(true, for: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a1"])
        XCTAssertEqual(store.session(for: id)?.entries[1].turn?.outcome, .completed)

        store.apply(.append([user("u2")]), to: id)
        XCTAssertEqual(drawn.suffix(2), ["u2", "turn:u2"])
        XCTAssertEqual(store.session(for: id)?.entries.last?.turn?.outcome, .running)
    }

    /// Dinlenen tura gerçekten yeni iş düşerse yeniden yürür.
    func testARestedTurnRunsAgainWhenWorkArrives() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([user("u1"), say("a1")]), to: id)
        store.setWorking(false, for: id)
        store.setWorking(true, for: id)
        store.apply(.append([work("w1")]), to: id)
        XCTAssertEqual(store.session(for: id)?.entries[1].turn?.outcome, .running)
    }

    /// Chat, ajan zaten çalışırken açıldı: ilk bildirim "yeniden uyandı" değildir.
    func testTheFirstReportDoesNotRestTheTurn() {
        store.apply(.snapshot([user("u1"), say("a1")]), to: id)
        store.setWorking(true, for: id)
        XCTAssertEqual(store.session(for: id)?.entries[1].turn?.outcome, .running)
    }

    /// İzin beklerken durum "çalışıyor" değildir; tur katlanmaz.
    func testTheTurnStaysOpenWhileADecisionIsAwaited() {
        store.setWorking(true, for: id)
        store.apply(.snapshot([user("u1"), say("a0"), work("w1"), say("a1", "izin istiyorum")]), to: id)
        terminals.apply(.awaitingDecisionChanged(id, true))
        store.setWorking(false, for: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "a0", "tools:w1", "a1"])
        XCTAssertEqual(store.session(for: id)?.entries[1].turn?.outcome, .running)
    }

    // MARK: - Aç / katla

    func testTogglingATurnKeepsItsBarInTheWindow() {
        var records: [Record] = []
        for turn in 0..<4 {
            records.append(user("u\(turn)"))
            for step in 0..<120 { records += [say("s\(turn)-\(step)", String(repeating: "x", count: 2_000)), work("w\(turn)-\(step)")] }
            records += [say("a\(turn)"), end("e\(turn)")]
        }
        store.apply(.snapshot(records), to: id)
        XCTAssertEqual(store.session(for: id)?.entries.count, 12)

        store.toggleTurn("u3", in: id)
        let session = store.session(for: id)
        XCTAssertTrue(session?.visibleEntries.contains { $0.id == "turn:u3" } == true)
        XCTAssertGreaterThan(session?.laterCount ?? 0, 0, "dev tur bütünüyle çizilmez")
        XCTAssertLessThanOrEqual(
            TerminalChatWindow.weight(of: session?.visibleEntries ?? []), TerminalChatWindow.trimBudget
        )

        store.toggleTurn("u3", in: id)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.last?.id, "a3")
    }

    /// Dipteyken uzun tur cevabına katlanınca pencere son sayfaya tamamlanır.
    func testTheWindowRefillsWhenALongTurnFolds() {
        store.setWorking(true, for: id)
        var records: [Record] = []
        for turn in 0..<5 { records += [user("u\(turn)"), work("w\(turn)"), say("a\(turn)"), end("e\(turn)")] }
        records.append(user("long"))
        for step in 0..<200 { records += [say("s\(step)"), work("l\(step)")] }
        store.apply(.snapshot(records), to: id)
        XCTAssertGreaterThan(store.session(for: id)?.hiddenCount ?? 0, 0)

        store.apply(.append([say("son"), end("eson")]), to: id)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "u0")
        XCTAssertEqual(store.session(for: id)?.visibleEntries.last?.id, "son")
    }

    func testExpandedTurnsSurviveLeavingTheChat() async {
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: [.snapshot([user("u1"), work("w1"), say("a1"), end("e1")])]),
            terminals: terminals, images: FakeTerminalChatImages()
        )
        store.toggle(id)
        await store.follow(id, .claude("sid", in: "/repo"))
        store.toggleTurn("u1", in: id)
        store.toggle(id)
        store.toggle(id)
        await store.follow(id, .claude("sid", in: "/repo"))
        XCTAssertEqual(drawn, ["u1", "turn:u1", "tools:w1", "a1"])
        await store.follow(id, .claude("başka", in: "/repo"))
        XCTAssertEqual(store.session(for: id)?.expandedTurns, [])
    }

    // MARK: - Arama ve satıra gitme

    func testSearchOpensTheFoldedTurnItStepsInto() {
        store.apply(.snapshot([
            user("u1"), say("x1", "iğne burada"), work("w1"), say("a1"), end("e1"), user("u2", "iğne nerede"), say("a2"), end("e2"),
        ]), to: id)
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        XCTAssertEqual(store.session(for: id)?.search.statusText, "2/2", "katlı turdaki eşleşme sayılır")
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "u2")
        XCTAssertFalse(drawn.contains("x1"), "varılmadan açılmaz")

        store.previousMatch(id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "x1")
        XCTAssertTrue(drawn.contains("x1"))

        store.toggleTurn("u1", in: id)
        store.apply(.append([user("u3")]), to: id)
        XCTAssertFalse(drawn.contains("x1"), "okurun katladığı tur yeni satırla geri açılmaz")
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "x1")
    }

    func testRevealOpensTheTurnThatHidesTheRow() {
        store.apply(.snapshot([user("u1"), work("w1"), say("a1"), end("e1")]), to: id)
        store.reveal(entryID: "tools:w1", in: id)
        XCTAssertEqual(drawn, ["u1", "turn:u1", "tools:w1", "a1"])
        store.reveal(entryID: "yok", in: id)
        XCTAssertEqual(store.session(for: id)?.expandedTurns, ["u1"])
    }

    func testFileCardsFollowThePreference() {
        let change = TerminalChatFileChange(path: "/a", kind: .added)
        store.apply(.snapshot([user("u1"), Record(id: "w1", role: .assistant, timestamp: nil, parts: [
            .toolUse(TerminalChatToolCall(id: "t", name: "Write", label: "a", isFinished: true, changes: [change])),
        ]), say("a1"), end("e1")]), to: id)
        XCTAssertEqual(drawn.last, "files:u1")
        var preferences = TerminalChatPreferences()
        preferences.showsTurnFileChanges = false
        store.applyPreferences(preferences)
        XCTAssertEqual(drawn.last, "a1")
    }

    func testDisclosureKeysShareTheTurnPrefix() {
        XCTAssertEqual(TerminalChatDisclosures.key(turnID: "u1", "tools:a", "t1"), "u1/tools:a/t1")
        XCTAssertEqual(TerminalChatDisclosures.key(turnID: nil, "notice"), "notice")
    }
}
