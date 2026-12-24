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

    // MARK: - Kaydırma adımı ve bırakma (karar 210)

    func testAStepIsSmallerThanAPageAndAlwaysMoves() {
        let rows = entries(300, characters: 900)
        let step = 300 - TerminalChatWindow.stepStart(in: rows, endingAt: 300)
        XCTAssertLessThan(step, 300 - TerminalChatWindow.pageStart(in: rows, endingAt: 300))
        XCTAssertEqual(TerminalChatWindow.stepEnd(in: rows, startingAt: 0), step, "iki yönde aynı adım")

        let huge = entries(5, characters: 200_000)
        XCTAssertEqual(TerminalChatWindow.stepStart(in: huge, endingAt: 5), 4, "dev mesaj tek başına gelir")
        XCTAssertEqual(TerminalChatWindow.stepEnd(in: huge, startingAt: 0), 1)
        XCTAssertEqual(
            TerminalChatWindow.stepStart(in: entries(100, characters: 1), endingAt: 100),
            100 - TerminalChatWindow.maximumStepEntries
        )
    }

    func testTrimmingDropsRowsFromTheFarEndDownToTheBudget() {
        let rows = entries(100, characters: 5_000)
        let end = TerminalChatWindow.trimmingEnd(of: 0..<100, in: rows, keepingThrough: 3)
        XCTAssertEqual(end.lowerBound, 0)
        XCTAssertLessThanOrEqual(TerminalChatWindow.weight(of: rows[end]), TerminalChatWindow.trimBudget)
        XCTAssertGreaterThan(TerminalChatWindow.weight(of: rows[0..<(end.upperBound + 1)]), TerminalChatWindow.trimBudget)

        let start = TerminalChatWindow.trimmingStart(of: 0..<100, in: rows, keepingFrom: 96)
        XCTAssertEqual(start.upperBound, 100)
        XCTAssertEqual(start.count, end.count)
    }

    /// Ekranda duran satır bütçe aşılsa da bırakılmaz.
    func testTrimmingNeverDropsTheKeptRow() {
        let rows = entries(100, characters: 5_000)
        XCTAssertEqual(TerminalChatWindow.trimmingEnd(of: 0..<100, in: rows, keepingThrough: 60), 0..<61)
        XCTAssertEqual(TerminalChatWindow.trimmingStart(of: 0..<100, in: rows, keepingFrom: 40), 40..<100)
        XCTAssertEqual(TerminalChatWindow.trimmingEnd(of: 0..<100, in: rows, keepingThrough: 100), 0..<100)
        XCTAssertEqual(TerminalChatWindow.trimmingEnd(of: 90..<100, in: rows, keepingThrough: 90), 90..<100, "bütçe içinde")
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
