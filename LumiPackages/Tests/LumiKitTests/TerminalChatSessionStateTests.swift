import XCTest
@testable import LumiKit

/// Karar 211: transkriptten kuyruk, izin modu, context ve geri sarma.
final class TerminalChatSessionStateTests: XCTestCase {
    private let line = TranscriptLineLocation(transcriptPath: "/t.jsonl", sessionID: "sid", offset: 0, length: 1)

    private func records(_ lines: [String]) throws -> [TerminalTranscriptRecord] {
        try lines.enumerated().compactMap { index, json in
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], json)
            return TerminalTranscriptRecordDecoder.decode(object, index: index, line: line, fallbackCwd: "/repo")
        }
    }

    private func prompt(_ id: String, parent: String, _ text: String) -> String {
        #"{"type":"user","uuid":"\#(id)","parentUuid":"\#(parent)","message":{"content":"\#(text)"}}"#
    }

    private func reply(_ id: String, _ text: String, tokens: Int = 0) -> String {
        #"{"type":"assistant","uuid":"\#(id)","message":{"model":"claude-opus-5-6","content":[{"type":"text","text":"\#(text)"}],"usage":{"input_tokens":2,"cache_read_input_tokens":\#(tokens),"output_tokens":8}}}"#
    }

    private func queue(_ operation: String, _ text: String? = nil) -> String {
        let content = text.map { #","content":"\#($0)""# } ?? ""
        return #"{"type":"queue-operation","operation":"\#(operation)","timestamp":"2026-12-24T11:51:32.264Z"\#(content)}"#
    }

    func testContextIsTheLastReplysUsageAndCompactionResetsIt() throws {
        var lines = [prompt("u1", parent: "p0", "a"), reply("a1", "b", tokens: 90), reply("a2", "c", tokens: 190)]
        var snapshot = TerminalChatTimeline.snapshot(from: try records(lines))
        XCTAssertEqual(snapshot.contextTokens, 200)
        XCTAssertEqual(snapshot.modelID, "claude-opus-5-6")
        lines.append(#"{"type":"system","subtype":"compact_boundary","uuid":"c","compactMetadata":{"trigger":"manual","preTokens":200,"postTokens":30}}"#)
        snapshot = TerminalChatTimeline.snapshot(from: try records(lines))
        XCTAssertEqual(snapshot.contextTokens, 30)
    }

    func testPermissionModeFollowsTheTranscript() throws {
        let snapshot = TerminalChatTimeline.snapshot(from: try records([
            #"{"type":"permission-mode","permissionMode":"default"}"#, #"{"type":"permission-mode","permissionMode":"plan"}"#,
        ]))
        XCTAssertEqual(snapshot.permissionMode, .plan)
    }

    // MARK: - Kuyruk

    func testQueueFollowsEnqueueDequeueAndRemove() throws {
        var lines = [queue("enqueue", "bir"), queue("enqueue", "<task-notification>x"), queue("enqueue", "iki"), queue("enqueue", "üç")]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: try records(lines)).queue, ["bir", "iki", "üç"], "bildirim gösterilmez")
        lines += [queue("dequeue"), queue("dequeue"), queue("remove", "üç")]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: try records(lines)).queue, ["iki"], "bildirim de sırasını harcar")
    }

    func testPoppedMessagesLeaveTheQueueAndAreReported() throws {
        let snapshot = TerminalChatTimeline.snapshot(from: try records([
            queue("enqueue", "bir"), queue("enqueue", "iki"), queue("popAll", "bir"), queue("popAll", "iki"),
        ]))
        XCTAssertEqual(snapshot.queue, [])
        XCTAssertEqual(snapshot.popped, ["bir", "iki"])
    }

    /// Terminalden önce kuyruğa girmiş mesajı teslim edecek süreç yoktur.
    func testQueueFromAnEarlierProcessIsNotShown() throws {
        let kayit = try records([queue("enqueue", "eski")])
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: kayit, liveSince: .distantFuture).queue, [])
    }

    // MARK: - Geri sarma

    /// Aynı kayıttan ikinci kez devam eden mesaj, öncekini ve sonrasını terk eder.
    func testMessageBranchingFromTheSameParentDropsTheAbandonedTurns() throws {
        let snapshot = TerminalChatTimeline.snapshot(from: try records([
            prompt("u1", parent: "p0", "bir"), reply("a1", "cevap 1"),
            prompt("u2", parent: "a1", "iki"), reply("a2", "cevap 2"),
            prompt("u3", parent: "a2", "üç"), reply("a3", "cevap 3"),
            prompt("u4", parent: "a1", "iki düzeltildi"), reply("a4", "cevap 4"),
        ]))
        XCTAssertEqual(snapshot.entries.map(\.id), ["u1", "a1", "u4", "a4"])
    }

    /// Paralel araç sonuçları aynı kayıttan dallanır; bu geri sarma değildir.
    func testParallelToolResultsAreNotARewind() throws {
        func result(_ id: String, _ tool: String) -> String {
            #"{"type":"user","uuid":"\#(id)","parentUuid":"a1","message":{"content":[{"type":"tool_result","tool_use_id":"\#(tool)","content":"ok"}]}}"#
        }
        let snapshot = TerminalChatTimeline.snapshot(from: try records([
            prompt("u1", parent: "p0", "bir"),
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{}},{"type":"tool_use","id":"t2","name":"Bash","input":{}}]}}"#,
            result("r1", "t1"), result("r2", "t2"), reply("a2", "bitti"),
        ]))
        XCTAssertEqual(snapshot.entries.count, 3)
        XCTAssertEqual(snapshot.entries[1].tools.map(\.output), ["ok", "ok"])
    }

    func testLocalRewindDropsRowsAndLaterRecordsStillAttach() throws {
        var builder = TerminalChatTimelineBuilder()
        builder.add(try records([
            prompt("u1", parent: "p0", "bir"), reply("a1", "cevap"),
            prompt("u2", parent: "a1", "iki"),
            #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}"#,
        ]))
        builder.rewind(toEntryID: "u2")
        XCTAssertEqual(builder.snapshot().entries.map(\.id), ["u1", "a1"])
        builder.add(try records([
            #"{"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"geç sonuç"}]}}"#,
            prompt("u3", parent: "a1", "yeni"),
        ]))
        XCTAssertEqual(builder.snapshot().entries.map(\.id), ["u1", "a1", "u3"], "düşen satırın geç sonucu yok sayılır")
    }

    func testEditResultCarriesItsDiffToTheToolCall() throws {
        let snapshot = TerminalChatTimeline.snapshot(from: try records([
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/r/a.txt"}}]}}"#,
            #"{"type":"user","uuid":"u2","toolUseResult":{"filePath":"/r/a.txt","structuredPatch":[{"oldStart":1,"newStart":1,"lines":["-a","+b"]}]},"message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#,
        ]))
        let diff = snapshot.entries.first?.tools.first?.diff
        XCTAssertEqual(diff?.additions, 1)
        XCTAssertEqual(diff?.deletions, 1)
    }
}
