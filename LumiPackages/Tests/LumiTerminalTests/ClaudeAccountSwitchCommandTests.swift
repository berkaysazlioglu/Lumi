import LumiKit
import XCTest
@testable import LumiTerminal

/// Karar 191 — hesap değiştirmenin shell komutu: ortam yalnız claude'a,
/// konuşma `--resume`, bayraklar beyaz listeden.
final class ClaudeAccountSwitchCommandTests: XCTestCase {
    private let unsets = "env -u CLAUDE_CONFIG_DIR -u LUMI_CLAUDE_INJECTED_CONFIG_DIR -u LUMI_CLAUDE_USER_CONFIG_DIR"

    func testManagedAccountResumesTheSameConversationWithItsHome() {
        let command = ClaudeAccountSwitchCommand.make(
            configDirectory: "/Users/me/.lumi/claude-accounts/a/home", userConfigDirectory: nil,
            sessionID: "11111111-2222-3333-4444-555555555555", arguments: ["--model", "opus", "fix the bug"]
        )
        let claude = "\(unsets) CLAUDE_CONFIG_DIR='/Users/me/.lumi/claude-accounts/a/home' "
            + "LUMI_CLAUDE_INJECTED_CONFIG_DIR='/Users/me/.lumi/claude-accounts/a/home' claude --model opus"
        XCTAssertEqual(command,
                       "\(claude) --resume 11111111-2222-3333-4444-555555555555 || "
                       + "\(claude) --session-id 11111111-2222-3333-4444-555555555555 || \(claude)")
        XCTAssertFalse(command.contains("fix the bug"), "ilk prompt tekrar gönderilmez")
    }

    func testNewSessionNeverResumesAndCarriesTheNewIDAndFlags() {
        let command = ClaudeAccountSwitchCommand.newSession(
            configDirectory: "/p/home", userConfigDirectory: nil,
            sessionID: "22222222-2222-3333-4444-555555555555", arguments: ["--model", "opus", "first prompt"]
        )
        XCTAssertEqual(command, "\(unsets) CLAUDE_CONFIG_DIR='/p/home' LUMI_CLAUDE_INJECTED_CONFIG_DIR='/p/home' "
            + "claude --model opus --session-id 22222222-2222-3333-4444-555555555555")
        XCTAssertFalse(command.contains("--resume"))
        XCTAssertFalse(command.contains("first prompt"))
    }

    func testSystemDefaultRestoresTheUsersOwnConfigDirectory() {
        let withValue = ClaudeAccountSwitchCommand.make(
            configDirectory: nil, userConfigDirectory: "/Users/me/.claude-custom", sessionID: nil, arguments: []
        )
        XCTAssertEqual(withValue, "\(unsets) CLAUDE_CONFIG_DIR='/Users/me/.claude-custom' claude")
        let plain = ClaudeAccountSwitchCommand.make(configDirectory: nil, userConfigDirectory: nil, sessionID: nil, arguments: [])
        XCTAssertEqual(plain, "\(unsets) claude", "hiçbir hesabın home'u sızmaz")
    }

    func testUnsafeSessionIDsAreNeverPutOnTheCommandLine() {
        let command = ClaudeAccountSwitchCommand.make(
            configDirectory: nil, userConfigDirectory: nil, sessionID: "x; rm -rf ~", arguments: []
        )
        XCTAssertFalse(command.contains("rm -rf"))
    }

    func testOnlyCommandsThatStartClaudeDirectlyAreSwitchable() {
        XCTAssertTrue(TerminalSessionManager.launchesClaudeDirectly("claude --model opus"))
        XCTAssertTrue(TerminalSessionManager.launchesClaudeDirectly("claude --resume x || claude"))
        XCTAssertFalse(TerminalSessionManager.launchesClaudeDirectly("source \"/a.env\" && claude"))
        XCTAssertFalse(TerminalSessionManager.launchesClaudeDirectly("codex"))
        XCTAssertFalse(TerminalSessionManager.launchesClaudeDirectly(nil))
    }
}
