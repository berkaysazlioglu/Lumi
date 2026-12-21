import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Bir terminale gitmenin tek kural seti (`TerminalNavigator`): Projects ajan
/// satırı (`goToAgent`) ile ⌃Tab / toast / bildirim tıklaması (`reveal`).
@MainActor
final class TerminalNavigatorTests: XCTestCase {
    private var shared: SharedStores!

    private var navigation: NavigationStore { shared.navigation }
    private var terminals: TerminalListStore { shared.terminals }
    private var navigator: TerminalNavigator { shared.terminalNavigator }

    override func setUp() async throws {
        shared = SharedStores.make(config: FakeConfigService(), terminal: FakeTerminalService(), toastAutoDismissAfter: 60)
        navigation.projectOrder = { ["/r/alpha", "/r/beta"] }
    }

    @discardableResult
    private func spawn(_ name: String, repo: String) -> TerminalMeta {
        let meta = WorkspaceFixtures.meta(name, repo: repo)
        terminals.apply(.spawned(meta))
        return meta
    }

    // MARK: - reveal (⌃Tab, toast, bildirim)

    /// Toast'a tıklamak eskiden yalnız odak veriyordu: başka checkout'taki kart
    /// ekrana gelmiyordu.
    func testRevealGoesToTheTerminalsCheckoutFromAnotherRepo() {
        let beta = spawn("b", repo: "/r/beta")
        let alpha = spawn("a", repo: "/r/alpha")
        navigation.openTab("/r/alpha")
        terminals.focus(alpha.id)

        navigator.reveal(beta.id)

        XCTAssertEqual(navigation.activeRoute, .repo("/r/beta"))
        XCTAssertEqual(terminals.activeTerminalID, beta.id)
    }

    func testRevealLeavesRemoteForTheTerminalsSurface() {
        let alpha = spawn("a", repo: "/r/alpha")
        navigation.setRoute(.content(ContentRouteID("remote")))

        navigator.reveal(alpha.id)

        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(terminals.activeTerminalID, alpha.id)
    }

    func testRevealStaysOnAllTerminalsWhenTheCardIsThere() {
        let alpha = spawn("a", repo: "/r/alpha")
        let beta = spawn("b", repo: "/r/beta")
        navigation.setRoute(.content(.allTerminals))
        terminals.focus(alpha.id)

        navigator.reveal(beta.id)

        XCTAssertEqual(navigation.activeRoute, .content(.allTerminals), "yüzey değişmez")
        XCTAssertEqual(terminals.activeTerminalID, beta.id)
    }

    func testRevealRestoresAMinimizedTerminal() {
        let first = spawn("a1", repo: "/r/alpha")
        let second = spawn("a2", repo: "/r/alpha")
        navigation.openTab("/r/alpha")
        terminals.minimize(second.id)
        terminals.focus(first.id)

        navigator.reveal(second.id)

        XCTAssertFalse(terminals.isMinimized(second.id))
        XCTAssertEqual(terminals.activeTerminalID, second.id)
    }

    /// Karar 82: yüzey maximize modundaysa solo kart hedefe döner.
    func testRevealSwitchesTheMaximizedCard() {
        let first = spawn("a1", repo: "/r/alpha")
        let second = spawn("a2", repo: "/r/alpha")
        navigation.openTab("/r/alpha")
        shared.layout.maximize(first.id, in: .repo("/r/alpha"))

        navigator.reveal(second.id)

        XCTAssertEqual(shared.layout.maximizedTerminal(in: .repo("/r/alpha")), second.id)
    }

    func testRevealIgnoresAClosedTerminal() {
        navigation.openTab("/r/alpha")

        navigator.reveal(TerminalID())

        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))
        XCTAssertNil(terminals.activeTerminalID)
    }

    // MARK: - goToAgent (Projects ajan satırı)

    /// Karar 103: All Terminals'tayken checkout terminali seçmek o repo'ya geçer.
    func testGoToAgentFromAllTerminalsOpensTheCheckout() {
        let alpha = spawn("a", repo: "/r/alpha")
        navigation.setRoute(.content(.allTerminals))

        navigator.goToAgent(alpha)

        XCTAssertEqual(navigation.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(terminals.activeTerminalID, alpha.id)
    }

    /// Karar 108: serbest terminal repo tab'ı açmaz.
    func testGoToAgentBringsALooseTerminalToAllTerminals() {
        let home = spawn("home", repo: "/Users/me")
        navigation.openTab("/r/alpha")

        navigator.goToAgent(home)

        XCTAssertEqual(navigation.activeRoute, .content(.allTerminals))
        XCTAssertFalse(navigation.openTabs.contains("/Users/me"))
        XCTAssertEqual(terminals.activeTerminalID, home.id)
    }

    /// Karar 135: açık Custom View'ın üyesi view'dan çıkmadan öne gelir.
    func testGoToAgentKeepsAnOpenCustomView() {
        let alpha = spawn("a", repo: "/r/alpha")
        let beta = spawn("b", repo: "/r/beta")
        let view = terminals.createCustomView(with: alpha.id)!
        terminals.addToCustomView(beta.id, view)
        navigation.setRoute(.content(.customView(view)))

        navigator.goToAgent(beta)

        XCTAssertEqual(navigation.activeRoute, .content(.customView(view)))
        XCTAssertEqual(terminals.activeTerminalID, beta.id)
    }
}
