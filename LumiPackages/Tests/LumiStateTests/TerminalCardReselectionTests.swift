import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Zaten seçili karta basış da "görüldü" sayılır. Basış `.viewFocused` olarak
/// gelir; store odağı servise YENİDEN bildirir — durum makinesi `waitingUnseen`'i
/// ancak bu bildirimle `waitingFocused`'a çeker ve sarı vurgu düşer. Chat
/// görünümünün eski jesti seçili kartta hiçbir şey yapmıyordu.
@MainActor
final class TerminalCardReselectionTests: XCTestCase {
    private var service: FakeTerminalService!
    private var store: TerminalListStore!

    override func setUp() async throws {
        service = FakeTerminalService()
        store = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
    }

    private func makeTerminal(_ name: String) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: name, repoPath: "/repo/a", createdAt: Date())
        store.apply(.spawned(meta))
        return meta
    }

    func testPressOnTheActiveTerminalReportsFocusAgain() {
        let first = makeTerminal("t1")
        let second = makeTerminal("t2")
        XCTAssertEqual(store.activeTerminalID, second.id)
        let reported = service.focusCalls.count

        store.apply(.viewFocused(second.id))

        XCTAssertEqual(store.activeTerminalID, second.id)
        XCTAssertEqual(service.focusCalls.count, reported + 1, "seçili karta basış servise bildirilmedi")
        XCTAssertEqual(service.focusCalls.last, second.id)
        XCTAssertTrue(store.isActive(second.id))
        XCTAssertFalse(store.isActive(first.id))
    }
}
