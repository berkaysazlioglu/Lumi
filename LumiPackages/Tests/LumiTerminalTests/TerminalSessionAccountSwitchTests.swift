import AppKit
import Foundation
import LumiKit
import XCTest
@testable import LumiTerminal

/// Karar 191 — terminalin claude'u yerinde yeniden başlar: claude çıkana kadar
/// Ctrl+C, sonra komut; çıkmazsa hiçbir şey yazılmaz ve hesap değişmez.
@MainActor
final class TerminalSessionAccountSwitchTests: XCTestCase {
    private func makeSession(_ pty: FakePTY) throws -> TerminalSession {
        try TerminalSession(
            repoPath: FileManager.default.temporaryDirectory.path, name: "t", task: nil,
            claudeSessionID: "s-1", launchedClaudeDirectly: true, provider: .claude,
            font: .monospacedSystemFont(ofSize: 13, weight: .regular),
            ptySpawner: FakePTYSpawner(pty: pty)
        )
    }

    private func written(_ pty: FakePTY) async -> String {
        for _ in 0 ..< 100 { try? await Task.sleep(for: .milliseconds(5)) }
        return String(decoding: pty.recorder.written, as: UTF8.self)
    }

    func testClaudeIsStoppedThenTheCommandIsTypedAndTheAccountChanges() async throws {
        let pty = FakePTY()
        pty.processID = 100
        pty.foregroundProcessGroup = 200 // claude ön planda
        let session = try makeSession(pty)
        let id = session.id
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            pty.foregroundProcessGroup = 100 // claude çıktı, shell ön planda
        }

        let restarted = await session.restartClaude(
            command: "env claude --resume s-1", claudeConfigDirectory: "/w/home",
            timeout: .seconds(2), pollInterval: .milliseconds(20)
        )

        XCTAssertTrue(restarted)
        XCTAssertEqual(session.id, id, "aynı terminal")
        XCTAssertEqual(session.meta.claudeConfigDir, "/w/home")
        let text = await written(pty)
        XCTAssertTrue(text.hasPrefix("\u{3}"), "önce claude durdurulur")
        XCTAssertTrue(text.hasSuffix("env claude --resume s-1\r"))
    }

    func testANewSessionTakesItsIDOnlyAfterClaudeExits() async throws {
        let pty = FakePTY()
        pty.processID = 100
        pty.foregroundProcessGroup = 100
        let session = try makeSession(pty)

        let restarted = await session.restartClaude(
            command: "env claude --session-id s-2", claudeConfigDirectory: nil, newSessionID: "s-2",
            timeout: .seconds(1), pollInterval: .milliseconds(20)
        )

        XCTAssertTrue(restarted)
        XCTAssertEqual(session.meta.claudeSessionID, "s-2")
    }

    func testClaudeThatNeverExitsLeavesTheTerminalUntouched() async throws {
        let pty = FakePTY()
        pty.processID = 100
        pty.foregroundProcessGroup = 200
        let session = try makeSession(pty)

        let restarted = await session.restartClaude(
            command: "env claude", claudeConfigDirectory: "/w/home", newSessionID: "s-2",
            timeout: .milliseconds(80), pollInterval: .milliseconds(20)
        )

        XCTAssertFalse(restarted)
        XCTAssertNil(session.meta.claudeConfigDir, "hesap değişmez")
        XCTAssertEqual(session.meta.claudeSessionID, "s-1", "oturum kimliği değişmez")
        let text = await written(pty)
        XCTAssertFalse(text.contains("env claude"), "komut yazılmaz")
    }

    func testCanSwitchOnlyLumiStartedRunningClaude() {
        let base = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/r", createdAt: .now,
                                launchedClaudeDirectly: true, provider: .claude)
        XCTAssertTrue(base.canSwitchClaudeAccount)
        var exited = base
        exited.provider = nil
        XCTAssertFalse(exited.canSwitchClaudeAccount)
        var adopted = base
        adopted.isClaudeSessionAdopted = true
        XCTAssertFalse(adopted.canSwitchClaudeAccount)
    }
}
