import XCTest
import LumiKit
@testable import LumiServices

/// Karar 153: Claude sohbetlerinin listesi ve bütün izleriyle silinmesi.
final class ClaudePromptChatsTests: XCTestCase {
    private var home: URL!
    private var temporaryRoot: URL { home.appendingPathComponent("tmp-claude") }
    private var claude: URL { home.appendingPathComponent(".claude") }
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        home = fileManager.temporaryDirectory.appendingPathComponent("lumi-chat-tests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: claude, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: home)
    }

    private func makeService(alivePIDs: Set<Int32> = []) -> ClaudePromptSourceService {
        ClaudePromptSourceService(
            home: home, environment: [:], managedWorkspaceRoot: home.appendingPathComponent("lumi/workspaces").path,
            temporaryRoot: temporaryRoot, usesTrash: false, isProcessAlive: { alivePIDs.contains($0) }
        )
    }

    // MARK: - Dosya üreticileri

    private func user(_ uuid: String, _ text: String, session: String, cwd: String = "/w/Lumi") -> String {
        ClaudePromptTranscriptScannerTests.line([
            "type": "user", "uuid": uuid, "timestamp": "2026-11-01T10:00:00.000Z", "cwd": cwd,
            "sessionId": session, "origin": ["kind": "human"], "message": ["role": "user", "content": text],
        ])
    }

    private func title(_ type: String, _ key: String, _ value: String) -> String {
        ClaudePromptTranscriptScannerTests.line(["type": type, key: value])
    }

    @discardableResult
    private func write(_ text: String, to relativePath: String, under root: URL? = nil) throws -> URL {
        let url = (root ?? claude).appendingPathComponent(relativePath)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    @discardableResult
    private func transcript(_ session: String, project: String = "-w-Lumi", _ lines: [String]) throws -> URL {
        try write(lines.joined(), to: "projects/\(project)/\(session).jsonl")
    }

    private func exists(_ relativePath: String, under root: URL? = nil) -> Bool {
        fileManager.fileExists(atPath: (root ?? claude).appendingPathComponent(relativePath).path)
    }

    private func history() throws -> String {
        try String(contentsOf: claude.appendingPathComponent("history.jsonl"), encoding: .utf8)
    }

    // MARK: - Liste

    func testListsTranscriptsNewestFirstWithTitleProjectModelAndPromptCount() async throws {
        let old = try transcript("old", [
            user("u1", "ilk prompt\nikinci satır", session: "old"),
            ClaudePromptTranscriptScannerTests.assistant("claude-opus-5-5"),
            user("u2", "devam", session: "old"),
        ])
        let new = try transcript("new", project: "-w-Game", [
            title("ai-title", "aiTitle", "Yapay başlık"),
            user("u3", "oyun", session: "new", cwd: "/w/Game"),
            ClaudePromptTranscriptScannerTests.assistant("claude-fable-5-2"),
        ])
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: old.path)
        try fileManager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: new.path)
        // Alt ajan zinciri ayrı bir sohbet değildir.
        try write(user("u9", "alt ajan", session: "old"), to: "projects/-w-Lumi/old/subagents/agent-1.jsonl")

        let chats = await makeService().listChats(roots: [PromptProjectRoot(path: "/w/Lumi", name: "Lumi")])

        XCTAssertEqual(chats.map(\.id), ["new", "old"])
        XCTAssertEqual(chats[0].title, "Yapay başlık")
        XCTAssertEqual(chats[0].project, "Game")
        XCTAssertEqual(chats[0].model, "claude-fable-5-2")
        XCTAssertEqual(chats[0].promptCount, 1)
        XCTAssertEqual(chats[1].title, "ilk prompt ikinci satır", "başlık yoksa ilk prompt, tek satır")
        XCTAssertEqual(chats[1].project, "Lumi")
        XCTAssertEqual(chats[1].model, "claude-opus-5-5", "son CEVAPLANAN prompt'un modeli")
        XCTAssertEqual(chats[1].promptCount, 2)
        // Dizin listesi `/var` → `/private/var` bağını çözer.
        XCTAssertEqual(
            URL(fileURLWithPath: chats[1].transcriptPath).resolvingSymlinksInPath().path,
            old.resolvingSymlinksInPath().path
        )
        XCTAssertEqual(chats[1].lastActivity, Date(timeIntervalSince1970: 1_000))
        XCTAssertFalse(chats[1].isRunning)
    }

    func testCustomTitleWinsAndTheLastRenameCounts() async throws {
        try transcript("s1", [
            title("ai-title", "aiTitle", "Yapay"),
            title("custom-title", "customTitle", "İlk ad"),
            user("u1", "prompt", session: "s1"),
            title("custom-title", "customTitle", "Son ad"),
        ])

        let chats = await makeService().listChats(roots: [])

        XCTAssertEqual(chats.first?.title, "Son ad")
    }

    func testChatWithoutHumanPromptsIsListedAsUntitled() async throws {
        try transcript("sdk", [ClaudePromptTranscriptScannerTests.line([
            "type": "user", "uuid": "u1", "timestamp": "2026-11-01T10:00:00.000Z", "cwd": "/w/Lumi",
            "promptSource": "sdk", "message": ["role": "user", "content": "otomatik"],
        ])])

        let chats = await makeService().listChats(roots: [])

        XCTAssertEqual(chats.first?.title, PromptChat.untitled)
        XCTAssertEqual(chats.first?.promptCount, 0)
    }

    func testSizeCoversTheWholeFootprint() async throws {
        let log = try transcript("s1", [user("u1", "prompt", session: "s1")])
        try write(String(repeating: "a", count: 1_000), to: "projects/-w-Lumi/s1/tool-results/big.txt")
        try write(String(repeating: "b", count: 500), to: "-w-Lumi/s1/scratchpad/notes.md", under: temporaryRoot)
        let transcriptSize = try XCTUnwrap(fileManager.attributesOfItem(atPath: log.path)[.size] as? NSNumber).int64Value

        let chats = await makeService().listChats(roots: [])

        XCTAssertEqual(chats.first?.sizeBytes, transcriptSize + 1_500)
    }

    func testRunningSessionIsMarkedOnlyWhileItsProcessIsAlive() async throws {
        try transcript("live", [user("u1", "a", session: "live")])
        try transcript("stale", [user("u2", "b", session: "stale")])
        try write(#"{"pid":111,"sessionId":"live"}"#, to: "sessions/111.json")
        try write(#"{"pid":222,"sessionId":"stale"}"#, to: "sessions/222.json")

        let chats = await makeService(alivePIDs: [111]).listChats(roots: [])

        XCTAssertEqual(chats.first { $0.id == "live" }?.isRunning, true)
        XCTAssertEqual(chats.first { $0.id == "stale" }?.isRunning, false, "ölü sürecin kaydı bayattır")
    }

    func testListReflectsATranscriptThatChanged() async throws {
        let log = try transcript("s1", [user("u1", "ilk", session: "s1")])
        let service = makeService()
        let before = await service.listChats(roots: [])
        XCTAssertEqual(before.first?.promptCount, 1)

        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(user("u2", "ikinci", session: "s1").utf8))
        try handle.close()

        let after = await service.listChats(roots: [])
        XCTAssertEqual(after.first?.promptCount, 2)
    }

    // MARK: - Silme

    func testDeleteRemovesEverythingThatBelongsToTheChat() async throws {
        try transcript("s1", [user("u1", "sil beni", session: "s1")])
        try transcript("s2", [user("u2", "kalan", session: "s2")])
        try write("x", to: "projects/-w-Lumi/s1/subagents/agent-1.jsonl")
        try write("x", to: "projects/-w-Lumi/s1/tool-results/out.txt")
        try write("x", to: "file-history/s1/a@v1")
        try write("x", to: "session-env/s1/env.sh")
        try write("x", to: "file-history/s2/a@v1")
        try write("x", to: "-w-Lumi/s1/scratchpad/notes.md", under: temporaryRoot)
        try write("x", to: "-w-Lumi/s2/scratchpad/notes.md", under: temporaryRoot)
        try write(
            ClaudePromptHistoryParserTests.line("sil beni", ms: 1, session: "s1")
                + ClaudePromptHistoryParserTests.line("kalan", ms: 2, session: "s2")
                + ClaudePromptHistoryParserTests.line("oturumsuz", ms: 3, session: nil),
            to: "history.jsonl"
        )
        let service = makeService()
        let listed = await service.listChats(roots: [])
        let chat = try XCTUnwrap(listed.first { $0.id == "s1" })

        try await service.deleteChat(chat)

        XCTAssertFalse(exists("projects/-w-Lumi/s1.jsonl"))
        XCTAssertFalse(exists("projects/-w-Lumi/s1"))
        XCTAssertFalse(exists("file-history/s1"))
        XCTAssertFalse(exists("session-env/s1"))
        XCTAssertFalse(exists("-w-Lumi/s1", under: temporaryRoot))
        // Başka sohbete ait hiçbir şeye dokunulmaz.
        XCTAssertTrue(exists("projects/-w-Lumi/s2.jsonl"))
        XCTAssertTrue(exists("file-history/s2/a@v1"))
        XCTAssertTrue(exists("-w-Lumi/s2/scratchpad/notes.md", under: temporaryRoot))
        let remaining = try history()
        XCTAssertFalse(remaining.contains("sil beni"))
        XCTAssertTrue(remaining.contains("kalan"))
        XCTAssertTrue(remaining.contains("oturumsuz"))
        let ids = await service.listChats(roots: []).map(\.id)
        XCTAssertEqual(ids, ["s2"])
        // Silinen sohbetin prompt'ları toplu yüklemede history'den geri gelmez.
        let imported = await service.importAll(knownSessions: [], roots: []) { _ in }
        XCTAssertEqual(Set(imported.map(\.text)), ["kalan", "oturumsuz"])
    }

    func testDeleteWorksWhenOnlyTheTranscriptExists() async throws {
        try transcript("s1", [user("u1", "yalnız", session: "s1")])
        let service = makeService()
        let listed = await service.listChats(roots: [])
        let chat = try XCTUnwrap(listed.first)

        try await service.deleteChat(chat)

        XCTAssertFalse(exists("projects/-w-Lumi/s1.jsonl"))
    }

    func testRunningChatIsNotDeleted() async throws {
        try transcript("live", [user("u1", "a", session: "live")])
        try write(#"{"pid":111,"sessionId":"live"}"#, to: "sessions/111.json")
        let service = makeService(alivePIDs: [111])
        let listed = await service.listChats(roots: [])
        let chat = try XCTUnwrap(listed.first)

        do {
            try await service.deleteChat(chat)
            XCTFail("çalışan sohbet silinmemeli")
        } catch let error as LumiError {
            guard case .chatDeletionFailed(let detail) = error else { return XCTFail("beklenmeyen: \(error)") }
            XCTAssertTrue(detail.contains("111"))
        }
        XCTAssertTrue(exists("projects/-w-Lumi/live.jsonl"))
    }

    func testRefusesATranscriptOutsideTheProjectsRoot() async throws {
        let outside = try write("x", to: "elsewhere/s1.jsonl", under: home)
        let chat = PromptChat(
            id: "s1", title: "x", project: "x", cwd: "/", transcriptPath: outside.path, lastActivity: Date()
        )

        do {
            try await makeService().deleteChat(chat)
            XCTFail("kök dışındaki dosya silinmemeli")
        } catch let error as LumiError {
            guard case .chatDeletionFailed = error else { return XCTFail("beklenmeyen: \(error)") }
        }
        XCTAssertTrue(fileManager.fileExists(atPath: outside.path))
    }

    /// Kimlik yolla uyuşmuyorsa (bozuk girdi) hiçbir şey silinmez.
    func testRefusesWhenTheIdentifierDoesNotMatchTheTranscript() async throws {
        let log = try transcript("s1", [user("u1", "a", session: "s1")])
        let chat = PromptChat(
            id: "other", title: "x", project: "x", cwd: "/", transcriptPath: log.path, lastActivity: Date()
        )

        do {
            try await makeService().deleteChat(chat)
            XCTFail("kimliği uyuşmayan sohbet silinmemeli")
        } catch {}
        XCTAssertTrue(fileManager.fileExists(atPath: log.path))
    }
}
