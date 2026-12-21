import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 161: ⌃Tab değiştiricisi — MRU sırası, hızlı basışta önceki
/// terminal, basılı tutunca panel, ⌃ bırakılınca seçim.
@MainActor
final class TerminalSwitcherStoreTests: XCTestCase {
    private var shared: SharedStores!
    private var store: TerminalSwitcherStore!
    private var screens: FakeScreens!
    private var terminals: TerminalListStore { shared.terminals }

    private final class FakeScreens: TerminalScreenReading {
        var lines: [TerminalID: [String]] = [:]
        func screenLines(_ id: TerminalID) -> [String] { lines[id] ?? [] }
    }

    override func setUp() async throws {
        shared = SharedStores.make(
            config: FakeConfigService(), terminal: FakeTerminalService(), toastAutoDismissAfter: 60
        )
        screens = FakeScreens()
        store = TerminalSwitcherStore(
            recency: shared.recency, terminals: terminals, navigation: shared.navigation, screens: screens
        )
        shared.navigation.openTab("/r/alpha")
    }

    @discardableResult
    private func spawn(_ name: String, repo: String = "/r/alpha") -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: repo, createdAt: Date())
        terminals.apply(.spawned(meta))
        return meta
    }

    func testQuickPressReturnsToPreviousTerminal() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        terminals.focus(a.id)
        terminals.focus(c.id)
        terminals.focus(b.id)

        store.cycle(reverse: false)
        XCTAssertFalse(store.isVisible, "hızlı ⌃Tab panel göstermez")
        XCTAssertEqual(store.commit(), c.id, "kart sırası değil, en son kullanılan")
        XCTAssertFalse(store.isActive)
    }

    func testRepeatedTabAdvancesWrapsAndReveals() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        terminals.focus(a.id)
        terminals.focus(b.id)
        terminals.focus(c.id)

        store.cycle(reverse: false)
        XCTAssertEqual(store.candidates.map(\.id), [c.id, b.id, a.id])
        store.cycle(reverse: false)
        XCTAssertTrue(store.isVisible, "ikinci Tab paneli beklemeden açar")
        XCTAssertEqual(store.selectedID, a.id)
        store.cycle(reverse: false)
        XCTAssertEqual(store.selectedID, c.id, "sona gelince başa sarar")
        store.cycle(reverse: true)
        XCTAssertEqual(store.selectedID, a.id)
    }

    func testHoldingRevealsAfterDelay() async throws {
        let a = spawn("a"), b = spawn("b")
        terminals.focus(a.id)
        terminals.focus(b.id)

        store.cycle(reverse: false)
        XCTAssertFalse(store.isVisible)
        try await Task.sleep(for: TerminalSwitcherStore.revealDelay + .milliseconds(150))
        XCTAssertTrue(store.isVisible)
    }

    func testOnlyTerminalsUsedThisSessionAreListed() {
        // Açılışta geri gelen terminaller: listede yalnız odaklananlar olur.
        let a = spawn("a"), b = spawn("b"), c = spawn("c"), d = spawn("d")
        let recency = TerminalRecency()
        recency.note(a.id)
        let fresh = TerminalSwitcherStore(recency: recency, terminals: terminals, navigation: shared.navigation)

        fresh.cycle(reverse: false)
        XCTAssertEqual(fresh.candidates.map(\.id), [d.id, a.id], "aktif terminal + bu oturumda kullanılan")
        XCTAssertFalse(fresh.candidates.map(\.id).contains(b.id))
        XCTAssertFalse(fresh.candidates.map(\.id).contains(c.id))
    }

    func testSingleTerminalDoesNothing() {
        let a = spawn("a")
        terminals.focus(a.id)
        store.cycle(reverse: false)
        XCTAssertFalse(store.isActive)
        XCTAssertNil(store.commit())
    }

    func testClosedTerminalDropsOut() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        terminals.focus(a.id)
        terminals.focus(b.id)
        terminals.focus(c.id)
        terminals.apply(.exited(b.id, code: 0))

        store.cycle(reverse: false)
        XCTAssertFalse(store.candidates.map(\.id).contains(b.id))
    }

    func testCancelKeepsCurrentTerminal() {
        let a = spawn("a"), b = spawn("b")
        terminals.focus(a.id)
        terminals.focus(b.id)
        store.cycle(reverse: false)
        store.cancel()
        XCTAssertFalse(store.isActive)
        XCTAssertNil(store.commit())
    }

    func testOffTerminalSurfaceFirstTabReturnsToActiveTerminal() {
        let a = spawn("a"), b = spawn("b")
        terminals.focus(a.id)
        terminals.focus(b.id)
        shared.navigation.setRoute(.content(ContentRouteID("remote")))

        store.cycle(reverse: false)
        XCTAssertEqual(store.commit(), b.id, "Remote'tayken aktif terminal ekranda değildir")
    }

    func testPreviewIsScreenTail() {
        let a = spawn("a"), b = spawn("b")
        terminals.focus(a.id)
        terminals.focus(b.id)
        screens.lines[a.id] = (1 ... 40).map { "line \($0)" }

        store.cycle(reverse: false)
        let preview = store.candidates.first { $0.id == a.id }?.lines
        XCTAssertEqual(preview?.count, TerminalSwitcherStore.previewLineLimit)
        XCTAssertEqual(preview?.last, "line 40")
    }
}
