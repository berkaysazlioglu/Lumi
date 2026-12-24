import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiServices

/// Karar 211: `/btw` oturumun diske yazılmayan bir kopyasına sorulur.
final class ClaudeSideQuestionServiceTests: XCTestCase {
    private let request = ClaudeSideQuestionRequest(
        sessionID: "sid", workingDirectory: "/repo", configDirectory: "/profil", modelID: "claude-opus-5-6", effort: .high,
        previous: [.init(question: "q1", answer: "a1")], question: "hangi dosya?"
    )

    private func service(_ runner: FakeEnvironmentProcessRunner, installed: Bool = true) -> ClaudeSideQuestionService {
        ClaudeSideQuestionService(
            runner: runner, locator: FakeBinaryLocator(paths: installed ? ["claude": "/bin/claude"] : [:]),
            baseEnvironment: { ["PATH": "/bin", "CLAUDECODE": "1"] }
        )
    }

    private func output(_ stdout: String, exitCode: Int32 = 0, stderr: String = "") -> ProcessOutput {
        ProcessOutput(exitCode: exitCode, stdout: stdout, stderr: stderr)
    }

    func testForksTheSessionWithItsOwnModelAccountAndDirectory() async throws {
        let runner = FakeEnvironmentProcessRunner()
        await runner.setResult(output(#"{"type":"result","is_error":false,"result":" a.txt\n"}"#), for: "-p --resume")
        let answer = try await service(runner).ask(request)
        XCTAssertEqual(answer, "a.txt")

        let invocations = await runner.invocations
        let invocation = try XCTUnwrap(invocations.first)
        XCTAssertEqual(invocation.currentDirectory, "/repo")
        XCTAssertEqual(invocation.configDir, "/profil")
        XCTAssertNil(invocation.environment["CLAUDECODE"])
        for flag in ["--fork-session", "--no-session-persistence"] { XCTAssertTrue(invocation.arguments.contains(flag), flag) }
        XCTAssertTrue(invocation.commandLine.contains("--model claude-opus-5-6 --effort high"))
        let prompt = String(decoding: invocation.standardInput ?? Data(), as: UTF8.self)
        XCTAssertTrue(prompt.contains("Question: q1\nYour answer: a1"))
        XCTAssertTrue(prompt.hasSuffix("Side question: hangi dosya?"))
    }

    /// Araç listesini değiştiren bayraklar prompt önbelleğini bozar (ölçüm: 57
    /// bin önbellekli token yerine 311 bin önbelleksiz). Araçlar hook'la engellenir.
    func testToolsAreBlockedWithoutChangingTheToolList() throws {
        let arguments = ClaudeSideQuestionService.arguments(for: request)
        for flag in ["--tools", "--disallowedTools", "--allowedTools", "--setting-sources", "--bare"] {
            XCTAssertFalse(arguments.contains(flag), flag)
        }
        let index = try XCTUnwrap(arguments.firstIndex(of: "--settings"))
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(arguments[index + 1].utf8)) as? [String: Any])
        let hooks = try XCTUnwrap(settings["hooks"] as? [String: [[String: Any]]])
        XCTAssertEqual(hooks["PreToolUse"]?.first?["matcher"] as? String, "*")
        let command = (hooks["PreToolUse"]?.first?["hooks"] as? [[String: String]])?.first?["command"]
        XCTAssertTrue(command?.hasSuffix("exit 2") == true)
    }

    func testVerboseOutputIsReadFromItsResultEvent() {
        let envelope = ClaudeSideQuestionService.envelope(#"[{"type":"system"},{"type":"result","result":"x"}]"#)
        XCTAssertEqual(envelope?["result"] as? String, "x")
        XCTAssertNil(ClaudeSideQuestionService.envelope("bozuk"))
    }

    func testFailuresAreReported() async {
        let runner = FakeEnvironmentProcessRunner()
        await runner.setResult(output("", exitCode: 1, stderr: "No conversation found\n"), for: "-p --resume")
        do {
            _ = try await service(runner).ask(request)
            XCTFail("hata bekleniyordu")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No conversation found"))
        }
        await assertThrows(service(runner, installed: false), .cliNotFound(binary: "claude"))
    }

    private func assertThrows(_ service: ClaudeSideQuestionService, _ expected: LumiError) async {
        do {
            _ = try await service.ask(request)
            XCTFail("hata bekleniyordu")
        } catch {
            XCTAssertEqual(error as? LumiError, expected)
        }
    }
}
