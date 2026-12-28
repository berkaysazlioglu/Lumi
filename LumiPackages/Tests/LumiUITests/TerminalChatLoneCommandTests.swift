import LumiKit
@testable import LumiUI
import XCTest

/// Tek komutluk satırın açtığı şey: komutun kendisi ve çıktısı (üye satırı yok).
final class TerminalChatLoneCommandTests: XCTestCase {
    private func entry(_ calls: [TerminalChatToolCall]) -> TerminalChatEntry {
        TerminalChatEntry(id: "t", author: .assistant, text: "", timestamp: nil, kind: .tools, tools: calls)
    }

    private func command(_ id: String, label: String, detail: String? = nil, output: String? = nil) -> TerminalChatToolCall {
        TerminalChatToolCall(id: id, name: "Bash", label: label, detail: detail ?? label, output: output, category: .command, isFinished: true)
    }

    /// Kısa, çıktısız komut da kutuya girer: satırın açtığı şey hep aynıdır.
    func testLoneCommandAlwaysOpensItsCommand() {
        let call = command("c1", label: "ls")
        XCTAssertEqual(TerminalChatRunMembers.command(of: call), "ls")
        XCTAssertTrue(TerminalChatRunMembers.hasBody(entry([call])))
    }

    func testLoneCommandWithNothingToShowDoesNotOpen() {
        let empty = TerminalChatToolCall(id: "c1", name: "Bash", label: "", category: .command, isFinished: true)
        XCTAssertNil(TerminalChatRunMembers.command(of: empty))
        XCTAssertFalse(TerminalChatRunMembers.hasBody(entry([empty])), "açacak bir şeyi olmayan satır düğme değildir")
        XCTAssertTrue(TerminalChatRunMembers.hasBody(entry([
            TerminalChatToolCall(id: "c1", name: "Bash", label: "", output: "ok", category: .command, isFinished: true),
        ])))
    }

    func testGroupsAlwaysOpenTheirMembers() {
        let read = TerminalChatToolCall(id: "r", name: "Read", label: "a.swift", category: .read, isFinished: true)
        XCTAssertTrue(TerminalChatRunMembers.hasBody(entry([command("c1", label: "ls"), command("c2", label: "pwd")])))
        XCTAssertTrue(TerminalChatRunMembers.hasBody(entry([read])))
    }
}
