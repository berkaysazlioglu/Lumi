import Foundation
import LumiKit
@testable import LumiState
import LumiTestSupport
import XCTest
@testable import LumiAppCore

/// İndeksli ve sıralı terminal kısayolları (⌘/⌃1–9, ⇧⌘←/→) hedefe
/// `TerminalNavigator` ile gider: maximize modunda solo kart da hedefe döner
/// (karar 82). Eskiden yalnız `activeTerminalID` değişiyordu — ekranda eski kart
/// kalıyor, ⌘W çipteki görünmeyen terminali kapatıyordu.
@MainActor
final class AppMenuTerminalNavigationTests: XCTestCase {
    private static let repo = "/r/alpha"

    private var dispatcher: MenuActionDispatcher!
    private var shared: SharedStores!
    private var terminalService: FakeTerminalService!
    private var ids: [TerminalID] = []

    override func setUp() async throws {
        terminalService = FakeTerminalService()
        shared = SharedStores.make(
            config: FakeConfigService(), terminal: terminalService,
            viewProvider: FakeTerminalViewProvider(), toastAutoDismissAfter: 60
        )
        dispatcher = MenuActionDispatcher()
        AppMenuCommands.register(
            in: dispatcher, shared: shared, openSettings: {}, openAbout: {}, checkForUpdates: {},
            closeActiveProject: {}, spawnTerminal: { _, _ in }
        )
        shared.navigation.openTab(Self.repo)
        ids = (0..<3).map { index in
            let meta = TerminalMeta(id: TerminalID(), name: "t\(index)", repoPath: Self.repo, createdAt: Date())
            shared.terminals.apply(.spawned(meta))
            return meta.id
        }
    }

    private var scope: TerminalScope { .repo(Self.repo) }

    // MARK: - Maximize modu

    func testIndexShortcutSwitchesTheMaximizedCard() {
        XCTAssertTrue(shared.layout.maximize(ids[0], in: scope))

        dispatcher.perform(.focusTerminalAtIndex, index: 3)

        XCTAssertEqual(shared.terminals.activeTerminalID, ids[2])
        XCTAssertEqual(shared.layout.maximizedTerminal(in: scope), ids[2], "ekrandaki solo kart da hedefe döner")
    }

    func testNextAndPreviousSwitchTheMaximizedCard() {
        XCTAssertTrue(shared.layout.maximize(ids[0], in: scope))

        dispatcher.perform(.focusNextTerminal)
        XCTAssertEqual(shared.layout.maximizedTerminal(in: scope), ids[1])
        XCTAssertEqual(shared.terminals.activeTerminalID, ids[1])

        dispatcher.perform(.focusPreviousTerminal)
        dispatcher.perform(.focusPreviousTerminal)
        XCTAssertEqual(shared.layout.maximizedTerminal(in: scope), ids[2], "uçta sarar")
        XCTAssertEqual(shared.terminals.activeTerminalID, ids[2])
    }

    /// Bulgunun sonucu: ⌘W ekranda görünen kartı kapatır.
    func testCloseTerminalClosesTheCardOnScreenAfterAnIndexShortcut() {
        XCTAssertTrue(shared.layout.maximize(ids[0], in: scope))
        dispatcher.perform(.focusTerminalAtIndex, index: 2)

        dispatcher.perform(.closeTerminal)

        XCTAssertEqual(terminalService.killedIDs, [ids[1]])
        XCTAssertEqual(shared.layout.maximizedTerminal(in: scope), ids[1])
    }

    // MARK: - Grid modu

    /// Grid modunda kısayol yüzeyi kendiliğinden maximize etmez.
    func testShortcutsOnlyMoveTheSelectionInGridMode() {
        dispatcher.perform(.focusTerminalAtIndex, index: 1)
        XCTAssertEqual(shared.terminals.activeTerminalID, ids[0])
        XCTAssertNil(shared.layout.maximizedTerminal(in: scope))

        dispatcher.perform(.focusNextTerminal)
        XCTAssertEqual(shared.terminals.activeTerminalID, ids[1])
        XCTAssertNil(shared.layout.maximizedTerminal(in: scope))
    }

    func testIndexBeyondTheVisibleCardsDoesNothing() {
        XCTAssertTrue(shared.layout.maximize(ids[0], in: scope))

        dispatcher.perform(.focusTerminalAtIndex, index: 9)

        XCTAssertEqual(shared.terminals.activeTerminalID, ids[0])
        XCTAssertEqual(shared.layout.maximizedTerminal(in: scope), ids[0])
    }

    /// Minimize edilmiş terminal indeks sırasında yoktur.
    func testMinimizedTerminalsAreSkipped() {
        shared.terminals.minimize(ids[1])

        dispatcher.perform(.focusTerminalAtIndex, index: 2)

        XCTAssertEqual(shared.terminals.activeTerminalID, ids[2])
        XCTAssertTrue(shared.terminals.isMinimized(ids[1]))
    }
}
