import XCTest
import LumiKit
@testable import LumiServices

/// Karar 152: Claude transcript'leri + history.jsonl'den toplu ve canlı okuma.
final class ClaudePromptSourceServiceTests: XCTestCase {
    private var home: URL!
    private var claude: URL { home.appendingPathComponent(".claude") }
    private var managedRoot: String { home.appendingPathComponent("lumi/workspaces").path }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-prompt-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeService() -> ClaudePromptSourceService {
        ClaudePromptSourceService(home: home, environment: [:], managedWorkspaceRoot: managedRoot)
    }

    // MARK: - Dosya üreticileri

    private func userLine(_ uuid: String, _ text: String, session: String, cwd: String) -> String {
        ClaudePromptTranscriptScannerTests.line([
            "type": "user",
            "uuid": uuid,
            "timestamp": "2026-11-01T10:00:00.000Z",
            "cwd": cwd,
            "sessionId": session,
            "origin": ["kind": "human"],
            "message": ["role": "user", "content": text],
        ])
    }

    private func assistantLine(_ model: String) -> String {
        ClaudePromptTranscriptScannerTests.assistant(model)
    }

    @discardableResult
    private func writeTranscript(project: String, session: String, _ lines: [String]) throws -> URL {
        let directory = claude.appendingPathComponent("projects/\(project)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(session).jsonl")
        try Data(lines.joined().utf8).write(to: url)
        return url
    }

    private func append(_ lines: [String], to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(lines.joined().utf8))
    }

    private func writeHistory(_ lines: [String]) throws {
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try Data(lines.joined().utf8).write(to: claude.appendingPathComponent("history.jsonl"))
    }

    private func historyLine(_ display: String, ms: Int64, session: String, project: String, pasted: [String: Any]? = nil) -> String {
        ClaudePromptHistoryParserTests.line(display, ms: ms, session: session, project: project, pasted: pasted)
    }

    // MARK: - importAll

    func testImportAllCombinesTranscriptsAndHistoryOfSessionsWithoutTranscript() async throws {
        let roots = [PromptProjectRoot(path: "/w/Lumi", name: "Lumi")]
        try writeTranscript(project: "-w-Lumi", session: "s1", [
            userLine("u1", "transcript prompt", session: "s1", cwd: "/w/Lumi/LumiPackages"),
            assistantLine("claude-opus-5-5"),
        ])
        // Alt ajan zinciri sayılmaz.
        let subagents = claude.appendingPathComponent("projects/-w-Lumi/s1/subagents")
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        try Data((userLine("sub", "alt ajan", session: "s1", cwd: "/w/Lumi") + assistantLine("claude-haiku-4-5")).utf8)
            .write(to: subagents.appendingPathComponent("agent-1.jsonl"))

        let pasteDir = claude.appendingPathComponent("paste-cache")
        try FileManager.default.createDirectory(at: pasteDir, withIntermediateDirectories: true)
        try Data("yapıştırılan".utf8).write(to: pasteDir.appendingPathComponent("abc123.txt"))
        try writeHistory([
            historyLine("transcript prompt", ms: 1_000, session: "s1", project: "/w/Lumi"),
            historyLine("eski [Pasted text #1]", ms: 2_000, session: "old", project: "/w/Lumi",
                        pasted: ["1": ["id": 1, "type": "text", "contentHash": "abc123"]]),
            historyLine("bilinen", ms: 3_000, session: "known", project: "/w/Lumi"),
        ])

        let progress = ProgressLog()
        let records = await makeService().importAll(knownSessions: ["known"], roots: roots) { progress.add($0) }

        XCTAssertEqual(records.map(\.id), ["u1", "h:old:2000"])
        let transcript = records[0]
        XCTAssertEqual(transcript.text, "transcript prompt")
        XCTAssertEqual(transcript.model, "claude-opus-5-5")
        XCTAssertEqual(transcript.project, "Lumi")
        XCTAssertEqual(transcript.cwd, "/w/Lumi/LumiPackages")
        XCTAssertEqual(transcript.sessionID, "s1")
        let history = records[1]
        XCTAssertEqual(history.text, "eski yapıştırılan")
        XCTAssertNil(history.model)
        XCTAssertEqual(history.project, "Lumi")
        XCTAssertEqual(history.sessionID, "old")
        XCTAssertTrue(history.isFromHistory)

        let last = try XCTUnwrap(progress.values.last)
        XCTAssertEqual(last.filesTotal, 1)
        XCTAssertEqual(last.filesDone, last.filesTotal)
        XCTAssertEqual(last.promptsFound, 2)
    }

    func testImportAllWithNoClaudeDataIsEmpty() async {
        let records = await makeService().importAll(knownSessions: [], roots: []) { _ in }
        XCTAssertEqual(records, [])
    }

    func testProjectNameFromManagedWorkspaceRoot() async throws {
        let cwd = managedRoot + "/Game/feature-x"
        try writeTranscript(project: "ws", session: "s2", [
            userLine("u1", "workspace", session: "s2", cwd: cwd),
            assistantLine("claude-opus-5-5"),
        ])
        let records = await makeService().importAll(knownSessions: [], roots: []) { _ in }
        XCTAssertEqual(records.first?.project, "Game")
    }

    func testProjectNameLongestRootWins() async throws {
        try writeTranscript(project: "nested", session: "s3", [
            userLine("u1", "iç", session: "s3", cwd: "/w/Mono/apps/web/src"),
            userLine("u2", "dış", session: "s3", cwd: "/w/Mono/tools"),
            assistantLine("claude-opus-5-5"),
        ])
        let roots = [
            PromptProjectRoot(path: "/w/Mono", name: "Mono"),
            PromptProjectRoot(path: "/w/Mono/apps/web", name: "Web"),
        ]
        let records = await makeService().importAll(knownSessions: [], roots: roots) { _ in }
        XCTAssertEqual(records.map(\.project), ["Web", "Mono"])
    }

    // MARK: - scanSession

    func testScanSessionIsIncremental() async throws {
        let url = try writeTranscript(project: "-w-Lumi", session: "live", [
            userLine("u1", "ilk", session: "live", cwd: "/w/Lumi"),
            assistantLine("claude-opus-5-5"),
        ])
        let service = makeService()
        let roots = [PromptProjectRoot(path: "/w/Lumi", name: "Lumi")]

        let first = await service.scanSession("live", roots: roots)
        XCTAssertEqual(first.map(\.id), ["u1"])
        XCTAssertEqual(first.first?.project, "Lumi")
        XCTAssertEqual(first.first?.model, "claude-opus-5-5")

        let unchanged = await service.scanSession("live", roots: roots)
        XCTAssertEqual(unchanged, [])

        try append([userLine("u2", "ikinci", session: "live", cwd: "/w/Lumi"), assistantLine("claude-sonnet-4-5")], to: url)
        let next = await service.scanSession("live", roots: roots)
        XCTAssertEqual(next.map(\.id), ["u2"])
        XCTAssertEqual(next.first?.model, "claude-sonnet-4-5")
    }

    func testScanSessionReturnsPendingPromptAgainWithModel() async throws {
        let url = try writeTranscript(project: "p", session: "live", [
            userLine("u1", "bekleyen", session: "live", cwd: "/w/Lumi"),
        ])
        let service = makeService()
        let pending = await service.scanSession("live", roots: [])
        XCTAssertEqual(pending.map(\.id), ["u1"])
        XCTAssertNil(pending.first?.model)

        try append([assistantLine("claude-opus-5-5")], to: url)
        let answered = await service.scanSession("live", roots: [])
        XCTAssertEqual(answered.map(\.id), ["u1"])
        XCTAssertEqual(answered.first?.model, "claude-opus-5-5")
    }

    func testScanSessionUnknownOrUnsafeSessionIsEmpty() async {
        let service = makeService()
        let unknown = await service.scanSession("nope", roots: [])
        XCTAssertEqual(unknown, [])
        let traversal = await service.scanSession("../history", roots: [])
        XCTAssertEqual(traversal, [])
    }
}

/// `@Sendable` ilerleme geri çağrısının kaydı.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [PromptImportProgress] = []

    func add(_ value: PromptImportProgress) {
        lock.lock(); defer { lock.unlock() }
        storage.append(value)
    }

    var values: [PromptImportProgress] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}
