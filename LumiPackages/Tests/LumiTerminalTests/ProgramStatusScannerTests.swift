import Foundation
import XCTest
@testable import LumiTerminal

/// Karar 189: OSC 7501 akış tarayıcısı — parçalı girdi, sonlandırıcılar,
/// sınır, prompt-start ve RIS (Orca `osc-scanner.ts` davranışı).
final class ProgramStatusScannerTests: XCTestCase {
    private let esc = "\u{1B}"

    private func report(_ state: ProgramStatusState, app: String? = "codex") -> ProgramStatusStreamEvent {
        .message(.report(ProgramStatusReport(id: nil, state: .state(state), app: app)))
    }

    private func feed(_ scanner: ProgramStatusScanner, _ text: String) -> [ProgramStatusStreamEvent] {
        scanner.feed(Data(text.utf8))
    }

    func testReadsCodexSequenceWithST() {
        let scanner = ProgramStatusScanner()
        let events = feed(scanner, "hi \(esc)]7501;state=working:app=codex\(esc)\\ there")
        XCTAssertEqual(events, [report(.working)])
    }

    func testBellTerminatesAndOrderIsKept() {
        let scanner = ProgramStatusScanner()
        let events = feed(scanner, "\(esc)]7501;state=idle:app=codex\u{07}\(esc)]7501;state=working:app=codex\u{07}")
        XCTAssertEqual(events, [report(.idle), report(.working)])
    }

    func testSurvivesEverySplitPoint() {
        let stream = "x\(esc)]0;title\u{07}\(esc)]7501;state=done:app=codex\(esc)\\y"
        let bytes = Array(stream.utf8)
        for split in 0 ... bytes.count {
            let scanner = ProgramStatusScanner()
            let events = scanner.feed(Data(bytes[..<split])) + scanner.feed(Data(bytes[split...]))
            XCTAssertEqual(events, [report(.done)], "bölünme noktası \(split)")
        }
    }

    func testByteByByteFeed() {
        let scanner = ProgramStatusScanner()
        var events: [ProgramStatusStreamEvent] = []
        for byte in "\(esc)]7501;state=error:app=codex\u{07}\(esc)c".utf8 {
            events += scanner.feed(Data([byte]))
        }
        XCTAssertEqual(events, [report(.error), .fullReset])
    }

    func testNonSTEscapeTerminatesLikeXterm() {
        let scanner = ProgramStatusScanner()
        // ESC [ bir CSI başlatır: gövde orada biter ve yine okunur.
        let events = feed(scanner, "\(esc)]7501;state=working:app=codex\(esc)[0m")
        XCTAssertEqual(events, [report(.working)])
    }

    func testCancelAbortsTheFrame() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "\(esc)]7501;state=working:app=codex\u{18}"), [])
        XCTAssertEqual(feed(scanner, "\(esc)]7501;state=done:app=codex\u{1A}"), [])
    }

    func testMalformedBodyIsIgnoredAndScanningContinues() {
        let scanner = ProgramStatusScanner()
        let events = feed(scanner, "\(esc)]7501;state=paused\u{07}\(esc)]7501;state=idle:app=codex\u{07}")
        XCTAssertEqual(events, [report(.idle)])
    }

    func testOverCapFrameIsDiscardedWhole() {
        let scanner = ProgramStatusScanner()
        let huge = String(repeating: "a", count: ProgramStatusProtocol.maxBodyBytes + 10)
        let events = feed(scanner, "\(esc)]7501;state=working:x=\(huge)\u{07}\(esc)]7501;state=done:app=codex\u{07}")
        XCTAssertEqual(events, [report(.done)])
    }

    func testUnterminatedOverCapFrameDoesNotBufferForever() {
        let scanner = ProgramStatusScanner()
        let huge = String(repeating: "a", count: ProgramStatusProtocol.maxBodyBytes + 10)
        XCTAssertEqual(feed(scanner, "\(esc)]7501;\(huge)"), [])
        XCTAssertEqual(feed(scanner, "\(esc)]7501;state=idle:app=codex\u{07}"), [report(.idle)])
    }

    func testPromptStartAndFullReset() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "\(esc)]133;A\u{07}"), [.promptStart])
        XCTAssertEqual(feed(scanner, "\(esc)]133;A;cl=m\(esc)\\"), [.promptStart])
        XCTAssertEqual(feed(scanner, "\(esc)]133;B\u{07}"), [], "başka bir işaret")
        XCTAssertEqual(feed(scanner, "\(esc)c"), [.fullReset])
    }

    func testSplitPromptStartIsNotEndedEarly() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "\(esc)]133;A"), [])
        XCTAssertEqual(feed(scanner, "B\u{07}"), [], "`133;AB` başka bir işarettir")
    }

    func testQueryIsReportedButNeverAnswered() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "\(esc)]7501;?\(esc)\\"), [.message(.query)])
    }

    func testPlainOutputIsIgnoredCheaply() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "plain text without escapes"), [])
        XCTAssertEqual(feed(scanner, "\(esc)[31mred\(esc)[0m"), [])
    }

    func testResetDropsPartialFrame() {
        let scanner = ProgramStatusScanner()
        XCTAssertEqual(feed(scanner, "\(esc)]7501;state=wor"), [])
        scanner.reset()
        XCTAssertEqual(feed(scanner, "king:app=codex\u{07}"), [])
    }
}
