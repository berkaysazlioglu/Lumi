import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Arama açıkken pencere yalnız okurun isteğiyle taşınır: yeni satır, katlanan
/// tur ya da durum değişimi seçili eşleşmenin sayfasına geri atmaz.
@MainActor
final class TerminalChatSearchWindowTests: XCTestCase {
    private var terminals: TerminalListStore!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        terminals = TerminalListStore(service: FakeTerminalService(), toasts: ToastStore(autoDismissAfter: 60))
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date())
        terminals.apply(.spawned(meta))
        id = meta.id
        // Eşleşme en başta, sohbetin sonundan birkaç sayfa uzakta.
        var records = [text("old", .user, "iğne")]
        records += (0..<400).map { text("m\($0)", .assistant, "saman \($0)") }
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: [.snapshot(records)]), terminals: terminals, images: FakeTerminalChatImages()
        )
        store.toggle(id)
        await store.follow(id, .claude("sid", in: "/repo"))
    }

    private func text(_ id: String, _ role: TerminalTranscriptRecord.Role, _ text: String) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: nil, parts: [.text(text)])
    }

    private var session: TerminalChatStore.Session? { store.session(for: id) }

    /// Bulgunun senaryosu: eski eşleşmeye git, `Jump to latest` ile dibe dön,
    /// ajan yazmaya devam etsin.
    func testNewRowsDoNotPullTheWindowBackToTheSelectedMatch() {
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        XCTAssertEqual(session?.currentMatchID, "old")
        XCTAssertEqual(session?.window.followsTail, false, "yeni sorgu pencereyi eşleşmeye taşır")

        store.showLatest(id)
        XCTAssertEqual(session?.window.followsTail, true)

        store.apply(.append([text("n1", .assistant, "yeni satır")]), to: id)

        XCTAssertEqual(session?.window.followsTail, true, "pencere dipte kalır")
        XCTAssertEqual(session?.visibleEntries.last?.id, "n1")
        XCTAssertFalse(session?.visibleEntries.contains { $0.id == "old" } == true)
        XCTAssertEqual(session?.currentMatchID, "old", "seçim yerinde durur")
        XCTAssertEqual(session?.search.statusText, "1/1")
    }

    /// Durum değişimi ve yeniden projeksiyon da aynı yoldan geçer.
    func testStatusChangesDoNotMoveTheWindowEither() {
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        store.showLatest(id)
        let range = session?.window.range

        store.setWorking(true, for: id)
        store.setWorking(false, for: id)

        XCTAssertEqual(session?.window.range, range)
    }

    /// Okurun adımı pencereyi taşımaya devam eder.
    func testSteppingStillRevealsTheMatch() {
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        store.showLatest(id)
        XCTAssertFalse(session?.visibleEntries.contains { $0.id == "old" } == true)

        store.nextMatch(id)

        XCTAssertTrue(session?.visibleEntries.contains { $0.id == "old" } == true)
    }

    /// Arama açıkken ilk eşleşme sonradan gelir ama okur başka yerdedir: pencere
    /// oynamaz ve ekranda olmayan bir eşleşme "seçili" sayılmaz.
    func testAMatchArrivingOutsideTheWindowIsCountedButNotSelected() {
        store.openSearch(id)
        store.setSearchText("yok böyle bir şey", for: id)
        XCTAssertNil(session?.currentMatchID)
        store.reveal(entryID: "m5", in: id)
        let range = session?.window.range

        store.apply(.append([text("n1", .assistant, "yok böyle bir şey")]), to: id)

        XCTAssertEqual(session?.window.range, range)
        XCTAssertNil(session?.currentMatchID, "sayaç ekranda olmayan vurguyu göstermez")
        XCTAssertEqual(session?.search.statusText, "0/1")

        store.nextMatch(id)
        XCTAssertEqual(session?.currentMatchID, "n1", "okurun adımı eşleşmeye götürür")
        XCTAssertEqual(session?.search.statusText, "1/1")
    }

    func testAMatchArrivingInsideTheWindowIsSelected() {
        store.openSearch(id)
        store.setSearchText("yok böyle bir şey", for: id)

        store.apply(.append([text("n1", .assistant, "yok böyle bir şey")]), to: id)

        XCTAssertEqual(session?.currentMatchID, "n1")
        XCTAssertEqual(session?.search.statusText, "1/1")
    }

    /// Seçili eşleşmenin satırı kaybolursa (geri sarma) sayaç, ekranda olmayan en
    /// yeni eşleşmeyi seçili göstermez.
    func testLosingTheSelectedRowDoesNotSelectAMatchOutsideTheWindow() async {
        store.apply(.append([text("late", .user, "iğne yine")]), to: id)
        store.openSearch(id)
        store.setSearchText("iğne", for: id)
        XCTAssertEqual(session?.currentMatchID, "late")
        XCTAssertEqual(session?.search.statusText, "2/2")

        // Konuşma `late`'ten öncesine sarıldı: seçili satır düştü, kalan eşleşme en başta.
        await store.dropEntries(from: "late", in: id)

        XCTAssertEqual(session?.search.matchIndices.count, 1)
        XCTAssertFalse(session?.visibleEntries.contains { $0.id == "old" } == true)
        XCTAssertNil(session?.currentMatchID)
        XCTAssertEqual(session?.search.statusText, "0/1")
    }
}
