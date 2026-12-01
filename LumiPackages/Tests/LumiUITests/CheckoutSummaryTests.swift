import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Daraltılmış "N agents" listesinin özeti en acil ajanı gösterir — karar
/// 160'tan beri liste kart sırasındadır ve ilk satır boşta olabilir.
@MainActor
final class CheckoutSummaryTests: XCTestCase {
    func testSummaryShowsMostUrgentAgentNotFirstCard() async throws {
        let fixture = await ShellContextFixture.make()
        defer { fixture.stop() }
        let shell = fixture.context
        let idle = try await fixture.spawnTerminal(named: "idle", in: "/p")
        let working = try await fixture.spawnTerminal(named: "working", in: "/p")
        fixture.terminalService.emit(.statusChanged(working.id, .working))
        let deadline = Date().addingTimeInterval(2)
        while shell.terminals.terminals.first(where: { $0.id == working.id })?.status != .working {
            if Date() > deadline { return XCTFail("status düşmedi") }
            try await Task.sleep(for: .milliseconds(5))
        }

        let models = AgentRow.Model.sorted(shell.terminals.terminals(in: "/p"), terminals: shell.terminals, byStatus: false)

        XCTAssertEqual(models.map(\.meta.id), [idle.id, working.id], "kart sırası")
        XCTAssertEqual(CheckoutRow.mostUrgent(models)?.meta.id, working.id)
        XCTAssertNil(CheckoutRow.mostUrgent([]))
    }
}
