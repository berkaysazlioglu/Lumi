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
        XCTAssertNil(store.transcripts[id], "okunan transkript de bırakılır")
        XCTAssertEqual(store.session(for: id)?.isLoaded, false)
    }

    /// Karar 207: kısa satırlarda sayfa satır üst sınırına (`maximumPageEntries`) dayanır.
    func testOnlyTheLastPageIsVisibleUntilLoadEarlier() async {
        let page = TerminalChatWindow.maximumPageEntries
        let count = page + 50
        let records = (0..<count).map { text("m\($0)", .user, "mesaj \($0)") }
        let store = await followedStore([.snapshot(records)])
        XCTAssertEqual(store.session(for: id)?.visibleEntries.count, page)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "m50")
        XCTAssertEqual(store.session(for: id)?.hiddenCount, 50)
        XCTAssertEqual(store.session(for: id)?.laterCount, 0)
        store.loadEarlier(id)
        XCTAssertEqual(store.session(for: id)?.hiddenCount, 0)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.count, count)
    }

    // MARK: - Kaldığı yerden sürdürme (karar 207)

    private func update(
        _ event: TerminalChatTranscriptEvent, offset: UInt64, lines: Int
    ) -> TerminalChatTranscriptUpdate {
        TerminalChatTranscriptUpdate(event: event, cursor: TerminalChatTranscriptCursor(offset: offset, lineIndex: lines))
    }

    private func resumableStore(_ scripts: [[TerminalChatTranscriptUpdate]]) -> (TerminalChatStore, FakeResumableTerminalChatSource) {
        let source = FakeResumableTerminalChatSource(scripts: scripts)
        let store = TerminalChatStore(source: source, terminals: terminals, images: FakeTerminalChatImages())
        store.toggle(id)
        return (store, source)
    }

    /// Görünüm yeniden kurulunca (grid ⇄ maximize) takip yeniden başlar: satırlar
    /// yerinde durur ve dosya kalınan yerden istenir.
    func testRefollowingTheSameTranscriptResumesFromTheCursor() async {
        let (store, source) = resumableStore([
            [update(.snapshot([text("u1", .user, "selam"), text("a1", .assistant, "merhaba")]), offset: 120, lines: 2)],
            [update(.append([text("a2", .assistant, "devam")]), offset: 180, lines: 3)],
        ])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1", "a1"])
        let cache = store.documents(for: id)

        await store.follow(id, sessionID: "sid", repoPath: "/repo")

        XCTAssertEqual(source.requests.map(\.cursor), [nil, TerminalChatTranscriptCursor(offset: 120, lineIndex: 2)])
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1", "a1", "a2"], "önceki satırlar korunur")
        XCTAssertEqual(store.session(for: id)?.isLoaded, true)
        XCTAssertTrue(store.documents(for: id) === cache, "markdown önbelleği görünümle birlikte ölmez")
        XCTAssertEqual(store.transcripts[id]?.cursor, TerminalChatTranscriptCursor(offset: 180, lineIndex: 3))
    }

    /// Sürdürülen takipte hiçbir şey gelmese de eldeki satırlar görünür kalır
    /// (yükleniyor göstergesine dönülmez).
    func testResumedFollowWithNoNewLinesKeepsTheLoadedRows() async {
        let (store, _) = resumableStore([
            [update(.snapshot([text("u1", .user, "selam")]), offset: 60, lines: 1)],
            [],
        ])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1"])
        XCTAssertEqual(store.session(for: id)?.isLoaded, true)
    }

    /// `/clear` yeni oturum kimliği getirir: baştan okunur, eski satırlar gider.
    func testFollowingAnotherSessionStartsOver() async {
        let (store, source) = resumableStore([
            [update(.snapshot([text("u1", .user, "eski")]), offset: 60, lines: 1)],
            [update(.snapshot([text("n1", .user, "yeni")]), offset: 40, lines: 1)],
        ])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        await store.follow(id, sessionID: "other", repoPath: "/repo")
        XCTAssertEqual(source.requests.map(\.cursor), [nil, nil])
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["n1"])
        XCTAssertEqual(store.session(for: id)?.followedSessionID, "other")
    }

    /// Dosya kısaldıysa kaynak yeniden anlık görüntü yollar: satırlar onunla değişir.
    func testSnapshotDuringAResumeReplacesTheRows() async {
        let (store, _) = resumableStore([
            [update(.snapshot([text("u1", .user, "a"), text("a1", .assistant, "b")]), offset: 100, lines: 2)],
            [update(.snapshot([text("x1", .user, "yeniden yazıldı")]), offset: 30, lines: 1)],
        ])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["x1"])
    }

    /// Yer bildirmeyen kaynakta (eski sözleşme) her takip baştan okur.
    func testSourceWithoutCursorsRestartsEachFollow() async {
        let (store, source) = makeStore([.snapshot([text("u1", .user, "selam")])])
        store.toggle(id)
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(source.requested.count, 2)
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1"])
    }

    /// Aynı kayıt iki kez gelirse (sürdürme sınırı) satır çoğalmaz.
    func testReplayedRecordsAreNotDuplicated() async {
        let (store, _) = resumableStore([
            [update(.snapshot([text("u1", .user, "selam")]), offset: 60, lines: 1)],
            [update(.append([text("u1", .user, "selam"), text("a1", .assistant, "merhaba")]), offset: 130, lines: 2)],
        ])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u1", "a1"])
    }

    func testClosingTheChatDropsTheDocumentCache() async {
        let (store, _) = resumableStore([[update(.snapshot([text("u1", .user, "selam")]), offset: 60, lines: 1)]])
        await store.follow(id, sessionID: "sid", repoPath: "/repo")
        let cache = store.documents(for: id)
        store.toggle(id)
        store.toggle(id)
        XCTAssertFalse(store.documents(for: id) === cache)
    }

    // MARK: - Çizilen aralık (karar 207)

    private func long(_ id: String, characters: Int) -> TerminalTranscriptRecord {
        text(id, .assistant, String(repeating: "x", count: characters))
    }

    /// Uzun mesajlarda sayfa ağırlıkla sınırlanır: 200 satırın hepsi kurulmaz.
    func testHeavyMessagesShrinkThePage() async {
        let records = (0..<50).map { long("m\($0)", characters: 10_000) }
        let store = await followedStore([.snapshot(records)])
        let visible = store.session(for: id)?.visibleEntries.count ?? 0
        XCTAssertGreaterThanOrEqual(visible, TerminalChatWindow.minimumPageEntries)
        XCTAssertLessThanOrEqual(visible, 4, "30k bütçeye 10k'lık en çok üç-dört mesaj sığar")
        XCTAssertEqual(store.session(for: id)?.visibleEntries.last?.id, "m49")
    }

    /// Yeni satır gelince pencerenin başı yerinde kalır, sonu uzar.
    func testAppendExtendsTheTailWindowWithoutMovingItsStart() async {
        let records = (0..<120).map { text("m\($0)", .user, "mesaj \($0)") }
        let store = await followedStore([.snapshot(records)])
        let first = store.session(for: id)?.visibleEntries.first?.id
        store.setPinnedToBottom(false, for: id)

        store.apply(.append([text("n1", .assistant, "yeni"), text("n2", .assistant, "yeni 2")]), to: id)

        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, first)
        XCTAssertEqual(store.session(for: id)?.visibleEntries.last?.id, "n2")
        XCTAssertEqual(store.session(for: id)?.laterCount, 0)
    }

    /// Dipteyken pencere sınırsız büyümez; yukarıdayken okunan yer kırpılmaz.
    func testTailWindowIsTrimmedOnlyWhilePinnedToTheBottom() async {
        let store = await followedStore([.snapshot([long("m0", characters: 5_000)])])
        store.setPinnedToBottom(false, for: id)
        for index in 1...40 { store.apply(.append([long("m\(index)", characters: 5_000)]), to: id) }
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "m0", "yukarıdayken kırpılmaz")
        XCTAssertEqual(store.session(for: id)?.visibleEntries.count, 41)

        store.setPinnedToBottom(true, for: id)
        store.apply(.append([long("m41", characters: 5_000)]), to: id)
        let session = store.session(for: id)
        XCTAssertEqual(session?.visibleEntries.last?.id, "m41")
        XCTAssertLessThan(session?.visibleEntries.count ?? 99, 10, "dipteyken son sayfaya kırpılır")
        XCTAssertLessThanOrEqual(
            TerminalChatWindow.weight(of: session?.visibleEntries ?? []), TerminalChatWindow.pageBudget + 6_000
        )
    }

    /// Uzak bir satıra gidilince pencere oraya atlar; sohbetin devamı `laterCount`'tur
    /// ve yeni gelen satırlar pencereyi oynatmaz.
    func testRevealingAFarRowDetachesTheWindowUntilShowLatest() async {
        let records = (0..<400).map { text("m\($0)", .user, "mesaj \($0)") }
        let store = await followedStore([.snapshot(records)])

        store.reveal(entryID: "m20", in: id)
        var session = store.session(for: id)
        XCTAssertTrue(session?.visibleEntries.contains { $0.id == "m20" } == true)
        XCTAssertEqual(session?.window.followsTail, false)
        XCTAssertGreaterThan(session?.laterCount ?? 0, 300)
        XCTAssertLessThanOrEqual(session?.visibleEntries.count ?? 999, TerminalChatWindow.maximumPageEntries)
        let range = session?.window.range

        store.apply(.append([text("n1", .assistant, "yeni")]), to: id)
        session = store.session(for: id)
        XCTAssertEqual(session?.window.range, range, "ayrık pencere yeni satırla kaymaz")
        XCTAssertFalse(session?.visibleEntries.contains { $0.id == "n1" } == true)

        store.showLatest(id)
        session = store.session(for: id)
        XCTAssertEqual(session?.window.followsTail, true)
        XCTAssertEqual(session?.visibleEntries.last?.id, "n1")
        XCTAssertEqual(session?.laterCount, 0)
    }

    /// Ayrık pencere sayfa sayfa aşağı açılır; sona varınca yeniden kuyruğu izler.
    func testLoadLaterWalksBackToTheTail() async {
        let records = (0..<200).map { text("m\($0)", .user, "mesaj \($0)") }
        let store = await followedStore([.snapshot(records)])
        store.reveal(entryID: "m5", in: id)
        XCTAssertEqual(store.session(for: id)?.window.followsTail, false)

        var steps = 0
        while (store.session(for: id)?.laterCount ?? 0) > 0, steps < 10 {
            store.loadLater(id)
            steps += 1
        }
        XCTAssertEqual(store.session(for: id)?.laterCount, 0)
        XCTAssertEqual(store.session(for: id)?.window.followsTail, true)
        XCTAssertGreaterThan(steps, 1, "sayfa sayfa")
        XCTAssertTrue(store.session(for: id)?.visibleEntries.contains { $0.id == "m5" } == true, "üst uç yerinde")
    }

    /// Karar 210: kaydırdıkça eskiler gelir, uzaktaki yeni satırlar bırakılır;
    /// aşağı dönünce pencere yeniden sohbetin sonunu izler.
    func testScrollingWalksTheChatInABoundedWindow() async throws {
        let records = (0..<200).map { long("m\($0)", characters: 3_000) }
        let store = await followedStore([.snapshot(records)])
        let limit = TerminalChatWindow.trimBudget + TerminalChatWindow.stepBudget

        var steps = 0
        while let session = store.session(for: id), session.hiddenCount > 0, steps < 300 {
            // Ekranda pencerenin ilk satırları duruyor.
            let visible = try XCTUnwrap(session.visibleEntries.dropFirst(2).first?.id)
            store.scrollEarlier(id, keepingThrough: visible)
            let next = try XCTUnwrap(store.session(for: id))
            XCTAssertLessThan(next.hiddenCount, session.hiddenCount)
            XCTAssertTrue(next.visibleEntries.contains { $0.id == visible }, "ekrandaki satır bırakılmaz")
            XCTAssertLessThanOrEqual(TerminalChatWindow.weight(of: next.visibleEntries), limit)
            steps += 1
        }
        XCTAssertEqual(store.session(for: id)?.visibleEntries.first?.id, "m0")
        XCTAssertEqual(store.session(for: id)?.window.followsTail, false)

        store.apply(.append([text("n1", .assistant, "yeni")]), to: id)
        XCTAssertFalse(store.session(for: id)?.visibleEntries.contains { $0.id == "n1" } == true)

        steps = 0
        while let session = store.session(for: id), session.laterCount > 0, steps < 300 {
            let visible = try XCTUnwrap(session.visibleEntries.dropLast(2).last?.id)
            store.scrollLater(id, keepingFrom: visible)
            let next = try XCTUnwrap(store.session(for: id))
            XCTAssertTrue(next.visibleEntries.contains { $0.id == visible })
            XCTAssertLessThanOrEqual(TerminalChatWindow.weight(of: next.visibleEntries), limit)
            steps += 1
        }
        XCTAssertEqual(store.session(for: id)?.visibleEntries.last?.id, "n1")
        XCTAssertEqual(store.session(for: id)?.window.followsTail, true)
    }

    /// Hangi satırın görüldüğü bilinmiyorsa hiçbir satır bırakılmaz.
    func testScrollingWithoutAKnownRowOnlyAdds() async {
        let store = await followedStore([.snapshot((0..<60).map { long("m\($0)", characters: 10_000) })])
        for _ in 0..<20 { store.scrollEarlier(id, keepingThrough: nil) }
        XCTAssertEqual(store.session(for: id)?.laterCount, 0)
        XCTAssertGreaterThan(
            TerminalChatWindow.weight(of: store.session(for: id)?.visibleEntries ?? []), TerminalChatWindow.trimBudget
        )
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
        records += (0..<TerminalChatWindow.maximumPageEntries + 10).map { text("m\($0)", .assistant, "saman \($0)") }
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
