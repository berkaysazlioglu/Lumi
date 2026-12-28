import Foundation
import XCTest
@testable import LumiKit

/// Claude Code 2.1.3xx'in transkripte yazdığı, çözücünün eksik okuduğu
/// biçimler. Örnekler uydurmadır; şekilleri gerçek kayıtlardandır.
final class ClaudeTranscriptShapeTests: XCTestCase {
    private func decode(_ json: String) throws -> TerminalTranscriptRecord? {
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let line = TranscriptLineLocation(transcriptPath: "/t/s.jsonl", sessionID: "sid", offset: 0, length: 1)
        return TerminalTranscriptRecordDecoder.decode(record, index: 0, line: line, fallbackCwd: "/repo")
    }

    private func parts(_ json: String) throws -> [TerminalTranscriptRecord.Part] {
        try XCTUnwrap(decode(json)).parts
    }

    private func shellResult(_ files: String) throws -> TerminalChatToolResult {
        let parts = try parts(#"""
        {"type":"user","uuid":"r","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]},"toolUseResult":{"stdout":"","bashEditDiff":{"files":[\#(files)],"moreFiles":0}}}
        """#)
        guard case .toolResult(let result) = parts.first else {
            XCTFail("araç sonucu bekleniyordu")
            return TerminalChatToolResult(toolUseID: "")
        }
        return result
    }

    private func texts(_ parts: [TerminalTranscriptRecord.Part]) -> [String] {
        parts.compactMap { if case .text(let text) = $0 { text } else { nil } }
    }

    private func alerts(_ parts: [TerminalTranscriptRecord.Part]) -> [TerminalChatAlert] {
        parts.compactMap { if case .alert(let alert) = $0 { alert } else { nil } }
    }

    private static let failedTurn = TerminalTranscriptRecord.Part.turn(.ended(outcome: .failed, durationMs: nil))

    // MARK: - Komutun sildiği dosya

    func testFilesRemovedByACommandAreDeletions() throws {
        let gone = #"[{"oldStart":1,"oldLines":2,"newStart":0,"newLines":0,"lines":["-bir","-iki"]}]"#
        let result = try shellResult(#"""
        {"filePath":"/repo/eski.txt","hunks":\#(gone),"deleted":true},{"filePath":"/repo/ikili.bin","hunks":[],"deleted":true},{"filePath":"/repo/bos","hunks":[]}
        """#)
        XCTAssertEqual(result.changes.map(\.path), ["/repo/eski.txt", "/repo/ikili.bin"], "satırı bilinmeyen silme de silmedir")
        XCTAssertEqual(result.changes.map(\.kind), [.deleted, .deleted])
        XCTAssertEqual(result.changes.first?.deletions, 2)
        XCTAssertNil(result.changes.last?.diff)
    }

    // MARK: - Güvenlik reddi

    /// Reddin her zaman kalan tek izi bildirimdir: kutu ve tur sonu ondan gelir.
    func testTheSafeguardsNoticeIsAFailedTurn() throws {
        let notice = try parts(#"""
        {"type":"system","subtype":"informational","level":"notice","uuid":"s1","isMeta":false,"content":"Opus 9.9's safeguards stopped the response as a precaution · send again or switch models"}
        """#)
        XCTAssertEqual(alerts(notice).map(\.tone), [.error])
        XCTAssertEqual(alerts(notice).first?.details?.hasPrefix("Opus 9.9's safeguards stopped"), true)
        XCTAssertEqual(notice.last, Self.failedTurn)
    }

    /// `stop_reason` cevabın her bloğunda yinelenir: turu blok değil, bloklardan
    /// sonra yazılan bildirim kapatır (ilk blokta kapansa kalan söz turdan kopardı).
    func testARefusedBlockDoesNotEndTheTurnItself() throws {
        XCTAssertNil(try decode(#"""
        {"type":"assistant","uuid":"a1","message":{"model":"claude-opus-9-9","stop_reason":"refusal","content":[{"type":"thinking","thinking":"","signature":"x"}]}}
        """#), "boş düşünce bloğu satır değildir")
        let partial = try parts(#"""
        {"type":"assistant","uuid":"a2","message":{"stop_reason":"refusal","content":[{"type":"text","text":"Başlıyorum"}]}}
        """#)
        XCTAssertEqual(partial, [.text("Başlıyorum")], "ret öncesi yazılan söz kalır")
    }

    /// API'nin ret kaydı bildirimle aynı cümleyi kurar: kutu tek kalır
    /// (`TerminalChatAlertTimelineTests`).
    func testTheErrorRecordOfARefusalSaysTheSameAsTheNotice() throws {
        let notice = try parts(#"""
        {"type":"system","subtype":"informational","level":"notice","uuid":"s1","content":"Opus 9.9's safeguards stopped the response as a precaution · send again"}
        """#)
        let refused = try parts(#"""
        {"type":"assistant","uuid":"a1","isApiErrorMessage":true,"error":"invalid_request","message":{"model":"<synthetic>","stop_reason":"refusal","content":[{"type":"text","text":"API Error: the model's safeguards flagged this request."}]}}
        """#)
        XCTAssertEqual(alerts(refused).first?.text, alerts(notice).first?.text)
        XCTAssertEqual(alerts(refused).first?.tone, alerts(notice).first?.tone)
    }

    func testOtherSystemNoticesStayHidden() throws {
        let hidden = [
            #"{"type":"system","subtype":"informational","level":"notice","uuid":"s1","content":"Usage limit reached · resets 3pm"}"#,
            #"{"type":"system","subtype":"informational","level":"notice","uuid":"s2","content":"Usage limit reset · continuing"}"#,
            #"{"type":"system","subtype":"informational","level":"warning","uuid":"s3","content":"Unknown command: /x. Did you mean /y?"}"#,
            #"{"type":"system","subtype":"informational","level":"info","uuid":"s4","content":"","pluginRow":{}}"#,
            #"{"type":"system","subtype":"informational","level":"warning","uuid":"s5","content":"The safeguards stopped a plugin from loading"}"#,
            #"{"type":"system","subtype":"bridge_status","uuid":"s6","content":"/remote-control is active · x","url":"https://x"}"#,
            #"{"type":"system","subtype":"scheduled_task_fire","uuid":"s7","content":"Running scheduled task","prompt":"p"}"#,
            #"{"type":"system","subtype":"api_error","uuid":"s8","level":"error","retryAttempt":1,"maxRetries":10}"#,
        ]
        for record in hidden {
            XCTAssertNil(try decode(record), record)
        }
    }

    // MARK: - Yapıştırılan metin

    func testThePastedContentEnvelopeIsRemoved() throws {
        let typed = try parts(#"""
        {"type":"user","uuid":"u1","message":{"content":"şuna bak\n<pasted_content id=\"3f2a\">\nsatır bir\nsatır iki\n</pasted_content id=\"3f2a\">\n"}}
        """#)
        XCTAssertEqual(texts(typed), ["şuna bak\nsatır bir\nsatır iki"])

        let two = try parts(#"""
        {"type":"user","uuid":"u2","message":{"content":"<pasted_content id=\"a1b2\">\nilk\n</pasted_content id=\"a1b2\">\narada\n<pasted_content id=\"c3d4\">\nikinci\n</pasted_content id=\"c3d4\">"}}
        """#)
        XCTAssertEqual(texts(two), ["ilk\narada\nikinci"])

        let queued = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"q1","attachment":{"type":"queued_command","commandMode":"prompt","prompt":"\n<pasted_content id=\"0f0f\">\ntur ortası\n</pasted_content id=\"0f0f\">\n"}}
        """#))
        XCTAssertEqual(texts(queued.parts), ["tur ortası"])
        XCTAssertTrue(queued.isSteer)
    }

    /// Yalnız Claude Code'un yazdığı biçim sökülür; kullanıcının andığı etiket metindir.
    func testOnlyTheWrittenEnvelopeIsRemoved() throws {
        let mention = "zarf `<pasted_content id=\"…\">` nasıl görünüyor?"
        XCTAssertEqual(HarnessInjectedTurn.unwrappingPastedContent(mention), mention)
        let unclosed = "<pasted_content id=\"3f2a\">\nyarım"
        XCTAssertEqual(HarnessInjectedTurn.unwrappingPastedContent(unclosed), unclosed)
        let mismatched = "<pasted_content id=\"3f2a\">\nx\n</pasted_content id=\"ffff\">"
        XCTAssertEqual(HarnessInjectedTurn.unwrappingPastedContent(mismatched), mismatched)
        XCTAssertEqual(HarnessInjectedTurn.unwrappingPastedContent("düz metin"), "düz metin")
    }

    /// Geri sarma listesi mesajın ilk satırını yazar: etiket değil, içerik.
    func testRewindRowsMatchAPastedPrompt() throws {
        let pasted = try texts(parts(#"""
        {"type":"user","uuid":"u1","message":{"content":"<pasted_content id=\"3f2a\">\nfunc ilk() {}\nfunc ikinci() {}\n</pasted_content id=\"3f2a\">\n"}}
        """#))[0]
        XCTAssertTrue(TerminalRewindScreen.matches(row: "func ilk() {}", prompt: pasted))
        XCTAssertTrue(TerminalRewindScreen.matches(row: "func ilk…", prompt: pasted))
        XCTAssertFalse(TerminalRewindScreen.matches(row: "<pasted_content id=\"3f2a\">", prompt: pasted))

        let typedFirst = try texts(parts(#"""
        {"type":"user","uuid":"u2","message":{"content":"şunu düzelt\n<pasted_content id=\"3f2a\">\nkod\n</pasted_content id=\"3f2a\">\n"}}
        """#))[0]
        XCTAssertTrue(TerminalRewindScreen.matches(row: "şunu düzelt", prompt: typedFirst))
    }

    /// Kuyruk işlemleri mesajı aynı zarfla yazar: gösterilen ve eşleşen metin aynı kalır.
    func testQueuedPastedMessagesAreShownWithoutTheEnvelope() throws {
        let content = #"\n<pasted_content id=\"3f2a\">\nbekleyen\n</pasted_content id=\"3f2a\">\n"#
        func queue(_ operation: String) -> String {
            #"{"type":"queue-operation","operation":"\#(operation)","content":"\#(content)"}"#
        }
        let enqueued = try [XCTUnwrap(decode(queue("enqueue")))]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: enqueued).queue, ["bekleyen"])
        let removed = try enqueued + [XCTUnwrap(decode(queue("remove")))]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: removed).queue, [])
    }

    // MARK: - Tur ortası görselli mesaj

    func testAMidTurnMessageKeepsItsPasteNumbers() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"q1","cwd":"/repo","sessionId":"sid","attachment":{"type":"queued_command","commandMode":"prompt","imagePasteIds":[4,5],"prompt":[{"type":"text","text":"[Image #4] [Image #5] bunlar"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AA=="}},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AA=="}}]}}
        """#))
        let images = record.parts.compactMap { if case .image(let image) = $0 { image } else { nil } }
        XCTAssertEqual(images.map(\.pasteNumber), [4, 5])
        XCTAssertFalse(images[0].candidatePaths.isEmpty)
        let entry = try XCTUnwrap(TerminalChatTimeline.entries(from: [record]).first)
        XCTAssertEqual(entry.text, "bunlar", "baştaki yer tutucular görseli gösterilen mesajda kırpılır")
    }

    // MARK: - Kuyruk

    /// İçeriksiz kayıt (komut ya da görselli mesaj) sıradaki yerini tutar ama gösterilecek metni yoktur.
    func testAnEnqueueWithoutContentIsNotAQueuedMessage() throws {
        let blank = #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-12-28T10:00:00.000Z"}"#
        let typed = #"{"type":"queue-operation","operation":"enqueue","content":"sonraki"}"#
        let dequeue = #"{"type":"queue-operation","operation":"dequeue"}"#
        let waiting = try [blank, typed].map { try XCTUnwrap(decode($0)) }
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: waiting).queue, ["sonraki"])
        let delivered = try waiting + [XCTUnwrap(decode(dequeue))]
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: delivered).queue, ["sonraki"], "teslim edilen baştaki kayıttır")
    }

    // MARK: - Yeniden başlayan süreç

    /// Claude Code, `--resume` ile dönünce önceki sürecin arka plan komutunu
    /// kendisi `stopped` diye bildirir (kayıt `SessionStart:resume`'un hemen ardındadır).
    func testTheStoppedNoticeWrittenOnResumeRetiresTheShell() throws {
        let records = try [
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-28T10:00:00.000Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"npm run dev","run_in_background":true}}]}}"#,
            #"{"type":"user","uuid":"r1","timestamp":"2026-12-28T10:00:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"started"}]},"toolUseResult":{"stdout":"","backgroundTaskId":"b7x"}}"#,
            #"{"type":"attachment","uuid":"h1","timestamp":"2026-12-28T10:05:00.000Z","attachment":{"type":"hook_success","hookEvent":"SessionStart","hookName":"SessionStart:resume","stdout":""}}"#,
        ].compactMap { try decode($0) }
        XCTAssertEqual(TerminalChatTimeline.snapshot(from: records).backgroundTasks.map(\.id), ["t1"])
        let stopped = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"n1","timestamp":"2026-12-28T10:05:01.000Z","origin":{"kind":"task-notification"},"message":{"content":"<task-notification>\n<task-id>b7x</task-id>\n<tool-use-id>t1</tool-use-id>\n<status>stopped</status>\n<summary>Background command was stopped</summary>\n</task-notification>"}}
        """#))
        let snapshot = TerminalChatTimeline.snapshot(from: records + [stopped])
        XCTAssertEqual(snapshot.backgroundTasks, [])
        XCTAssertEqual(snapshot.entries.first?.tools.first?.shell?.status, .stopped)
    }
}
