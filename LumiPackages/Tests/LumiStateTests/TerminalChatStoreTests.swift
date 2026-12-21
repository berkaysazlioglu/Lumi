import Foundation
import Observation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Terminal kartlarının chat görünümü (karar 154, 192).
@MainActor
final class TerminalChatStoreTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var id: TerminalID!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date())
        terminals.apply(.spawned(meta))
        id = meta.id
    }

    private func text(_ id: String, _ role: TerminalTranscriptRecord.Role, _ text: String) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: nil, parts: [.text(text)])
    }

    private func makeStore(_ events: [TerminalChatTranscriptEvent]) -> (TerminalChatStore, FakeTerminalChatSource) {
        let source = FakeTerminalChatSource(events: events)
        return (TerminalChatStore(source: source, terminals: terminals, images: FakeTerminalChatImages()), source)
    }

    /// Açık chat + takip edilmiş transkript.
    private func followedStore(_ events: [TerminalChatTranscriptEvent]) async -> TerminalChatStore {
        let (store, _) = makeStore(events)
        store.toggle(id)
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        return store
    }

    // MARK: - Terminal başına gözlem (karar 203)

    private final class ObservationFlag: @unchecked Sendable {
        var didFire = false
    }

    /// Bir sohbete düşen satır yalnız o terminalin görünümlerini uyandırır:
    /// eskiden bütün kart header'ları ve açık bütün chat'ler yeniden çiziliyordu.
    func testTranscriptAppendOnlyNotifiesObserversOfThatTerminal() {
        let other = spawn(claudeSessionID: "other")
        let (store, _) = makeStore([])
        store.toggle(id)
        store.toggle(other)
        store.apply(.snapshot([text("1", .user, "hi")]), to: id)

        let otherFlag = ObservationFlag()
        let ownFlag = ObservationFlag()
        withObservationTracking {
            _ = store.isOpen(other)
            _ = store.session(for: other)?.entries
        } onChange: { otherFlag.didFire = true }
        withObservationTracking { _ = store.session(for: self.id)?.entries } onChange: { ownFlag.didFire = true }

        store.apply(.append([text("2", .assistant, "hello")]), to: id)

        XCTAssertTrue(ownFlag.didFire)
        XCTAssertFalse(otherFlag.didFire, "başka terminalin sohbeti bu kartı yeniden çizdirmemeli")
        XCTAssertEqual(store.session(for: id)?.entries.count, 2)
    }

    /// Henüz oturumu olmayan terminali izleyen header, chat açılınca uyanır.
    func testOpeningChatNotifiesObserverOfATerminalWithoutSession() {
        let (store, _) = makeStore([])
        let flag = ObservationFlag()
        withObservationTracking { _ = store.isOpen(self.id) } onChange: { flag.didFire = true }

        store.toggle(id)

        XCTAssertTrue(flag.didFire)
        XCTAssertTrue(store.isOpen(id))
    }

    func testDuplicateAppendDoesNotNotifyObservers() {
        let (store, _) = makeStore([])
        store.toggle(id)
        store.apply(.snapshot([text("1", .user, "hi")]), to: id)
        let flag = ObservationFlag()
        withObservationTracking { _ = store.session(for: self.id) } onChange: { flag.didFire = true }

        store.apply(.append([text("1", .user, "hi")]), to: id)

        XCTAssertFalse(flag.didFire)
    }

    func testToggleOpensAndCloses() {
        let (store, _) = makeStore([])
        XCTAssertFalse(store.isOpen(id))
        store.toggle(id)
        XCTAssertTrue(store.isOpen(id))
        store.toggle(id)
        XCTAssertFalse(store.isOpen(id))
        XCTAssertEqual(service.focusCalls.last, id, "kapanınca klavye terminale döner")
    }

    /// Header düğmesi aktif olmayan kartta basılırsa kart seçilir: klavye
    /// o kartın composer'ına gider (karar 195).
    func testOpeningSelectsTheCard() {
        let other = spawn(claudeSessionID: nil)
        XCTAssertEqual(terminals.activeTerminalID, other)
        let (store, _) = makeStore([])

        store.toggle(id)

        XCTAssertEqual(terminals.activeTerminalID, id)
    }

    // MARK: - Varsayılan görünüm (karar 195)

    @discardableResult
    private func spawn(claudeSessionID: String?) -> TerminalID {
        let meta = TerminalMeta(
            id: TerminalID(), name: "c", repoPath: "/repo", createdAt: Date(), claudeSessionID: claudeSessionID
        )
        terminals.apply(.spawned(meta))
        return meta.id
    }

    private func wiredStore(opensByDefault: Bool) -> TerminalChatStore {
        let (store, _) = makeStore([])
        store.applyOpensByDefault(opensByDefault)
        terminals.onSpawned = { [weak store] in store?.terminalSpawned($0) }
        return store
    }

    func testClaudeTerminalOpensInChatWhenDefaultIsOn() {
        let store = wiredStore(opensByDefault: true)

        let claude = spawn(claudeSessionID: "sid")

        XCTAssertTrue(store.isOpen(claude))
    }

    func testDefaultOffLeavesTheTerminalView() {
        let store = wiredStore(opensByDefault: false)

        let claude = spawn(claudeSessionID: "sid")

        XCTAssertFalse(store.isOpen(claude))
    }

    func testTerminalWithoutClaudeSessionStaysATerminal() {
        let store = wiredStore(opensByDefault: true)

        let bash = spawn(claudeSessionID: nil)

        XCTAssertFalse(store.isOpen(bash))
    }

    /// Kimliği sonradan öğrenilen (düz shell'de elle başlatılan) claude açılmaz.
    func testAdoptedSessionDoesNotOpenChat() {
        let store = wiredStore(opensByDefault: true)
        let bash = spawn(claudeSessionID: nil)

        terminals.apply(.claudeSessionIDChanged(bash, "sid"))

        XCTAssertFalse(store.isOpen(bash))
    }

    /// Varsayılan yalnız doğuşta uygulanır: kullanıcı terminale döndüyse öyle kalır.
    func testUserChoiceSurvivesTheDefault() {
        let store = wiredStore(opensByDefault: true)
        let claude = spawn(claudeSessionID: "sid")

        store.toggle(claude)

        XCTAssertFalse(store.isOpen(claude))
    }

    func testOpeningRequestsComposerFocus() {
        let (store, _) = makeStore([])
        let before = store.composer(for: id).focusRequest
        store.toggle(id)
        XCTAssertGreaterThan(store.composer(for: id).focusRequest, before)
    }

    func testFollowLoadsSnapshotAndAppendsWithoutDuplicates() async {
        let (store, source) = makeStore([
            .snapshot([text("u1", .user, "selam"), text("a1", .assistant, "merhaba")]),
            .append([text("a1", .assistant, "merhaba"), text("u2", .user, "devam")]),
        ])
        store.toggle(id)
        XCTAssertEqual(store.session(for: id)?.isLoaded, false)
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(source.requested.first?.sessionID, "sid")
        XCTAssertEqual(store.session(for: id)?.isLoaded, true)
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1", "a1", "u2"])
    }

    func testAppendedToolResultGrowsTheExistingToolRow() async {
        let call = TerminalChatToolCall(id: "t1", name: "Read", label: "1.png", filePath: "/s/1.png")
        let store = await followedStore([
            .snapshot([TerminalTranscriptRecord(id: "a1", role: .assistant, timestamp: nil, parts: [.toolUse(call)])]),
            .append([TerminalTranscriptRecord(id: "r1", role: .user, timestamp: nil, parts: [
                .toolResult(TerminalChatToolResult(toolUseID: "t1", isError: false, images: [TerminalChatImage(id: "r1#0.0")])),
            ])]),
        ])
        let entries = store.session(for: id)?.entries ?? []
        XCTAssertEqual(entries.map(\.id), ["tools:a1"])
        XCTAssertEqual(entries.first?.images.first?.candidatePaths, ["/s/1.png"])
    }

    func testFollowIgnoresEventsWhenChatIsClosed() async {
        let (store, _) = makeStore([.snapshot([text("u1", .user, "selam")])])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertNil(store.session(for: id))
    }

    func testClosingDropsMessages() async {
        let store = await followedStore([.snapshot([text("u1", .user, "selam")])])
        store.toggle(id)
        XCTAssertEqual(store.session(for: id)?.entries, [])
        XCTAssertEqual(store.session(for: id)?.records, [])
        XCTAssertEqual(store.session(for: id)?.isLoaded, false)
    }

    func testOnlyTheLastPageIsVisibleUntilLoadEarlier() async {
        let count = TerminalChatStore.pageSize + 50
        let records = (0..<count).map { text("m\($0)", .user, "mesaj \($0)") }
        let store = await followedStore([.snapshot(records)])
        XCTAssertEqual(store.session(for: id)?.visibleEntries.count, TerminalChatStore.pageSize)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "m50")
        XCTAssertEqual(store.session(for: id)?.hiddenCount, 50)
        store.loadEarlier(id)
        XCTAssertEqual(store.session(for: id)?.hiddenCount, 0)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.count, count)
    }

    func testSearchSelectsNewestMatchAndWraps() async {
        let store = await followedStore([.snapshot([
            text("u1", .user, "hata var"),
            text("a1", .assistant, "bakıyorum"),
            text("a2", .assistant, "hata düzeldi"),
        ])])
        store.openSearch(id)
        XCTAssertEqual(store.session(for: id)?.search.statusText, "0/0")
        store.setSearchText("hata", for: id)
        XCTAssertEqual(store.session(for: id)?.search.statusText, "2/2")
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "a2")
        store.previousMatch(id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "u1")
        store.previousMatch(id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "a2", "baştan sona sarar")
        store.nextMatch(id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "u1", "sondan başa sarar")
        store.setSearchText("yok", for: id)
        XCTAssertEqual(store.session(for: id)?.search.statusText, "No results")
        XCTAssertNil(store.session(for: id)?.currentMatchID)
    }

    func testSearchNeedsAnOpenChat() {
        let (store, _) = makeStore([])
        store.openSearch(id)
        XCTAssertNil(store.session(for: id))
    }

    func testClosingSearchKeepsTheQueryAndClearsHighlights() async {
        let store = await followedStore([.snapshot([text("u1", .user, "hata")])])
        store.openSearch(id)
        store.setSearchText("hata", for: id)
        XCTAssertNotNil(store.session(for: id)?.highlightQuery)
        store.closeSearch(id)
        XCTAssertNil(store.session(for: id)?.highlightQuery)
        XCTAssertNil(store.session(for: id)?.currentMatchID)
        store.openSearch(id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "u1", "aynı sorguyla yeniden arar")
    }

    func testMatchBehindLoadEarlierWidensTheWindow() async {
        var records = [text("old", .user, "iğne")]
        records += (0..<TerminalChatStore.pageSize + 10).map { text("m\($0)", .assistant, "saman \($0)") }
        let store = await followedStore([.snapshot(records)])
        XCTAssertNotEqual(store.session(for: id)?.visibleEntries.first?.id, "old")
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        XCTAssertEqual(store.session(for: id)?.currentMatchID, "old")
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "old")
    }

    func testFocusRequestIsHandledOnce() async {
        let store = await followedStore([.snapshot([])])
        store.openSearch(id)
        XCTAssertEqual(store.session(for: id)?.search.isFocusRequested, true)
        store.didFocusSearchField(id)
        XCTAssertEqual(store.session(for: id)?.search.isFocusRequested, false)
        store.openSearch(id)
        XCTAssertEqual(store.session(for: id)?.search.isFocusRequested, true, "⌘F yeniden ister")
    }
}
