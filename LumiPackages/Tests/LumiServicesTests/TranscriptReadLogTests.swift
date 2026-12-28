import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Okuma arızaları günlüğe düşer (karar 83): okuyucunun döndürdüğü değişmez,
/// aynı arıza her yoklamada yinelenmez, transkriptin içeriği yazılmaz.
final class TranscriptReadLogTests: XCTestCase {
    /// Günlüğe yazılanları toplar.
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []

        var messages: [String] { lock.withLock { lines } }
        func add(_ message: String) { lock.withLock { lines.append(message) } }
    }

    private var directory: URL!
    private var sink: Sink!
    private var log: TranscriptReadLog!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lumi-readlog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sink = Sink()
        self.sink = sink
        log = TranscriptReadLog { sink.add($0) }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    // MARK: - Sıklık

    func testTheSameFailureIsWrittenOnceUntilItClears() {
        log.report("k", "ilk")
        log.report("k", "yine")
        log.report("başka", "öteki")
        XCTAssertEqual(sink.messages, ["ilk", "öteki"])
        log.clear("k")
        log.report("k", "geri geldi")
        XCTAssertEqual(sink.messages, ["ilk", "öteki", "geri geldi"])
    }

    // MARK: - Claude transkripti

    private func setReadable(_ isReadable: Bool, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: isReadable ? 0o644 : 0o000], ofItemAtPath: url.path)
    }

    /// İzni olmayan dosya: her yoklamada aynı arıza.
    func testAnUnreadableTranscriptIsLoggedOnceAndReadsAsEmpty() throws {
        let unreadable = try file("oturum.jsonl", "{}\n")
        try setReadable(false, unreadable)
        for _ in 0..<3 {
            let read = TranscriptTail.readLines(unreadable, from: 0, index: 0, log: log)
            XCTAssertTrue(read.lines.isEmpty)
            XCTAssertEqual(read.offset, 0)
        }
        XCTAssertEqual(sink.messages.count, 1)
        XCTAssertEqual(sink.messages.first?.contains("oturum.jsonl"), true)
    }

    func testAMissingTranscriptIsNotAFailure() {
        let read = TranscriptTail.readLines(directory.appendingPathComponent("yok.jsonl"), from: 0, index: 0, log: log)
        XCTAssertTrue(read.lines.isEmpty)
        XCTAssertEqual(sink.messages, [])
    }

    func testAReadableTranscriptClearsTheFailure() throws {
        let transcript = try file("oturum.jsonl", "{}\n")
        try setReadable(false, transcript)
        _ = TranscriptTail.readLines(transcript, from: 0, index: 0, log: log)
        try setReadable(true, transcript)
        XCTAssertEqual(TranscriptTail.readLines(transcript, from: 0, index: 0, log: log).lines.count, 1)
        try setReadable(false, transcript)
        _ = TranscriptTail.readLines(transcript, from: 0, index: 0, log: log)
        XCTAssertEqual(sink.messages.count, 2, "düzelip yeniden bozulan okuma yine yazılır")
    }

    func testALineThatIsNotJSONIsSkippedAndLoggedWithoutItsText() throws {
        let transcript = try file("oturum.jsonl", #"{"type":"user","uuid":"u1","message":{"content":"merhaba"}}"# + "\nGİZLİ yarım satır\n[1,2]\n")
        for _ in 0..<2 {
            let lines = TranscriptTail.readLines(transcript, from: 0, index: 0, log: log).lines
            let records = TerminalChatTranscriptSource.decode(lines, file: transcript, sessionID: "s", repoPath: "/repo", log: log)
            XCTAssertEqual(records.map(\.id), ["u1"], "öteki satırlar yine okunur")
        }
        XCTAssertEqual(sink.messages.count, 1, "dosya başına bir kez")
        XCTAssertEqual(sink.messages.first?.contains("oturum.jsonl"), true)
        XCTAssertEqual(sink.messages.first?.contains("GİZLİ"), false)
    }

    // MARK: - Codex rollout'u

    private static let meta = #"{"timestamp":"2026-12-28T10:00:00.000Z","ordinal":0,"type":"session_meta","payload":{"id":"t","cwd":"/work","history_mode":"paginated"}}"#
    private static let said = #"{"timestamp":"2026-12-28T10:00:01.000Z","ordinal":1,"type":"event_msg","payload":{"type":"item_completed","item":{"type":"AgentMessage","id":"m1","content":[{"type":"Text","text":"tamam"}],"phase":"final_answer"}}}"#
    private static let broken = #"{"timestamp":"2026-12-28T10:00:02.000Z","ordinal":2,"type":"event_msg","payload":{"type":"item_completed","item":{"type":"AgentMessage","id":"m2","content":[{"type":"Text","text":"GİZLİ yarım"#

    func testARolloutLineThatIsNotJSONIsSkippedAndLogged() throws {
        let rollout = try file("rollout.jsonl", [Self.meta, Self.said, Self.broken, ""].joined(separator: "\n"))
        var decoder = CodexRolloutDecoder(cwd: "/work")
        let read = CodexRolloutReader.read(rollout, sessionID: "t", from: .init(), decoder: &decoder, log: log)
        XCTAssertEqual(read.records.map(\.parts), [[.text("tamam")]])
        XCTAssertEqual(read.position.index, 3, "bozuk satır da okunmuş sayılır")
        XCTAssertEqual(sink.messages.count, 1)
        XCTAssertEqual(sink.messages.first?.contains("rollout.jsonl"), true)
        XCTAssertEqual(sink.messages.first?.contains("GİZLİ"), false)
    }

    func testARolloutThatCannotBeOpenedIsLoggedOnce() {
        let missing = directory.appendingPathComponent("rollout-yok.jsonl")
        var decoder = CodexRolloutDecoder(cwd: "/work")
        for _ in 0..<3 {
            let read = CodexRolloutReader.read(missing, sessionID: "t", from: .init(offset: 10, index: 2), decoder: &decoder, log: log)
            XCTAssertTrue(read.records.isEmpty)
            XCTAssertEqual(read.position, .init(offset: 10, index: 2), "kalınan yer değişmez")
        }
        XCTAssertNil(CodexRolloutReader.header(of: missing, log: log))
        XCTAssertEqual(sink.messages.count, 1)
        XCTAssertEqual(sink.messages.first?.contains("rollout-yok.jsonl"), true)
    }
}
