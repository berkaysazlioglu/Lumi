import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiServices

/// Karar 152: prompt'ların `claude -p --model haiku` ile etiketlenmesi.
final class ClaudePromptTagServiceTests: XCTestCase {
    private let claude = "/Users/me/.local/bin/claude"
    private let tags = [
        PromptTag(id: "t1", name: "bug-fix", detail: "Hata düzeltme"),
        PromptTag(id: "t2", name: "ui", detail: ""),
        PromptTag(id: "t3", name: "refactor", detail: "Yeniden yapılandırma\nçok satır"),
        PromptTag(id: "t4", name: "tests", detail: "Test yazma"),
    ]

    private func makeService(runner: FakeProcessRunner, installed: Bool = true) -> ClaudePromptTagService {
        ClaudePromptTagService(
            runner: runner,
            locator: FakeBinaryLocator(paths: installed ? ["claude": claude] : [:]),
            workingDirectory: "/tmp/lumi-scratch"
        )
    }

    private static func envelope(_ result: String, isError: Bool = false) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["type": "result", "is_error": isError, "result": result])
        return String(decoding: data, as: UTF8.self)
    }

    private func stdin(_ runner: FakeProcessRunner) async -> String {
        let invocation = await runner.invocations.first
        return String(decoding: invocation?.standardInput ?? Data(), as: UTF8.self)
    }

    // MARK: - assignTags

    func testAssignRunsToollessHaikuAndSendsTagsAndPromptsOnStdin() async throws {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.success(Self.envelope(#"{"1":["bug-fix"],"2":["ui","refactor"]}"#)))
        let long = String(repeating: "x", count: ClaudePromptTagService.maxPromptCharacters + 50)
        let prompts = [
            PromptTagInput(id: "p1", text: "login\nçöküyor"),
            PromptTagInput(id: "p2", text: long),
        ]

        let result = try await makeService(runner: runner).assignTags(to: prompts, tags: tags)

        XCTAssertEqual(result, ["p1": ["bug-fix"], "p2": ["ui", "refactor"]])
        let first = await runner.invocations.first
        let invocation = try XCTUnwrap(first)
        XCTAssertEqual(invocation.executable, claude)
        XCTAssertEqual(invocation.currentDirectory, "/tmp/lumi-scratch")
        let arguments = invocation.arguments
        assertPair(arguments, "--model", "haiku")
        assertPair(arguments, "--tools", "")
        assertPair(arguments, "--setting-sources", "")
        assertPair(arguments, "--output-format", "json")
        XCTAssertTrue(arguments.contains("--no-session-persistence"))
        XCTAssertEqual(arguments.first, "-p")

        let input = await stdin(runner)
        XCTAssertTrue(input.contains("- bug-fix — Hata düzeltme"))
        XCTAssertTrue(input.contains("\n- ui\n"))
        XCTAssertTrue(input.contains("- refactor — Yeniden yapılandırma çok satır"))
        XCTAssertTrue(input.contains("[1] login çöküyor"))
        let expected = "[2] " + String(repeating: "x", count: ClaudePromptTagService.maxPromptCharacters) + "…"
        XCTAssertTrue(input.hasSuffix(expected))
    }

    private func assertPair(_ arguments: [String], _ flag: String, _ value: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return XCTFail("\(flag) yok: \(arguments)", file: file, line: line)
        }
        XCTAssertEqual(arguments[index + 1], value, flag, file: file, line: line)
    }

    func testParseAssignmentMapsNumbersFiltersUnknownAndCaps() {
        let prompts = [
            PromptTagInput(id: "p1", text: "a"),
            PromptTagInput(id: "p2", text: "b"),
            PromptTagInput(id: "p3", text: "c"),
        ]
        let reply = #"{"1":["BUG-FIX"," ui ","nonsense","bug-fix"],"2":["bug-fix","ui","refactor","tests"]}"#
        let result = ClaudePromptTagService.parseAssignment(reply, prompts: prompts, tags: tags)
        XCTAssertEqual(result, [
            "p1": ["bug-fix", "ui"],
            "p2": ["bug-fix", "ui", "refactor"],
            "p3": [],
        ])
        XCTAssertEqual(result?["p2"]?.count, PromptTagRules.maximumPerPrompt)
    }

    func testParseAssignmentAcceptsCodeFenceAndRejectsUnreadableReply() {
        let prompts = [PromptTagInput(id: "p1", text: "a")]
        XCTAssertEqual(
            ClaudePromptTagService.parseAssignment("```json\n{\"1\":[\"ui\"]}\n```", prompts: prompts, tags: tags),
            ["p1": ["ui"]]
        )
        XCTAssertNil(ClaudePromptTagService.parseAssignment("Sorry.", prompts: prompts, tags: tags))
        XCTAssertNil(ClaudePromptTagService.parseAssignment(#"{"foo":["ui"]}"#, prompts: prompts, tags: tags))
    }

    func testAssignUnreadableReplyThrows() async {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.success(Self.envelope("I cannot do that")))
        await assertThrows(.promptTaggingFailed(detail: "unreadable reply: I cannot do that")) {
            _ = try await self.makeService(runner: runner).assignTags(to: [PromptTagInput(id: "p", text: "x")], tags: self.tags)
        }
    }

    func testAssignWithEmptyPromptsDoesNotRun() async throws {
        let runner = FakeProcessRunner()
        let result = try await makeService(runner: runner).assignTags(to: [], tags: tags)
        XCTAssertEqual(result, [:])
        let count = await runner.invocations.count
        XCTAssertEqual(count, 0)
    }

    func testAssignWithEmptyTagSetThrows() async {
        let runner = FakeProcessRunner()
        do {
            _ = try await makeService(runner: runner).assignTags(to: [PromptTagInput(id: "p", text: "x")], tags: [])
            XCTFail("hata bekleniyordu")
        } catch let error as LumiError {
            guard case .promptTaggingFailed = error else { return XCTFail("beklenmeyen: \(error)") }
        } catch { XCTFail("beklenmeyen: \(error)") }
        let count = await runner.invocations.count
        XCTAssertEqual(count, 0)
    }

    // MARK: - suggestTags

    func testSuggestParsesAndSanitizesTags() async throws {
        let items = (0..<20).map { ["name": "tag-\($0)", "description": "açıklama \($0)"] }
            + [["name": "TAG-0", "description": "tekrar"]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: ["tags": items]), as: UTF8.self)
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.success(Self.envelope("```json\n\(json)\n```")))

        let result = try await makeService(runner: runner).suggestTags(samples: ["bir\niki", "üç"], focus: "  ")

        XCTAssertEqual(result.count, PromptTagRules.maximumCount)
        XCTAssertEqual(result.first?.name, "tag-0")
        XCTAssertEqual(result.first?.detail, "açıklama 0")
        XCTAssertEqual(Set(result.map { $0.name.lowercased() }).count, result.count)
        let input = await stdin(runner)
        XCTAssertFalse(input.contains("Focus:"))
        XCTAssertTrue(input.contains("[1] bir iki"))
        XCTAssertTrue(input.contains("[2] üç"))
    }

    func testSuggestIncludesFocusLineWhenGiven() async throws {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.success(Self.envelope(#"{"tags":[{"name":"mechanics","description":"x"}]}"#)))
        let result = try await makeService(runner: runner).suggestTags(samples: ["a"], focus: " oyun mekanikleri ")
        XCTAssertEqual(result.map(\.name), ["mechanics"])
        let input = await stdin(runner)
        XCTAssertTrue(input.hasPrefix("Focus: oyun mekanikleri\n"))
    }

    func testSuggestThrowsOnEmptySamplesAndUnreadableReply() async {
        let runner = FakeProcessRunner()
        do {
            _ = try await makeService(runner: runner).suggestTags(samples: [], focus: "")
            XCTFail("hata bekleniyordu")
        } catch let error as LumiError {
            guard case .promptTaggingFailed = error else { return XCTFail("beklenmeyen: \(error)") }
        } catch { XCTFail("beklenmeyen: \(error)") }
        let count = await runner.invocations.count
        XCTAssertEqual(count, 0)

        await runner.setDefaultResult(.success(Self.envelope(#"{"tags":[]}"#)))
        await assertThrows(.promptTaggingFailed(detail: #"unreadable reply: {"tags":[]}"#)) {
            _ = try await self.makeService(runner: runner).suggestTags(samples: ["a"], focus: "")
        }
    }

    // MARK: - Süreç hataları

    func testMissingCLIThrowsCliNotFound() async {
        await assertThrows(.cliNotFound(binary: "claude")) {
            _ = try await self.makeService(runner: FakeProcessRunner(), installed: false)
                .assignTags(to: [PromptTagInput(id: "p", text: "x")], tags: self.tags)
        }
    }

    func testNonZeroExitCarriesStderr() async {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.failure(exitCode: 1, stderr: "Not logged in\n"))
        await assertThrows(.promptTaggingFailed(detail: "Not logged in")) {
            _ = try await self.makeService(runner: runner).suggestTags(samples: ["a"], focus: "")
        }
    }

    func testErrorEnvelopeThrows() async {
        let runner = FakeProcessRunner()
        await runner.setDefaultResult(.success(Self.envelope("Credit balance is too low", isError: true)))
        await assertThrows(.promptTaggingFailed(detail: "Credit balance is too low")) {
            _ = try await self.makeService(runner: runner).assignTags(to: [PromptTagInput(id: "p", text: "x")], tags: self.tags)
        }
    }

    private func assertThrows(
        _ expected: LumiError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("hata bekleniyordu", file: file, line: line)
        } catch let error as LumiError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("beklenmeyen: \(error)", file: file, line: line)
        }
    }
}
