import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Karar 160: Projects panelindeki ajan satırları varsayılan olarak checkout'un
/// kart sırasını izler; Settings ▸ Appearance ▸ `Sort Agents by Status` açıkken
/// duruma göre (dikkat → çalışan → biten) sıralanır.
@MainActor
final class AgentRowOrderTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    func testDefaultOrderFollowsCardOrderRegardlessOfStatus() async throws {
        let (first, second) = try await spawnIdleThenWorking()

        XCTAssertFalse(shell.settings.current.sidebarAgentsSortedByStatus, "varsayılan kapalı")
        XCTAssertEqual(order(byStatus: false), [first.id, second.id])

        shell.terminals.swap(first.id, second.id)
        XCTAssertEqual(order(byStatus: false), [second.id, first.id], "Edit modunun takası panele de iner")
    }

    func testByStatusPutsRunningAgentFirst() async throws {
        let (first, second) = try await spawnIdleThenWorking()

        XCTAssertEqual(order(byStatus: true), [second.id, first.id])
    }

    // MARK: - Yardımcılar

    private func spawnIdleThenWorking() async throws -> (TerminalMeta, TerminalMeta) {
        let first = try await fixture.spawnTerminal(named: "a", in: "/p")
        let second = try await fixture.spawnTerminal(named: "b", in: "/p")
        fixture.terminalService.emit(.statusChanged(second.id, .working))
        let deadline = Date().addingTimeInterval(2)
        while shell.terminals.terminals.first(where: { $0.id == second.id })?.status != .working {
            if Date() > deadline { XCTFail("status düşmedi"); break }
            try await Task.sleep(for: .milliseconds(5))
        }
        return (first, second)
    }

    private func order(byStatus: Bool) -> [TerminalID] {
        AgentRow.Model.sorted(shell.terminals.terminals(in: "/p"), terminals: shell.terminals, byStatus: byStatus)
            .map(\.meta.id)
    }
}
