import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import Observation
import XCTest
@testable import LumiUI

/// Karar 207: görünümlerin gövdelerinde okuduğu ifadeler yalnız kendi
/// terminallerinin değişimiyle uyanır. Eskiden herhangi bir terminalin durum
/// değişimi ya da bir karta tıklamak bütün kartları ve Projects panelindeki
/// bütün checkout / ajan satırlarını yeniden hesaplatıyordu.
@MainActor
final class TerminalViewObservationTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private final class Flag: @unchecked Sendable {
        var didFire = false
    }

    private func fires(reading read: () -> Void, when change: () async throws -> Void) async rethrows -> Bool {
        let flag = Flag()
        withObservationTracking { read() } onChange: { flag.didFire = true }
        try await change()
        return flag.didFire
    }

    /// Durum olayı store'a yansıyana kadar bekler.
    private func setStatus(_ status: TerminalStatus, of id: TerminalID) async throws {
        fixture.terminalService.emit(.statusChanged(id, status))
        let deadline = Date().addingTimeInterval(2)
        while shell.terminals.terminals.first(where: { $0.id == id })?.status != status {
            if Date() > deadline { return XCTFail("status düşmedi") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func checkoutRowModels(_ path: String) -> [AgentRow.Model] {
        AgentRow.Model.sorted(shell.terminals.terminals(in: path), terminals: shell.terminals, byStatus: false)
    }

    func testCheckoutRowWakesOnlyForItsOwnTerminals() async throws {
        let own = try await fixture.spawnTerminal(named: "own", in: "/p")
        let other = try await fixture.spawnTerminal(named: "other", in: "/q")

        let otherChanged = try await fires(reading: { _ = self.checkoutRowModels("/p") }) {
            try await self.setStatus(.working, of: other.id)
        }
        XCTAssertFalse(otherChanged, "başka checkout'un terminali")

        let ownChanged = try await fires(reading: { _ = self.checkoutRowModels("/p") }) {
            try await self.setStatus(.working, of: own.id)
        }
        XCTAssertTrue(ownChanged, "kendi terminali")
    }

    /// Başka checkout'ta bir karta tıklamak bu checkout'un satırını uyandırmaz.
    func testCheckoutRowIgnoresFocusChangesElsewhere() async throws {
        _ = try await fixture.spawnTerminal(named: "own", in: "/p")
        let first = try await fixture.spawnTerminal(named: "a", in: "/q")
        let second = try await fixture.spawnTerminal(named: "b", in: "/q")
        shell.terminals.focus(first.id)

        let fired = await fires(reading: { _ = self.checkoutRowModels("/p") }) {
            self.shell.terminals.focus(second.id)
        }
        XCTAssertFalse(fired)
    }

    /// Route'un ve grid'in okuduğu yapı: durum ve seçim değişimiyle uyanmaz.
    func testRouteStructureIgnoresStatusAndFocus() async throws {
        let first = try await fixture.spawnTerminal(named: "a", in: "/p")
        let second = try await fixture.spawnTerminal(named: "b", in: "/p")
        shell.terminals.focus(first.id)
        let readRoute = {
            _ = self.shell.terminals.visibleIDs(in: .all)
            _ = self.shell.terminals.hasMinimized(in: .all)
            _ = self.shell.terminals.checkoutPaths
            _ = self.shell.terminalProjectColors
        }

        let statusFired = try await fires(reading: readRoute) { try await self.setStatus(.working, of: first.id) }
        XCTAssertFalse(statusFired, "durum değişimi route'u uyandırmaz")
        let focusFired = await fires(reading: readRoute) { self.shell.terminals.focus(second.id) }
        XCTAssertFalse(focusFired, "kart seçimi route'u uyandırmaz")

        let spawnFired = try await fires(reading: readRoute) { _ = try await self.fixture.spawnTerminal(named: "c", in: "/p") }
        XCTAssertTrue(spawnFired, "yeni terminal yapıdır")
    }

    /// Kartın okuduğu hücre: yalnız kendi terminali.
    func testCardCellWakesOnlyForItsOwnTerminal() async throws {
        let first = try await fixture.spawnTerminal(named: "a", in: "/p")
        let second = try await fixture.spawnTerminal(named: "b", in: "/p")
        let readCard = {
            let cell = self.shell.terminals.cell(for: first.id)
            _ = cell?.meta
            _ = cell?.isActive
            _ = cell?.needsAttention
            _ = cell?.isStalled
        }

        let siblingFired = try await fires(reading: readCard) { try await self.setStatus(.working, of: second.id) }
        XCTAssertFalse(siblingFired)
        let ownFired = try await fires(reading: readCard) { try await self.setStatus(.working, of: first.id) }
        XCTAssertTrue(ownFired)
    }

    /// `Other` grubu: proje terminalinin değişimi serbest terminalleri uyandırmaz.
    func testLooseGroupsIgnoreProjectTerminals() async throws {
        let owned = try await fixture.spawnTerminal(named: "a", in: "/p")
        let fired = try await fires(reading: { _ = self.shell.looseTerminalGroups }) {
            try await self.setStatus(.working, of: owned.id)
        }
        XCTAssertEqual(fired, shell.looseTerminalGroups.contains { $0.terminals.contains { $0.id == owned.id } },
                       "yalnız kendi içerdiği terminalin değişimiyle uyanır")
    }
}
