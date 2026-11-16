import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Karar 158: proje sağ tık ▸ `Close All Sessions` — projenin bütün
/// checkout'larındaki terminaller onayla kapanır, başka projeler dokunulmaz.
@MainActor
final class CloseProjectSessionsTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    private let project = Repo(name: "Game", path: "/p", isGitRepo: true, source: .projectsRoot)
    private let workspace = ProjectWorkspace(
        projectPath: "/p", path: "/w/review", name: "Review", branch: "review", scm: .git
    )

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
        let record = workspace
        try await fixture.config.updateConfig { $0.workspaces = [record] }
        await shell.workspaces.load()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    func testRequestAsksBeforeClosingAndCountsEveryCheckoutIncludingMinimized() async throws {
        let root = try await fixture.spawnTerminal(named: "a", in: project.path)
        _ = try await fixture.spawnTerminal(named: "b", in: workspace.path)
        _ = try await fixture.spawnTerminal(named: "c", in: "/other")
        shell.terminals.minimize(root.id)

        shell.requestCloseProjectSessions(project)

        XCTAssertEqual(
            shell.dialogs.closeProjectSessionsDialog,
            CloseProjectSessionsDialogState(target: .project("/p"), name: "Game", sessionCount: 2)
        )
        XCTAssertTrue(shell.dialogs.isInputBlockingOverlayOpen)
        XCTAssertTrue(fixture.terminalService.killedIDs.isEmpty, "onaydan önce hiçbir şey kapanmaz")

        shell.cancelCloseProjectSessions()
        XCTAssertEqual(shell.dialogs.active, .none)
        XCTAssertTrue(fixture.terminalService.killedIDs.isEmpty)
    }

    func testConfirmKillsOnlyThisProjectsTerminals() async throws {
        let root = try await fixture.spawnTerminal(named: "a", in: project.path)
        let review = try await fixture.spawnTerminal(named: "b", in: workspace.path)
        let other = try await fixture.spawnTerminal(named: "c", in: "/other")

        shell.requestCloseProjectSessions(project)
        shell.confirmCloseProjectSessions()

        XCTAssertEqual(shell.dialogs.active, .none)
        XCTAssertEqual(Set(fixture.terminalService.killedIDs), [root.id, review.id])
        XCTAssertFalse(fixture.terminalService.killedIDs.contains(other.id))
    }

    func testCheckoutRequestClosesOnlyThatCheckout() async throws {
        let root = try await fixture.spawnTerminal(named: "a", in: project.path)
        let review = try await fixture.spawnTerminal(named: "b", in: workspace.path)

        shell.requestCloseCheckoutSessions(path: workspace.path, name: "Review")
        XCTAssertEqual(
            shell.dialogs.closeProjectSessionsDialog,
            CloseProjectSessionsDialogState(target: .checkout("/w/review"), name: "Review", sessionCount: 1)
        )
        shell.confirmCloseProjectSessions()

        XCTAssertEqual(fixture.terminalService.killedIDs, [review.id])
        XCTAssertFalse(fixture.terminalService.killedIDs.contains(root.id))

        shell.requestCloseCheckoutSessions(path: "/w/empty", name: "Empty")
        XCTAssertEqual(shell.dialogs.active, .none, "terminali olmayan checkout sormaz")
    }

    func testProjectWithoutTerminalsDoesNotAskAndMenuItemIsDisabled() throws {
        shell.requestCloseProjectSessions(project)
        XCTAssertEqual(shell.dialogs.active, .none)

        let items = ProjectsPanel.projectMenuItems(project, shell: shell, isOperationRunning: false)
        let isEnabled = items.compactMap { item -> Bool? in
            guard case .action("Close All Sessions", _, _, let enabled, _) = item else { return nil }
            return enabled
        }
        XCTAssertEqual(isEnabled, [false])
    }

    func testMessageNamesProjectAndCount() {
        let one = CloseProjectSessionsDialogState(target: .project("/p"), name: "Game", sessionCount: 1)
        XCTAssertTrue(CloseProjectSessionsDialogOverlay.message(one).hasPrefix("Closes 1 terminal in “Game”"))
        let many = CloseProjectSessionsDialogState(target: .project("/p"), name: "Game", sessionCount: 3)
        XCTAssertTrue(CloseProjectSessionsDialogOverlay.message(many).hasPrefix("Closes 3 terminals"))
        let checkout = CloseProjectSessionsDialogState(target: .checkout("/w"), name: "Review", sessionCount: 2)
        XCTAssertTrue(CloseProjectSessionsDialogOverlay.message(checkout).hasPrefix("Closes 2 terminals in “Review”, including"))
    }
}
