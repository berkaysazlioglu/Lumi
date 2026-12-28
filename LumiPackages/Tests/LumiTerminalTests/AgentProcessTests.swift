import LumiKit
import XCTest
@testable import LumiTerminal

/// Karar 214: ön plandaki sürecin hangi ajan olduğu ve Codex'in kendi
/// sürecinde başlatılması.
final class AgentProcessTests: XCTestCase {
    func testCodexIsRecognizedInItsInstallForms() {
        let running: [[String]] = [
            ["codex"], ["/opt/codex/bin/codex", "resume", "abc"], ["codex-aarch64-apple-darwin", "-m", "x"],
            ["node", "/usr/local/bin/codex"], ["/opt/node/bin/node", "/lib/node_modules/@openai/codex/bin/codex.js", "resume"],
        ]
        for argv in running { XCTAssertTrue(AgentProcess.isRunning(.codex, argv: argv), "\(argv)") }
        let others: [[String]] = [
            [], ["-zsh"], ["claude"], ["node", "server.js"], ["vim", "codex"], ["codex", "exec", "hi"], ["codex", "app-server"],
        ]
        for argv in others { XCTAssertFalse(AgentProcess.isRunning(.codex, argv: argv), "\(argv)") }
    }

    func testClaudeKeepsItsOwnRule() {
        XCTAssertTrue(AgentProcess.isRunning(.claude, argv: ["claude", "--model", "opus"]))
        XCTAssertFalse(AgentProcess.isRunning(.claude, argv: ["codex"]))
    }

    /// Paylaşılan arka plan sunucusu hook'ları ilk terminale yollar.
    func testLaunchedCodexRunsInItsOwnProcess() {
        let flag = CodexSessionCommand.isolationFlag
        XCTAssertEqual(CodexSessionCommand.isolated("codex"), "codex \(flag)")
        XCTAssertEqual(
            CodexSessionCommand.isolated("codex resume 'a-1' || codex"), "codex \(flag) resume 'a-1' || codex \(flag)"
        )
        for command in ["claude", "codex --no-daemon", "codex -c a=b", "codex --remote=ws://x", "git log codex"] {
            XCTAssertEqual(CodexSessionCommand.isolated(command), command)
        }
    }
}
