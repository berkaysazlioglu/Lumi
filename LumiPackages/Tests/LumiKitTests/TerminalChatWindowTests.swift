import Foundation
import XCTest
@testable import LumiKit

/// Karar 207: chat listesinde çizilen aralık ağırlıkla sayfalanır.
final class TerminalChatWindowTests: XCTestCase {
    private func entry(_ index: Int, characters: Int) -> TerminalChatEntry {
        TerminalChatEntry(id: "e\(index)", author: .assistant, text: String(repeating: "x", count: characters), timestamp: nil)
    }

    private func entries(_ count: Int, characters: Int) -> [TerminalChatEntry] {
        (0..<count).map { entry($0, characters: characters) }
    }

    func testShortRowsFillAPageUpToTheEntryCap() {
        let rows = entries(500, characters: 10)
        let start = TerminalChatWindow.pageStart(in: rows, endingAt: rows.count)
        XCTAssertEqual(rows.count - start, TerminalChatWindow.maximumPageEntries)
    }

    func testLongRowsFillAPageUpToTheWeightBudget() {
        let rows = entries(100, characters: 5_000)
        let start = TerminalChatWindow.pageStart(in: rows, endingAt: rows.count)
        let page = rows[start...]
        XCTAssertLessThanOrEqual(TerminalChatWindow.weight(of: page), TerminalChatWindow.pageBudget)
        XCTAssertGreaterThan(
            TerminalChatWindow.weight(of: rows[(start - 1)...]), TerminalChatWindow.pageBudget, "bir satır daha sığmaz"
        )
    }

    /// Dev mesajlar bütçeyi tek başına aşsa da sayfa en az birkaç satır taşır.
    func testHugeRowsStillYieldTheMinimumPage() {
        let rows = entries(20, characters: 200_000)
        let start = TerminalChatWindow.pageStart(in: rows, endingAt: rows.count)
        XCTAssertEqual(rows.count - start, TerminalChatWindow.minimumPageEntries)
    }

    func testPagesWalkBackToTheBeginningAndForwardToTheEnd() {
        let rows = entries(300, characters: 900)
        var start = rows.count
        var pages = 0
        while start > 0 {
            let next = TerminalChatWindow.pageStart(in: rows, endingAt: start)
            XCTAssertLessThan(next, start)
            start = next
            pages += 1
        }
        XCTAssertGreaterThan(pages, 5)

        var end = 0
        var forward = 0
        while end < rows.count {
            let next = TerminalChatWindow.pageEnd(in: rows, startingAt: end)
            XCTAssertGreaterThan(next, end)
            end = next
            forward += 1
        }
        XCTAssertEqual(forward, pages)
    }

    func testPageAroundARowContainsItWithContextOnBothSides() {
        let rows = entries(400, characters: 600)
        let page = TerminalChatWindow.page(in: rows, around: 200)
        XCTAssertTrue(page.contains(200))
        XCTAssertLessThan(page.lowerBound, 195)
        XCTAssertGreaterThan(page.upperBound, 205)
        XCTAssertLessThanOrEqual(page.count, TerminalChatWindow.maximumPageEntries + 1)
        XCTAssertLessThanOrEqual(TerminalChatWindow.weight(of: rows[page]), TerminalChatWindow.pageBudget + 2_000)
    }

    func testPageAroundTheEdgesIsClamped() {
        let rows = entries(50, characters: 600)
        XCTAssertEqual(TerminalChatWindow.page(in: rows, around: 0).lowerBound, 0)
        XCTAssertEqual(TerminalChatWindow.page(in: rows, around: 49).upperBound, 50)
        XCTAssertEqual(TerminalChatWindow.page(in: rows, around: 999).upperBound, 50)
        XCTAssertEqual(TerminalChatWindow.page(in: [], around: 3), 0..<0)
    }

    func testEmptyAndOutOfRangeInputsAreSafe() {
        XCTAssertEqual(TerminalChatWindow.pageStart(in: [], endingAt: 0), 0)
        XCTAssertEqual(TerminalChatWindow.pageEnd(in: [], startingAt: 0), 0)
        let rows = entries(5, characters: 10)
        XCTAssertEqual(TerminalChatWindow.pageStart(in: rows, endingAt: 99), 0)
        XCTAssertEqual(TerminalChatWindow.pageEnd(in: rows, startingAt: -3), 5)
    }

    /// Araç ve görsel taşıyan satır metinsiz de olsa ağırlık taşır.
    func testToolsAndImagesAddWeight() {
        let plain = TerminalChatEntry(id: "p", author: .assistant, text: "", timestamp: nil)
        let tools = TerminalChatEntry(
            id: "t", author: .assistant, text: "", timestamp: nil, kind: .tools,
            tools: [TerminalChatToolCall(id: "1", name: "Bash", label: "a"), TerminalChatToolCall(id: "2", name: "Read", label: "b")]
        )
        XCTAssertGreaterThan(TerminalChatWindow.weight(of: tools), TerminalChatWindow.weight(of: plain))
    }
}
