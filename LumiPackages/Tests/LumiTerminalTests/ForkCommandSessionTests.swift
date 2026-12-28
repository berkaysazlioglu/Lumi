import LumiKit
@testable import LumiTerminal
import XCTest

/// Karar 214: dallanan Claude terminalinin kimliği YENİ oturumdur — özgün
/// oturumunki değil; komut olduğu gibi çalışır.
final class ForkCommandSessionTests: XCTestCase {
    func testForkedTerminalKnowsItsOwnSessionID() throws {
        let source = "11111111-1111-4111-8111-111111111111"
        let copy = "22222222-2222-4222-8222-222222222222"
        let command = try XCTUnwrap(TerminalChatForkCommand.command(
            provider: .claude, sessionID: source, arguments: ["--model", "opus"], newSessionID: { copy }
        ))

        let prepared = ClaudeSessionCommand.prepare(command: command)

        XCTAssertEqual(prepared.command, command)
        XCTAssertEqual(prepared.sessionID, copy)
        XCTAssertEqual(AgentProvider.detect(launchCommand: command), .claude)
    }

    /// Codex'te yeni thread'in kimliği hook'tan gelir; özgününki devralınmaz.
    func testCodexForkDoesNotAdoptTheSourceThread() throws {
        let command = try XCTUnwrap(TerminalChatForkCommand.command(provider: .codex, sessionID: "019a-bc"))
        XCTAssertNil(CodexSessionCommand.resumedSessionID(from: command))
        XCTAssertEqual(AgentProvider.detect(launchCommand: command), .codex)
    }
}
