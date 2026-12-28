import LumiKit
@testable import LumiState
@testable import LumiUI
import XCTest

/// Karar 214: composer ve kartların saf kuralları.
@MainActor
final class TerminalChatDockRulesTests: XCTestCase {
    private typealias Send = TerminalChatSendState

    func testSendButtonStates() {
        XCTAssertEqual(Send.resolve(.init()).role, .send)
        XCTAssertFalse(Send.resolve(.init()).isEnabled, "boş kutu")
        XCTAssertTrue(Send.resolve(.init(hasContent: true)).isEnabled)
        XCTAssertEqual(Send.resolve(.init(isWorking: true)).role, .stop)
        XCTAssertEqual(Send.resolve(.init(isWorking: true, isStopping: true)), .init(role: .stopping, help: "Stopping…", isEnabled: false))
        XCTAssertEqual(Send.resolve(.init(hasContent: true, isSending: true)).role, .sending)
    }

    /// Taslak varken Send, Stop'un yerini alır; ⌘ diğer anlamı gösterir.
    func testDraftWhileWorkingAndTheCommandKey() {
        var input = Send.Input(hasContent: true, isWorking: true, followUp: .queue, alternate: .steer)
        XCTAssertEqual(Send.resolve(input).role, .send)
        XCTAssertTrue(Send.resolve(input).help.contains("⌘⏎ to steer"))
        input.showsAlternate = true
        XCTAssertEqual(Send.resolve(input).role, .steer)
        input = Send.Input(isWorking: true, showsAlternate: true, hasQueuedHead: true)
        XCTAssertEqual(Send.resolve(input).role, .steer, "boş kutuda ⌘↩ ilk kartı yollar")
    }

    func testFieldGrowsToAboutHalfTheCard() {
        let field = TerminalChatComposerMetrics.maxFieldHeight
        XCTAssertEqual(field(nil, false), 408)
        XCTAssertEqual(field(700, false), 250)
        XCTAssertEqual(field(2_000, false), 408)
        XCTAssertEqual(field(400, false), 140)
        XCTAssertEqual(field(200, false), 48, "alçak kartta iki satır")
        XCTAssertLessThan(field(700, true), field(700, false))
    }

    func testEffortSliderSnapsToItsStops() {
        let width: CGFloat = 222
        for index in 0..<5 {
            let x = TerminalChatEffortSlider.center(of: index, width: width, count: 5)
            XCTAssertEqual(TerminalChatEffortSlider.index(at: x + 20, width: width, count: 5), index)
        }
        XCTAssertEqual(TerminalChatEffortSlider.index(at: -50, width: width, count: 5), 0)
        XCTAssertEqual(TerminalChatEffortSlider.index(at: 900, width: width, count: 5), 4)
    }

    func testQueueDropTargetIsTheGapUnderThePointer() {
        let rows = (0..<3).map { CGRect(x: 0, y: CGFloat($0) * 30, width: 100, height: 30) }
        XCTAssertEqual([0, 14, 16, 44, 46, 90].map { TerminalChatQueueSection.target(at: $0, rows: rows) }, [0, 0, 1, 1, 2, 3])
    }

    func testQueueTitles() {
        var queue = TerminalChatQueue()
        queue.insert(.init(text: "a"), first: false)
        XCTAssertEqual(TerminalChatQueueSection.title(queue), "Queued")
        queue.insert(.init(text: "b"), first: false)
        XCTAssertEqual(TerminalChatQueueSection.title(queue), "Queued • 2")
        queue.pause = .stopped
        XCTAssertEqual(TerminalChatQueueSection.title(queue), "Paused · stopped")
        queue.isFolded = true
        XCTAssertEqual(TerminalChatQueueSection.title(queue), "Paused · stopped · 2 queued")
    }

    func testRecommendedSuffixBecomesABadge() {
        XCTAssertEqual(TerminalChatQuestionOption.label("SwiftUI (Recommended)").text, "SwiftUI")
        XCTAssertTrue(TerminalChatQuestionOption.label("SwiftUI (recommended)").isRecommended)
        XCTAssertFalse(TerminalChatQuestionOption.label("(Recommended)").isRecommended)
        XCTAssertEqual(TerminalChatQuestionOption.label("AppKit").text, "AppKit")
    }

    func testUsageLimitTexts() throws {
        XCTAssertEqual(TerminalChatUsageLimitCard.title(.init()), "Account limit hit")
        XCTAssertEqual(TerminalChatUsageLimitCard.title(.init(name: "weekly")), "Weekly limit hit")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let today = TerminalChatUsageLimitCard.resetText(now.addingTimeInterval(60), now: now)
        let later = TerminalChatUsageLimitCard.resetText(now.addingTimeInterval(3 * 86_400), now: now)
        XCTAssertTrue(today.hasPrefix("Back at "))
        XCTAssertGreaterThan(later.count, today.count, "başka günse gün adı da yazar")
    }

    func testRequestIsClampedByLinesOrLength() {
        XCTAssertFalse(TerminalChatRequestBlock.isLong("rm -rf build"))
        XCTAssertTrue(TerminalChatRequestBlock.isLong("a\nb\nc\nd\ne"))
        XCTAssertTrue(TerminalChatRequestBlock.isLong(String(repeating: "x", count: 600)))
    }

    func testBackgroundTitleAndModelSearch() {
        let tasks = [TerminalChatBackgroundTask(id: "a", kind: .agent, title: "x", entryID: "e")]
            + (0..<2).map { TerminalChatBackgroundTask(id: "\($0)", kind: .shell, title: "y", entryID: "e") }
        XCTAssertEqual(TerminalChatBackgroundPill.title(tasks), "1 subagent · 2 commands")
        let models = [TerminalChatOption(id: "gpt-6.3-astra", title: "Astra"), TerminalChatOption(id: "opus", title: "Opus")]
        XCTAssertEqual(TerminalChatModelPanel.matches("GPT", in: models).map(\.id), ["gpt-6.3-astra"])
        XCTAssertEqual(TerminalChatModelPanel.matches(" ", in: models).count, 2)
    }
}
