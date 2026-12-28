import Foundation
import XCTest
@testable import LumiKit

/// Karar 214: Claude transkriptinin tur, düşünce, hata, görev listesi ve araç
/// sonucu ayrıntıları. Örnekler uydurmadır; şekilleri gerçek kayıtlardandır.
final class ClaudeTranscriptTurnDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> TerminalTranscriptRecord? {
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let line = TranscriptLineLocation(transcriptPath: "/t/s.jsonl", sessionID: "sid", offset: 0, length: 1)
        return TerminalTranscriptRecordDecoder.decode(record, index: 0, line: line, fallbackCwd: "/repo")
    }

    private func parts(_ json: String) throws -> [TerminalTranscriptRecord.Part] {
        try XCTUnwrap(decode(json)).parts
    }

    private func toolCall(_ name: String, _ input: String) throws -> TerminalChatToolCall {
        let parts = try parts(#"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"\#(name)","input":\#(input)}]}}"#)
        guard case .toolUse(let call) = parts.first else {
            XCTFail("araç çağrısı bekleniyordu")
            return TerminalChatToolCall(id: "", name: "", label: "")
        }
        return call
    }

    private func toolResult(_ content: String, isError: Bool = false, structured: String = "null") throws -> TerminalChatToolResult {
        let parts = try parts(#"{"type":"user","uuid":"r","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":\#(isError),"content":\#(content)}]},"toolUseResult":\#(structured)}"#)
        guard case .toolResult(let result) = parts.first else {
            XCTFail("araç sonucu bekleniyordu")
            return TerminalChatToolResult(toolUseID: "")
        }
        return result
    }

    // MARK: - Düşünce

    /// Claude'un imzasındaki alt tür alanı (protobuf zarfı).
    private func signature(_ subtype: String) -> String {
        let field: [UInt8] = [0x42, UInt8(subtype.utf8.count)] + Array(subtype.utf8)
        let metadata: [UInt8] = [0x0a, UInt8(field.count)] + field
        return Data([0x08, 0x04, 0x12, UInt8(metadata.count)] + metadata).base64EncodedString()
    }

    func testThinkingIsReasoningUnlessItsSignatureSaysNarration() throws {
        func thinking(_ signature: String) throws -> [TerminalTranscriptRecord.Part] {
            try parts(#"{"type":"assistant","uuid":"a1","timestamp":"2026-12-24T10:00:12.000Z","message":{"content":[{"type":"thinking","thinking":" planlıyorum ","signature":"\#(signature)"}]}}"#)
        }
        let end = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse("2026-12-24T10:00:12.000Z")
        let reasoning = TerminalTranscriptRecord.Part.reasoning(
            TerminalChatReasoning(id: "a1#0", text: "planlıyorum", endedAt: end)
        )
        XCTAssertEqual(try thinking(signature("thinking")), [reasoning])
        XCTAssertEqual(try thinking("bozuk imza"), [reasoning], "tanınmayan imza düşüncedir")
        XCTAssertEqual(try thinking(signature("narration")), [.narration("planlıyorum")])
        XCTAssertNil(try decode(#"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"thinking","thinking":"","signature":"x"}]}}"#))
    }

    // MARK: - Tur sınırları

    func testTurnDurationAndInterruptionNotesAreTurnEvents() throws {
        XCTAssertEqual(
            try parts(#"{"type":"system","subtype":"turn_duration","uuid":"d","durationMs":4200,"isMeta":false}"#),
            [.turn(.ended(outcome: .completed, durationMs: 4_200))]
        )
        for note in [
            "[Request interrupted by user]", "[Request interrupted by user for tool use]", "[This turn ended before it finished.]",
        ] {
            XCTAssertEqual(
                try parts(#"{"type":"user","uuid":"i","message":{"content":[{"type":"text","text":"\#(note)"}]}}"#),
                [.turn(.ended(outcome: .interrupted, durationMs: nil))], note
            )
        }
        let branch = try XCTUnwrap(decode(#"{"type":"user","uuid":"i","parentUuid":"p","message":{"content":"[Request interrupted by user]"}}"#))
        XCTAssertNil(branch.parentID, "kesme notu geri sarma sayılmaz")
    }

    func testMessagesDeliveredMidTurnAreSteers() throws {
        let steer = try XCTUnwrap(decode(#"{"type":"attachment","uuid":"q","attachment":{"type":"queued_command","prompt":"şunu da","commandMode":"prompt"}}"#))
        XCTAssertTrue(steer.isSteer)
        XCTAssertEqual(steer.parts, [.text("şunu da")])
        XCTAssertNil(try decode(#"{"type":"attachment","uuid":"q","attachment":{"type":"queued_command","isMeta":true,"prompt":"harness hatırlatması","commandMode":"prompt"}}"#))
        let plain = try XCTUnwrap(decode(#"{"type":"user","uuid":"u","message":{"content":"selam"}}"#))
        XCTAssertFalse(plain.isSteer)
    }

    /// Ajan çalışırken biten alt ajanın raporu `attachment`'ta gelir.
    func testAHandbackDeliveredMidTurnCarriesItsReport() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"q","attachment":{"type":"queued_command","isMeta":true,"commandMode":"prompt",
         "prompt":"<agent-message from=\"x\">…</agent-message>",
         "origin":{"kind":"peer","senderTaskId":"task-7","handback":true,"handbackReportText":"## Bitti"}}}
        """#))
        XCTAssertEqual(record.parts, [.taskUpdate(TerminalChatTaskUpdate(taskID: "task-7", report: "## Bitti"))])
    }

    func testTheActualToolStartIsCarried() throws {
        XCTAssertEqual(
            try parts(#"{"type":"call-started","sessionId":"s","timestamp":"2026-12-24T10:00:12.000Z","toolUseId":"t1","name":"Bash","input":{}}"#),
            [.toolStarted(id: "t1")]
        )
    }

    // MARK: - Hatalar

    private func failure(_ text: String, error: String, status: String = "null") throws -> TerminalChatAlert {
        let parts = try parts(#"""
        {"type":"assistant","uuid":"x","timestamp":"2026-12-24T10:00:00.000Z","isApiErrorMessage":true,"error":"\#(error)","apiErrorStatus":\#(status),
         "message":{"model":"<synthetic>","content":[{"type":"text","text":"\#(text)"}]}}
        """#)
        XCTAssertEqual(parts.last, .turn(.ended(outcome: .failed, durationMs: nil)))
        guard case .alert(let alert) = parts.first else {
            XCTFail("bildirim bekleniyordu")
            return TerminalChatAlert(tone: .info, text: "")
        }
        return alert
    }

    func testAPIErrorsBecomeAlertsInPlainWords() throws {
        let lost = try failure("API Error: Connection lost mid-response.", error: "server_error")
        XCTAssertEqual(lost.text, "Claude couldn't finish this response: Connection lost mid-response.")
        XCTAssertEqual(lost.tone, .error)
        XCTAssertNil(lost.details, "cümlede alıntılanan söz tekrarlanmaz")

        let long = try failure("API Error: " + String(repeating: "x", count: 400), error: "server_error")
        XCTAssertEqual(long.text, "Claude couldn't finish this response. Open Details for more information.")
        XCTAssertEqual(long.details?.count, 400)

        XCTAssertEqual(try failure("Login expired · Please run /login", error: "authentication_failed").text, "Claude is not signed in.")
        XCTAssertEqual(try failure("Prompt is too long", error: "invalid_request").text, "Context is full.")
        XCTAssertEqual(
            try failure("API Error: Overloaded", error: "server_error", status: "529").text,
            "Claude couldn't respond because the service is busy. Pick another model, or wait a little and send again."
        )
        XCTAssertEqual(
            try failure("API Error: Opus's safeguards flagged this session", error: "invalid_request").text,
            "Claude stopped this response after a safety check. Review your request and send again."
        )
    }

    func testUsageLimitNamesTheWindowAndTheResetTime() throws {
        // 10:00Z = İstanbul'da 13:00; "3:10pm" aynı günün 15:10'u.
        let session = try failure("You've hit your 5-hour limit · resets 3:10pm (Europe/Istanbul)", error: "rate_limit", status: "429")
        XCTAssertEqual(session.text, "Claude hit its session limit.")
        XCTAssertEqual(session.tone, .warning)
        XCTAssertEqual(session.usageLimit?.name, "session")
        XCTAssertEqual(session.usageLimit?.resetsAt, try Date("2026-12-24T12:10:00Z", strategy: .iso8601))

        let night = try failure("You've hit your 5-hour limit · resets 1:20am (Europe/Istanbul)", error: "rate_limit", status: "429")
        XCTAssertEqual(night.usageLimit?.resetsAt, try Date("2026-12-24T22:20:00Z", strategy: .iso8601), "geçmiş saat yarınındır")

        let weekly = try failure("You've hit your weekly limit · resets Dec 27 at 3pm (UTC)", error: "rate_limit", status: "429")
        XCTAssertEqual(weekly.text, "Claude hit its weekly limit.")
        XCTAssertEqual(weekly.usageLimit?.resetsAt, try Date("2026-12-27T15:00:00Z", strategy: .iso8601))

        let bare = try failure("You've hit your limit", error: "rate_limit", status: "429")
        XCTAssertEqual(bare.text, "Claude hit its usage limit.")
        XCTAssertNil(bare.usageLimit?.resetsAt)
        XCTAssertEqual(
            ClaudeUsageLimitLine.parse("Claude AI usage limit reached|1798117356", now: nil)?.resetsAt,
            Date(timeIntervalSince1970: 1_798_117_356)
        )
        XCTAssertNil(ClaudeUsageLimitLine.parse("API Error: throttled", now: nil))
    }

    func testTheResumeFillerIsNotAnAnswer() throws {
        XCTAssertNil(try decode(#"{"type":"assistant","uuid":"x","message":{"model":"<synthetic>","content":[{"type":"text","text":"No response requested."}]}}"#))
    }

    // MARK: - Araç çağrıları

    func testCallsCarryCategoryServerAndSummary() throws {
        let bash = try toolCall("Bash", #"{"command":"swift test","description":"Run the parser tests"}"#)
        XCTAssertEqual(bash.category, .command)
        XCTAssertEqual(bash.summary, "Run the parser tests")
        XCTAssertFalse(bash.isFinished)
        let mcp = try toolCall("mcp__linear__list_issues", #"{"team":"Core","limit":5}"#)
        XCTAssertEqual(mcp.category, .mcp)
        XCTAssertEqual(mcp.server, "linear")
        XCTAssertEqual(mcp.name, "list_issues")
        XCTAssertEqual(mcp.label, "limit: 5, team: Core")
        XCTAssertEqual(try toolCall("mcp__claude-in-chrome__navigate", #"{"url":"https://a.b"}"#).category, .browser)
        let question = try toolCall("AskUserQuestion", #"{"questions":[{"question":"Hangi renk?","options":[]}]}"#)
        XCTAssertEqual(question.label, "Hangi renk?")
        XCTAssertTrue(TerminalChatToolSummary.isQuestion(question))
    }

    func testToolNamesMapToCategories() {
        let expected: [(String, TerminalChatToolCategory)] = [
            ("Read", .read), ("Grep", .search), ("Glob", .search), ("Edit", .fileChange), ("Write", .fileChange),
            ("apply_patch", .fileChange), ("exec_command", .command), ("WebSearch", .webSearch), ("WebFetch", .webFetch),
            ("Task", .subagent), ("TodoWrite", .plan), ("update_plan", .plan), ("list_dir", .listFiles), ("Skill", .other),
        ]
        for (name, category) in expected {
            XCTAssertEqual(TerminalChatToolCategory.of(toolName: name, server: nil), category, name)
        }
        XCTAssertEqual(TerminalChatToolCategory.of(toolName: "read", server: "files"), .mcp)
    }

    func testTaskToolsBecomeListsAndEdits() throws {
        let list = try parts(#"""
        {"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"TodoWrite","input":{"todos":[
          {"content":"Oku","status":"completed","activeForm":"Okuyor"},{"content":"Yaz","status":"in_progress"}]}}]}}
        """#)
        XCTAssertEqual(list, [.taskList(TerminalChatTaskList(items: [
            .init(id: "Oku#0", text: "Oku", activeText: "Okuyor", status: .completed),
            .init(id: "Yaz#0", text: "Yaz", status: .inProgress),
        ]), callID: "t1")])

        func edit(_ name: String, _ input: String) throws -> TerminalChatTaskEdit? {
            let parts = try parts(#"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"t1","name":"\#(name)","input":\#(input)}]}}"#)
            guard case .taskEdit(let edit, _) = parts.first else { return nil }
            return edit
        }
        XCTAssertEqual(try edit("TaskCreate", #"{"subject":"Oku","description":"…"}"#), .create(text: "Oku", activeText: nil))
        XCTAssertEqual(
            try edit("TaskUpdate", #"{"taskId":"3","status":"in_progress"}"#),
            .update(taskID: "3", status: .inProgress, text: nil, activeText: nil)
        )
        XCTAssertEqual(try edit("TaskUpdate", #"{"taskId":"3","status":"deleted"}"#), .delete(taskID: "3"))
        XCTAssertEqual(try toolResult(#""Task #4 created successfully: Oku""#).createdTaskID, "4")
        XCTAssertEqual(try toolResult(#""ok""#, structured: #"{"task":{"id":"9","subject":"Oku"}}"#).createdTaskID, "9")
    }

    // MARK: - Araç sonuçları

    func testExitCodeLeavesTheOutput() throws {
        let failed = try toolResult(#""Exit code 127\nzsh: command not found""#, isError: true)
        XCTAssertEqual(failed.exitCode, 127)
        XCTAssertEqual(failed.output, "zsh: command not found")
        XCTAssertTrue(failed.isError)
        XCTAssertEqual(try toolResult(#""<tool_use_error>File not found</tool_use_error>""#, isError: true).output, "File not found")
        XCTAssertNil(try toolResult(#""Exit code 0 yazıyor""#).exitCode, "yalnız hata sonucunda aranır")
    }

    func testRejectedAndCutCallsAreInterruptedNotFailed() throws {
        let rejected = try toolResult(
            #""The user doesn't want to proceed with this tool use. The tool use was rejected. STOP what you are doing.""#, isError: true
        )
        XCTAssertTrue(rejected.isInterrupted)
        XCTAssertFalse(rejected.isError)
        XCTAssertEqual(rejected.output, "")
        let answered = try toolResult(
            #""The user doesn't want to proceed with this tool use. To tell you how to proceed, the user said:\nönce testi yaz""#, isError: true
        )
        XCTAssertEqual(answered.output, "önce testi yaz")
        XCTAssertTrue(try toolResult(#""[Tool call interrupted: the session ended…]""#, isError: true).isInterrupted)
        XCTAssertTrue(try toolResult(#""yarım""#, structured: #"{"stdout":"yarım","interrupted":true}"#).isInterrupted)
    }

    func testEditedFilesComeFromTheStructuredResult() throws {
        let patch = #"[{"oldStart":3,"oldLines":1,"newStart":3,"newLines":2,"lines":["-eski","+yeni","+satır"]}]"#
        let edit = try toolResult(#""ok""#, structured: #"{"filePath":"/repo/a.swift","oldString":"eski","newString":"yeni","structuredPatch":\#(patch)}"#)
        XCTAssertEqual(edit.changes.map(\.path), ["/repo/a.swift"])
        XCTAssertEqual(edit.changes.map(\.kind), [.edited])
        XCTAssertEqual(edit.changes.first?.additions, 2)
        XCTAssertEqual(edit.changes.first?.diff, edit.diff)

        let write = try toolResult(#""ok""#, structured: #"{"type":"create","filePath":"/repo/b.txt","content":"bir\niki\n","structuredPatch":[]}"#)
        XCTAssertEqual(write.changes.map(\.kind), [.added])
        XCTAssertEqual(write.changes.first?.additions, 2)

        let shell = try toolResult(#""ok""#, structured: #"""
        {"stdout":"","bashEditDiff":{"files":[{"filePath":"/repo/c","hunks":\#(patch)},{"filePath":"/repo/d","hunks":\#(patch),"created":true},{"filePath":"/repo/e","hunks":[]}]}}
        """#)
        XCTAssertEqual(shell.changes.map(\.path), ["/repo/c", "/repo/d"])
        XCTAssertEqual(shell.changes.map(\.kind), [.edited, .added])
        XCTAssertNil(shell.diff, "komut satırı diff satırı değildir")
        XCTAssertEqual(try toolResult(#""içerik""#, structured: #"{"type":"text","file":{"filePath":"/repo/a"}}"#).changes, [])
    }

    func testWebSearchHitsAndDuration() throws {
        let hits = (1...7).map { #"{"title":"Sayfa \#($0)","url":"https://a.b/\#($0)"}"# }.joined(separator: ",")
        let result = try toolResult(#""metin""#, structured: #"""
        {"query":"q","results":["özet",{"tool_use_id":"x","content":[{"title":"dosya","url":"file:///x"},\#(hits)]}],"durationSeconds":2.5}
        """#)
        XCTAssertEqual(result.webHits.count, ClaudeToolResultDecoding.webHitLimit)
        XCTAssertEqual(result.webHits.first, TerminalChatWebHit(title: "Sayfa 1", url: "https://a.b/1"))
        XCTAssertEqual(result.durationMs, 2_500)
    }

    func testAnswersReplaceTheQuestionToolsBoilerplate() throws {
        let result = try toolResult(#""User has answered your questions""#, structured: #"""
        {"questions":[{"question":"Hangi renk?"}],"answers":{"Hangi renk?":"Mavi"}}
        """#)
        XCTAssertEqual(result.output, "Mavi")
    }
}
