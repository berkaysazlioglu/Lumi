import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 159: geri/ileri gezinme geçmişi — terminal seçimi, route geçişi ve
/// sağ panel sekmesi tek geçmişte durak olur.
@MainActor
final class NavigationHistoryTests: XCTestCase {
    private var shared: SharedStores!
    private var history: NavigationHistory { shared.history }
    private var terminals: TerminalListStore { shared.terminals }
    private var navigation: NavigationStore { shared.navigation }

    private let remote = WorkspaceRoute.content(ContentRouteID("remote"))

    override func setUp() async throws {
        shared = SharedStores.make(
            config: FakeConfigService(), terminal: FakeTerminalService(), toastAutoDismissAfter: 60
        )
    }

    @discardableResult
    private func spawn(_ name: String, repo: String = "/r/alpha") -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: repo, createdAt: Date())
        terminals.apply(.spawned(meta))
        return meta
    }

    /// Kullanıcı eylemi: store'lara dokunur, sonra turun sonundaki kaydı işletir.
    private func act(_ body: () -> Void) {
        body()
        history.flush()
    }

    func testBackReturnsToLastTerminalAndForwardRedoes() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        act { terminals.focus(c.id) }
        act { terminals.focus(b.id) }

        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, c.id, "kart sırasındaki komşu değil, son bulunulan terminal")
        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, a.id)
        XCTAssertTrue(history.canGoForward)

        history.goForward()
        XCTAssertEqual(terminals.activeTerminalID, c.id)
        history.goForward()
        XCTAssertEqual(terminals.activeTerminalID, b.id)
        XCTAssertFalse(history.canGoForward)
        history.goForward()
        XCTAssertEqual(terminals.activeTerminalID, b.id, "uçta ileri no-op")
    }

    func testNewNavigationDropsForwardBranch() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        act { terminals.focus(b.id) }
        history.goBack()

        act { terminals.focus(c.id) }
        XCTAssertFalse(history.canGoForward)
        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, a.id)
    }

    func testRouteAndFocusInOneActionIsOneStop() {
        let a = spawn("a"), b = spawn("b", repo: "/r/beta"), b2 = spawn("b2", repo: "/r/beta")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        // Projects'ten ajan seçimi: route + odak aynı turda.
        act {
            navigation.openTab("/r/beta")
            terminals.focus(b2.id)
        }
        XCTAssertNotEqual(b.id, b2.id)

        history.goBack()
        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(terminals.activeTerminalID, a.id)
        history.goForward()
        XCTAssertEqual(navigation.activeRoute, .repo("/r/beta"))
        XCTAssertEqual(terminals.activeTerminalID, b2.id)
    }

    func testWalksTopLeftViewsAndRightPanelTabs() {
        let a = spawn("a")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        act { shared.layout.setProjectToolsTab(.sourceControl) }
        act { navigation.setRoute(.content(.allTerminals)) }
        act { navigation.setRoute(remote) }

        history.goBack()
        XCTAssertEqual(navigation.activeRoute, .content(.allTerminals))
        history.goBack()
        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(shared.layout.projectToolsTab, .sourceControl)
        history.goBack()
        XCTAssertEqual(shared.layout.projectToolsTab, .explorer)
        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))

        history.goForward()
        history.goForward()
        history.goForward()
        XCTAssertEqual(navigation.activeRoute, remote)
    }

    func testClosedTerminalStopIsSkippedAndDropped() {
        let a = spawn("a"), b = spawn("b"), c = spawn("c")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        act { terminals.focus(b.id) }
        act { terminals.focus(c.id) }
        terminals.apply(.exited(b.id, code: 0))
        history.flush()

        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, a.id, "kapanan b'nin durağı atlanır")
        XCTAssertFalse(history.entries.contains { $0.terminalID == b.id })
    }

    func testMinimizedTerminalComesBackWhenRevisited() {
        let a = spawn("a"), b = spawn("b")
        act { navigation.openTab("/r/alpha") }
        act { terminals.focus(a.id) }
        act { terminals.focus(b.id) }
        terminals.minimize(a.id)
        history.flush()

        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, a.id)
        XCTAssertFalse(terminals.isMinimized(a.id))
    }

    func testHistoryIsCapped() {
        let a = spawn("a"), b = spawn("b")
        act { navigation.openTab("/r/alpha") }
        for step in 0..<(NavigationHistory.capacity * 2) {
            act { terminals.focus(step.isMultiple(of: 2) ? a.id : b.id) }
        }
        XCTAssertEqual(history.entries.count, NavigationHistory.capacity)
        XCTAssertEqual(history.index, NavigationHistory.capacity - 1)
    }

    func testChangeIsRecordedAtEndOfTurnWithoutExplicitFlush() async {
        let a = spawn("a"), b = spawn("b")
        navigation.openTab("/r/alpha")
        terminals.focus(a.id)
        await Task.yield()
        terminals.focus(b.id)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))

        history.goBack()
        XCTAssertEqual(terminals.activeTerminalID, a.id)
    }
}
