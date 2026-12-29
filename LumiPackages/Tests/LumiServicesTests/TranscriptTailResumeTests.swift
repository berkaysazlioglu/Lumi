import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 207: transkript kuyruğu kalınan yerden sürdürülür; dosya kısalırsa
/// baştan okunur; büyümeyen dosya olay doğurmaz.
final class TranscriptTailResumeTests: XCTestCase {
    private var file: URL!

    override func setUpWithError() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lumi-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("transcript.jsonl")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private struct Step: Sendable, Equatable {
        let lines: [String]
        let isSnapshot: Bool
        let position: TranscriptTail.Position
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: file)
    }

    private func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func steps(resumingAt start: TranscriptTail.Position?) -> AsyncStream<Step> {
        TranscriptTail.stream(file: TranscriptFile(file), pollInterval: .milliseconds(15), resumingAt: start) { lines, isSnapshot, position, _ in
            // Boş olmayan her okuma ve ilk anlık görüntü bildirilir.
            guard isSnapshot || !lines.isEmpty else { return nil }
            return Step(lines: lines.map { String(decoding: $0.data, as: UTF8.self) }, isSnapshot: isSnapshot, position: position)
        }
    }

    private func first(_ count: Int, of stream: AsyncStream<Step>) async -> [Step] {
        var result: [Step] = []
        for await step in stream {
            result.append(step)
            if result.count == count { break }
        }
        return result
    }

    func testFreshStreamStartsWithASnapshotAndReportsThePosition() async throws {
        try write("one\ntwo\n")
        let steps = await first(1, of: steps(resumingAt: nil))
        XCTAssertEqual(steps, [Step(lines: ["one", "two"], isSnapshot: true, position: .init(offset: 8, index: 2))])
    }

    func testResumedStreamYieldsOnlyLinesAfterThePosition() async throws {
        try write("one\ntwo\nthree\n")
        let steps = await first(1, of: steps(resumingAt: .init(offset: 8, index: 2)))
        XCTAssertEqual(steps, [Step(lines: ["three"], isSnapshot: false, position: .init(offset: 14, index: 3))])
    }

    /// Sürdürme noktasında yeni satır yoksa olay yok; satır eklenince yalnız o gelir.
    func testResumeWithNothingNewWaitsForGrowth() async throws {
        try write("one\ntwo\n")
        let stream = steps(resumingAt: .init(offset: 8, index: 2))
        let file = try XCTUnwrap(self.file)
        Task.detached {
            try? await Task.sleep(for: .milliseconds(120))
            if let handle = try? FileHandle(forWritingTo: file) {
                try? handle.seekToEnd()
                try? handle.write(contentsOf: Data("late\n".utf8))
                try? handle.close()
            }
        }
        let steps = await first(1, of: stream)
        XCTAssertEqual(steps, [Step(lines: ["late"], isSnapshot: false, position: .init(offset: 13, index: 3))])
    }

    /// Dosya sürdürme noktasından kısaysa (yeniden yazılmış) baştan okunur.
    func testShorterFileRestartsWithASnapshot() async throws {
        try write("new\n")
        let steps = await first(1, of: steps(resumingAt: .init(offset: 500, index: 40)))
        XCTAssertEqual(steps, [Step(lines: ["new"], isSnapshot: true, position: .init(offset: 4, index: 1))])
    }

    /// Yarım son satır bekletilir; tamamlanınca tek satır olarak gelir.
    func testPartialLastLineIsDeliveredOnceComplete() async throws {
        try write("one\npart")
        let stream = steps(resumingAt: nil)
        let file = try XCTUnwrap(self.file)
        Task.detached {
            try? await Task.sleep(for: .milliseconds(100))
            if let handle = try? FileHandle(forWritingTo: file) {
                try? handle.seekToEnd()
                try? handle.write(contentsOf: Data("ial\n".utf8))
                try? handle.close()
            }
        }
        let steps = await first(2, of: stream)
        XCTAssertEqual(steps.map(\.lines), [["one"], ["partial"]])
        XCTAssertEqual(steps.last?.position, .init(offset: 12, index: 2))
    }

    func testMissingFileIsAnEmptySnapshot() async {
        let steps = await first(1, of: steps(resumingAt: nil))
        XCTAssertEqual(steps, [Step(lines: [], isSnapshot: true, position: .init())])
    }

    func testFileSizeOfMissingFileIsZero() {
        XCTAssertEqual(TranscriptTail.fileSize(file), 0)
    }

    /// Terminal chat kaynağı: sürdürülen akış `.append` ile başlar ve yeri taşır.
    func testTerminalChatSourceResumesWithAppend() async throws {
        let home = file.deletingLastPathComponent()
        let source = TerminalChatTranscriptSource(home: home, pollInterval: .milliseconds(15))
        let transcript = TranscriptChatSource.transcriptURL(home: home, sessionID: "sid", repoPath: "/repo")
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        let first = #"{"type":"user","uuid":"u1","message":{"role":"user","content":"selam"}}"# + "\n"
        let second = #"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"text","text":"merhaba"}]}}"# + "\n"
        try Data(first.utf8).write(to: transcript)

        var snapshot: TerminalChatTranscriptUpdate?
        for await update in source.updates(.claude("sid", in: "/repo"), resumingAt: nil) {
            snapshot = update
            break
        }
        guard case .snapshot(let records)? = snapshot?.event else { return XCTFail("anlık görüntü bekleniyordu") }
        XCTAssertEqual(records.map(\.id), ["u1"])
        let cursor = try XCTUnwrap(snapshot?.cursor)
        XCTAssertEqual(cursor.offset, UInt64(first.utf8.count))

        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(second.utf8))
        try handle.close()

        var resumed: TerminalChatTranscriptUpdate?
        for await update in source.updates(.claude("sid", in: "/repo"), resumingAt: cursor) {
            resumed = update
            break
        }
        guard case .append(let appended)? = resumed?.event else { return XCTFail("ek bekleniyordu") }
        XCTAssertEqual(appended.map(\.id), ["a1"], "önceki satır yeniden okunmaz")
        XCTAssertEqual(resumed?.cursor?.offset, UInt64(first.utf8.count + second.utf8.count))
    }
}
