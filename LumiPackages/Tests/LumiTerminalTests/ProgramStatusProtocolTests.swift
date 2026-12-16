import Foundation
import XCTest
@testable import LumiTerminal

/// Karar 189: OSC 7501 gövde dilbilgisi — Orca `protocol.test.ts` senaryoları.
final class ProgramStatusProtocolTests: XCTestCase {
    private func b64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    private func report(_ body: String) -> ProgramStatusReport? {
        guard case .report(let report) = ProgramStatusProtocol.parseBody(body) else { return nil }
        return report
    }

    private func bare(_ state: ProgramStatusState) -> ProgramStatusReport {
        ProgramStatusReport(id: nil, state: .state(state))
    }

    func testParsesSpecExampleWithBase64Message() {
        let msg = "Apply 3 to add, 1 to change, 0 to destroy?"
        let parsed = report("state=blocked:kind=permission:app=terraform:msg=\(b64(msg))")
        XCTAssertEqual(parsed, ProgramStatusReport(
            id: nil, state: .state(.blocked), kind: .permission, app: "terraform", msg: msg
        ))
    }

    func testParsesCodexReports() {
        XCTAssertEqual(report("state=working:app=codex")?.app, "codex")
        XCTAssertEqual(report("state=idle:app=codex")?.state, .state(.idle))
        XCTAssertEqual(report("state=clear")?.state, .clear)
    }

    func testDecodesUnpaddedBase64AndUTF8() {
        let encoded = String(b64("déjà vu ✓").reversed().drop { $0 == "=" }.reversed())
        XCTAssertEqual(report("state=done:msg=\(encoded)")?.msg, "déjà vu ✓")
    }

    func testIgnoresMissingStateAndMalformedID() {
        XCTAssertNil(ProgramStatusProtocol.parseBody("app=x"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=paused"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=working:id=a//b"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=working:id=\(String(repeating: "a/", count: 8))a"))
    }

    func testOverLimitKeyOrTextVoidsTheReport() {
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=working:\(String(repeating: "k", count: 17))=v"))
        let oversized = b64(String(repeating: "x", count: 2049))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=\(oversized):msg=\(b64("ok"))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:title=\(b64(String(repeating: "t", count: 193))):title=e"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=clear:app=\(String(repeating: "a", count: 33))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=clear:id=\(String(repeating: "a", count: 129)):id=ok"))
    }

    func testCapsAreMeasuredInUTF8Bytes() {
        XCTAssertEqual(report("state=idle:\(String(repeating: "é", count: 8))=v"), bare(.idle))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=idle:\(String(repeating: "é", count: 8))k=v"))
        XCTAssertEqual(report("state=idle:app=\(String(repeating: "é", count: 16))"), bare(.idle))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=idle:app=\(String(repeating: "é", count: 16))a"))
    }

    func testBodyIsCappedAt4087Bytes() {
        let atCap = "state=idle:x=\(String(repeating: "é", count: 2037))"
        XCTAssertEqual(atCap.utf8.count, 4087)
        XCTAssertNotNil(ProgramStatusProtocol.parseBody(atCap))
        XCTAssertNil(ProgramStatusProtocol.parseBody(atCap + "a"))
    }

    func testSkipsMalformedPairsTrimsAndLastRepeatWins() {
        XCTAssertEqual(
            report(" state = idle :junk:K=v:app=a:app=b:x=has space"),
            ProgramStatusReport(id: nil, state: .state(.idle), app: "b")
        )
    }

    func testKindOnlyOnBlockedAndProgressOnlyOnLiveStates() {
        XCTAssertEqual(report("state=working:kind=permission:progress=40"),
                       ProgramStatusReport(id: nil, state: .state(.working), progress: 40))
        XCTAssertEqual(report("state=working:progress=101"), bare(.working))
        XCTAssertEqual(report("state=working:progress=0050")?.progress, 50)
        XCTAssertEqual(report("state=blocked:progress=000")?.progress, 0)
        XCTAssertEqual(report("state=working:progress=0101"), bare(.working))
        XCTAssertEqual(report("state=done:progress=50"), bare(.done))
        XCTAssertEqual(report("state=blocked:kind=unknown"), bare(.blocked))
    }

    func testControlCharacterOrBadBase64VoidsTheReport() {
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=\(b64("two\nlines"))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:title=\(b64("\u{85}"))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=a-b_"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=abcde"))
        // Karakter kümesi dışı byte biçimsiz çifttir: atlanır, ölümcül değildir.
        XCTAssertEqual(report("state=done:msg=@@@@"), bare(.done))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=\(Data([0xFF, 0xFE]).base64EncodedString())"))
    }

    func testEncodedAndDecodedTextLimits() {
        XCTAssertNotNil(ProgramStatusProtocol.parseBody("state=done:title=\(b64(String(repeating: "t", count: 192)))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:title=\(b64(String(repeating: "t", count: 193)))"))
        XCTAssertNotNil(ProgramStatusProtocol.parseBody("state=done:msg=\(b64(String(repeating: "m", count: 2048)))"))
        XCTAssertNil(ProgramStatusProtocol.parseBody("state=done:msg=\(b64(String(repeating: "m", count: 2049)))"))
    }

    func testClearWithAndWithoutID() {
        XCTAssertEqual(report("state=clear"), ProgramStatusReport(id: nil, state: .clear))
        XCTAssertEqual(report("state=clear:id=build/test"), ProgramStatusReport(id: "build/test", state: .clear))
    }

    func testQueryBody() {
        XCTAssertEqual(ProgramStatusProtocol.parseBody(" ? "), .query)
    }
}
