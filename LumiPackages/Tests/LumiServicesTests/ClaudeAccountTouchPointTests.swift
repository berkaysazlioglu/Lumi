import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiServices

/// Karar 190 — hesaba duyarlı dokunuş noktaları: Lumi'nin kendi `claude -p`
/// çağrıları, kullanım göstergesinin token kaynağı, klasör güven işareti ve
/// "çalışan sohbet silinmez" kontrolü.
final class ClaudeAccountTouchPointTests: XCTestCase {
    // MARK: - claude -p

    func testOwnClaudeCallsRunWithTheSelectedAccount() async throws {
        let runner = FakeEnvironmentProcessRunner()
        let subject = ClaudeAccountProcessRunner(
            runner: runner, rawRunner: FakeProcessRunner(),
            configDirectory: { "/p/home" },
            baseEnvironment: { ["PATH": "/bin", "CLAUDECODE": "1", "CLAUDE_CONFIG_DIR": "/mine"] }
        )
        _ = await subject.run("/bin/claude", arguments: ["-p", "x"], currentDirectory: "/tmp",
                              standardInput: Data("in".utf8), timeout: 5)

        let invocations = await runner.invocations
        let invocation = try XCTUnwrap(invocations.first)
        XCTAssertEqual(invocation.configDir, "/p/home")
        XCTAssertEqual(invocation.environment[ClaudeConfigDirectoryEnvironment.userValueMarker], "/mine")
        XCTAssertNil(invocation.environment["CLAUDECODE"], "claude-oturum kimliği miras geçmez")
        XCTAssertEqual(invocation.currentDirectory, "/tmp")
        XCTAssertEqual(invocation.standardInput, Data("in".utf8))
    }

    func testSystemDefaultKeepsTheUsersOwnConfigDirectory() async throws {
        let runner = FakeEnvironmentProcessRunner()
        let subject = ClaudeAccountProcessRunner(
            runner: runner, rawRunner: FakeProcessRunner(),
            configDirectory: { nil }, baseEnvironment: { ["CLAUDE_CONFIG_DIR": "/mine"] }
        )
        _ = await subject.run("/bin/claude", arguments: [], currentDirectory: nil, standardInput: nil, timeout: 5)
        let invocations = await runner.invocations
        let invocation = try XCTUnwrap(invocations.first)
        XCTAssertEqual(invocation.configDir, "/mine")
    }

    // MARK: - Kullanım göstergesi

    func testUsageReadsTheSelectedAccountsScopedLoginAndNeverTheUsersOwn() async throws {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.failure(exitCode: 44))
        let credentials = ClaudeOAuthCredentials(runner: runner, readFile: { _ in nil })

        let token = await credentials.readAccessToken(homeDirectory: "/home/ada", user: "ada", configDir: "/p/home")

        XCTAssertNil(token)
        let invocations = await runner.invocations
        let services = invocations.compactMap { invocation -> String? in
            guard let index = invocation.arguments.firstIndex(of: "-s") else { return nil }
            return invocation.arguments[index + 1]
        }
        XCTAssertEqual(services, [ClaudeAuthLocations.scopedKeychainService(configDir: "/p/home")],
                       "kapsanmış hesap düz servise (kullanıcının oturumu) düşmez")
    }

    func testUsageFallsBackToTheAccountsOwnCredentialsFile() async {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.failure(exitCode: 44))
        let recorder = PathRecorder()
        let credentials = ClaudeOAuthCredentials(runner: runner, readFile: { path in
            recorder.record(path)
            return path == "/p/home/.credentials.json" ? Data(#"{"claudeAiOauth":{"accessToken":"tok"}}"#.utf8) : nil
        })
        let token = await credentials.readAccessToken(homeDirectory: "/home/ada", user: "ada", configDir: "/p/home")
        XCTAssertEqual(token, "tok")
        XCTAssertEqual(recorder.paths, ["/p/home/.credentials.json"])
    }

    // MARK: - Klasör güveni

    func testTrustIsMarkedInEveryPreparedProfileButNeverCreatesTheirState() throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        let profileWithState = sandbox.root.appendingPathComponent("a/home")
        let profileWithoutState = sandbox.root.appendingPathComponent("b/home")
        try sandbox.write("{}", to: ".claude.json", in: profileWithState)
        try FileManager.default.createDirectory(at: profileWithoutState, withIntermediateDirectories: true)
        let trust = ClaudeWorkspaceTrust(
            home: sandbox.userHome, environment: [:], profileHomes: { [profileWithState, profileWithoutState] }
        )

        trust.markTrusted(repoPath: "/repo")

        for file in [sandbox.userHome.appendingPathComponent(".claude.json"),
                     profileWithState.appendingPathComponent(".claude.json")] {
            let project = (sandbox.json(file)?["projects"] as? [String: Any])?["/repo"] as? [String: Any]
            XCTAssertEqual(project?["hasTrustDialogAccepted"] as? Bool, true, file.path)
        }
        XCTAssertFalse(ClaudeProfileFiles.exists(profileWithoutState.appendingPathComponent(".claude.json")))
        XCTAssertNotNil(sandbox.json(sandbox.userHome.appendingPathComponent(".claude.json"))?["oauthAccount"],
                        "kullanıcının kimliği korunur")
    }

    func testAnUnparseableStateFileIsNeverOverwritten() throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        let file = sandbox.userHome.appendingPathComponent(".claude.json")
        try Data("{ half-written".utf8).write(to: file)
        ClaudeWorkspaceTrust(home: sandbox.userHome, environment: [:]).markTrusted(repoPath: "/repo")
        XCTAssertEqual(sandbox.read(file), "{ half-written")
    }

    // MARK: - Çalışan sohbet

    func testARunningChatInAnAccountsHomeCannotBeDeleted() async throws {
        let sandbox = try ClaudeProfileSandbox()
        defer { sandbox.cleanUp() }
        let profile = sandbox.root.appendingPathComponent("a/home")
        let sessionID = "11111111-0000-0000-0000-000000000001"
        try sandbox.write(#"{"type":"user","message":{"role":"user","content":"hi"}}"# + "\n",
                          to: "projects/-repo/\(sessionID).jsonl")
        try sandbox.write(#"{"pid":4242,"sessionId":"\#(sessionID)"}"#, to: "sessions/4242.json", in: profile)
        let service = ClaudePromptSourceService(
            home: sandbox.userHome, environment: [:], usesTrash: false,
            isProcessAlive: { $0 == 4242 }, profileHomes: { [profile] }
        )
        let chat = PromptChat(
            id: sessionID, title: "hi", project: "repo", cwd: "/repo",
            transcriptPath: sandbox.defaultHome.appendingPathComponent("projects/-repo/\(sessionID).jsonl").path,
            lastActivity: .now, isRunning: true
        )
        do {
            try await service.deleteChat(chat)
            XCTFail("başka bir home'da çalışan sohbet silinmemeli")
        } catch {}
        XCTAssertTrue(ClaudeProfileFiles.exists(URL(fileURLWithPath: chat.transcriptPath)))
    }
}

private final class PathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var paths: [String] { lock.withLock { stored } }
    func record(_ path: String) { lock.withLock { stored.append(path) } }
}
