import LumiKit
@testable import LumiUI
import XCTest

/// Arka plan panelindeki komut satırının ayrıntısı: komutun tamamı ve
/// transkriptteki çıktı (yoksa `No output yet.`).
final class TerminalChatBackgroundTaskRowTests: XCTestCase {
    private let task = TerminalChatBackgroundTask(id: "c1", kind: .shell, title: "make serve", entryID: "t")

    private func call(detail: String, output: String?) -> TerminalChatToolCall {
        TerminalChatToolCall(id: "c1", name: "Bash", label: "make serve", detail: detail, output: output, category: .command)
    }

    func testCommandIsTheWholeCommandNotTheShortTitle() {
        let whole = "make serve \\\n  --port 8080"
        XCTAssertEqual(TerminalChatBackgroundTaskRow.command(of: task, call: call(detail: whole, output: nil)), whole)
        XCTAssertEqual(TerminalChatBackgroundTaskRow.command(of: task, call: call(detail: "", output: nil)), "make serve", "ayrıntı yoksa etiket")
        XCTAssertEqual(TerminalChatBackgroundTaskRow.command(of: task, call: nil), "make serve", "transkriptte bulunamazsa başlık")
    }

    func testOutputIsMissingUntilTheTranscriptHasSome() {
        XCTAssertNil(TerminalChatBackgroundTaskRow.output(of: nil))
        XCTAssertNil(TerminalChatBackgroundTaskRow.output(of: call(detail: "x", output: nil)))
        XCTAssertNil(TerminalChatBackgroundTaskRow.output(of: call(detail: "x", output: " \n")), "boşluk çıktı değildir")
        XCTAssertEqual(TerminalChatBackgroundTaskRow.output(of: call(detail: "x", output: "ready on :8080")), "ready on :8080")
    }

    func testLongOutputIsClipped() throws {
        let long = String(repeating: "a", count: Theme.Chat.outputCharacterLimit + 50)
        let shown = try XCTUnwrap(TerminalChatBackgroundTaskRow.output(of: call(detail: "x", output: long)))
        XCTAssertEqual(shown.count, Theme.Chat.outputCharacterLimit + 1)
        XCTAssertTrue(shown.hasSuffix("…"))
    }
}
