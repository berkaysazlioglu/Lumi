import LumiKit
import XCTest
@testable import LumiState

/// Karar 161: ⌃Tab değiştiricisinin MRU listesi.
@MainActor
final class TerminalRecencyTests: XCTestCase {
    func testMostRecentFirstWithoutDuplicates() {
        let recency = TerminalRecency()
        let a = TerminalID(), b = TerminalID()
        recency.note(a)
        recency.note(b)
        recency.note(a)
        recency.note(nil)
        XCTAssertEqual(recency.ids, [a, b])
    }

    func testCapacityAndDeadPruning() {
        let recency = TerminalRecency()
        let ids = (0 ..< TerminalRecency.capacity + 5).map { _ in TerminalID() }
        ids.forEach(recency.note)
        XCTAssertEqual(recency.ids.count, TerminalRecency.capacity)
        XCTAssertEqual(recency.ids.first, ids.last)

        let dead = recency.ids[1]
        XCTAssertFalse(recency.alive { $0 != dead }.contains(dead))
        XCTAssertFalse(recency.ids.contains(dead), "ölü terminal listeden düşer")
    }
}
