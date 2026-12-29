import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Claude transkripti claude'un KENDİ çalışma dizininin klasörüne yazar; terminalin
/// klasöründen farklı olabilir (elle `cd` edilip başlatılan claude). Dosya beklenen
/// klasörde yoksa oturum kimliğiyle öteki proje klasörlerinde bulunur.
final class TranscriptFileLocationTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lumi-location-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private static func line(_ id: String) -> String {
        #"{"type":"assistant","uuid":"\#(id)","message":{"role":"assistant","content":[{"type":"text","text":"\#(id)"}]}}"# + "\n"
    }

    @discardableResult
    private func write(_ ids: [String], cwd: String, session: String = "sid") throws -> URL {
        let file = TranscriptChatSource.transcriptURL(home: home, sessionID: session, repoPath: cwd)
        try write(ids, to: file)
        return file
    }

    private func write(_ ids: [String], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(ids.map(Self.line).joined().utf8).write(to: file)
    }

    private func source() -> TerminalChatTranscriptSource {
        TerminalChatTranscriptSource(home: home, environment: [:], pollInterval: .milliseconds(15))
    }

    /// Beklenen kimliği taşıyan ilk olaya kadar okur.
    private func updates(
        _ reference: TerminalChatTranscriptReference, until id: String, resumingAt cursor: TerminalChatTranscriptCursor? = nil
    ) async -> (ids: [String], last: TerminalChatTranscriptUpdate?) {
        let stream = source().updates(reference, resumingAt: cursor)
        let reading = Task { () -> (ids: [String], last: TerminalChatTranscriptUpdate?) in
            var ids: [String] = []
            for await update in stream {
                switch update.event {
                case .snapshot(let records): ids = records.map(\.id)
                case .append(let records): ids += records.map(\.id)
                }
                if ids.contains(id) { return (ids, update) }
            }
            return (ids, nil)
        }
        let deadline = Task { try? await Task.sleep(for: .seconds(5)); reading.cancel() }
        defer { deadline.cancel() }
        return await reading.value
    }

    func testTranscriptOfAClaudeStartedInAnotherDirectoryIsFollowed() async throws {
        try write(["başka"], cwd: "/w/Unity", session: "öteki-oturum")
        try write(["a1"], cwd: "/w")
        let read = await updates(.claude("sid", in: "/w/Unity"), until: "a1")
        XCTAssertEqual(read.ids, ["a1"])
        XCTAssertNotNil(read.last)
    }

    /// Chat, ilk mesajdan (dosya doğmadan) önce açılmıştır.
    func testTranscriptThatAppearsLaterElsewhereIsPickedUp() async throws {
        let home = self.home!
        let writing = Task {
            try await Task.sleep(for: .milliseconds(120))
            let file = TranscriptChatSource.transcriptURL(home: home, sessionID: "sid", repoPath: "/w")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(Self.line("a1").utf8).write(to: file)
        }
        let read = await updates(.claude("sid", in: "/w/Unity"), until: "a1")
        try await writing.value
        XCTAssertEqual(read.ids, ["a1"])
    }

    func testTheTerminalsOwnDirectoryWins() async throws {
        try write(["eski"], cwd: "/w")
        try write(["a1"], cwd: "/w/Unity")
        let read = await updates(.claude("sid", in: "/w/Unity"), until: "a1")
        XCTAssertEqual(read.ids, ["a1"])
    }

    func testReadingResumesInTheLocatedFile() async throws {
        let file = try write(["a1"], cwd: "/w")
        let first = await updates(.claude("sid", in: "/w/Unity"), until: "a1")
        let cursor = try XCTUnwrap(first.last?.cursor)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(Self.line("a2").utf8))
        try handle.close()
        let second = await updates(.claude("sid", in: "/w/Unity"), until: "a2", resumingAt: cursor)
        XCTAssertEqual(second.ids, ["a2"], "önceki satır yeniden okunmaz")
    }

    /// Alt ajanın dosyası oturumun gerçek klasörünün altındadır.
    func testSubagentIsReadNextToTheLocatedSession() async throws {
        let session = try write(["a1"], cwd: "/w")
        let line = Self.line("alt").replacingOccurrences(of: #""type":"assistant","uuid""#, with: #""type":"assistant","isSidechain":true,"uuid""#)
        let file = session.deletingPathExtension().appendingPathComponent("subagents/agent-x1.jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(line.utf8).write(to: file)
        let read = await updates(.claude("sid", in: "/w/Unity").subagent("x1"), until: "alt")
        XCTAssertEqual(read.ids, ["alt"])
    }

    /// Telefon chat'i, `read_terminal` ve bildirim metni aynı dosyayı bulur.
    func testPhoneChatAndTailReadFindTheSameFile() async throws {
        try write(["a1"], cwd: "/w")
        let source = TranscriptChatSource(home: home, pollInterval: .milliseconds(15))
        XCTAssertEqual(source.tailMessages(sessionID: "sid", repoPath: "/w/Unity").map(\.id), ["a1"])
        for await event in source.stream(sessionID: "sid", repoPath: "/w/Unity") {
            guard case .snapshot(let messages) = event else { return XCTFail("anlık görüntü bekleniyordu") }
            XCTAssertEqual(messages.map(\.id), ["a1"])
            break
        }
    }
}
