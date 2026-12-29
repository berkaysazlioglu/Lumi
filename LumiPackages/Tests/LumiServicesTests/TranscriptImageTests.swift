import Foundation
import LumiKit
import Testing
@testable import LumiServices

/// Karar 222: telefonun istediği görsel yalnız o oturumun transkriptinden gelir.
@Suite struct TranscriptImageTests {
    typealias Lock = TranscriptChatPayloadLockTests

    private func image(_ id: String) async throws -> Data? {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-image-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent(".claude/projects/\(AgentDataRoots.encodedProjectName(Lock.repo))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data((Lock.lines.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent("\(Lock.sessionID).jsonl"))
        return await TranscriptChatSource(home: home).image(sessionID: Lock.sessionID, repoPath: Lock.repo, imageID: id)
    }

    @Test func idsFromTheChatResolveToTheTranscriptCopy() async throws {
        #expect(try await image("u1#1") == Data(base64Encoded: Lock.pngBase64))
        #expect(try await image("u2#0.0") == Data(base64Encoded: Lock.toolBase64))
    }

    @Test(arguments: ["u1#0", "u1#9", "u2#0", "yok#0", "../u1#1", "/etc/passwd", "u1", "u1#-1", "u1#1.0.0", ""])
    func anythingElseIsRefused(_ id: String) async throws {
        #expect(try await image(id) == nil)
    }

    @Test func imageOnlyMessageIsShown() {
        let record: [String: Any] = ["type": "user", "uuid": "u", "message": ["content": [["type": "image", "source": [:] as [String: Any]]]]]
        #expect(ClaudeTranscriptChatDecoder().decode(record, index: 0)?.blocks == [.image(id: "u#0")])
    }
}
