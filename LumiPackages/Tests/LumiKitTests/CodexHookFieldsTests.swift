import Foundation
import XCTest
@testable import LumiKit

/// Karar 189: Codex hook gövdesinden durum alanları (Orca `codex-async-questions`
/// ve `codex-ephemeral-threads` girdileri).
final class CodexHookFieldsTests: XCTestCase {
    private let terminal = TerminalID()

    private func parse(_ json: String) throws -> AgentHookEvent {
        try XCTUnwrap(AgentHookEvent.parse(provider: .codex, terminalID: terminal, body: Data(json.utf8)))
    }

    func testInterruptEventKind() throws {
        XCTAssertEqual(try parse(#"{"hook_event_name":"Interrupt","session_id":"s1"}"#).kind, .interrupt)
    }

    func testTranscriptPathNullMarksAnEphemeralThread() throws {
        let side = try parse(#"{"hook_event_name":"SessionStart","session_id":"s","transcript_path":null,"source":"fork"}"#)
        XCTAssertTrue(side.isTranscriptPathNull)
        XCTAssertNil(side.transcriptPath)
        let main = try parse(#"{"hook_event_name":"Stop","session_id":"s","transcript_path":"/r.jsonl"}"#)
        XCTAssertFalse(main.isTranscriptPathNull)
        XCTAssertEqual(main.transcriptPath, "/r.jsonl")
        XCTAssertFalse(try parse(#"{"hook_event_name":"Stop"}"#).isTranscriptPathNull, "alan yoksa geçici değildir")
    }

    func testAsyncQuestionCountFromToolInput() throws {
        let event = try parse("""
        {"hook_event_name":"PostToolUse","tool_name":"request_user_input_async","tool_use_id":"c1",
         "tool_input":{"questions":[{"title":"Which DB?","options":["pg","sqlite"]},{"title":"Port?"},{"nope":1}]}}
        """)
        XCTAssertEqual(event.asyncQuestionCount, 2)
        XCTAssertEqual(event.toolUseID, "c1")
        XCTAssertNil(try parse(#"{"hook_event_name":"PostToolUse","tool_name":"shell","tool_input":{"questions":[{"title":"x"}]}}"#).asyncQuestionCount)
    }

    func testAsyncQuestionReplyEnvelope() {
        let item = #"{"answer":"pg","question":"Which DB?","questionItemId":"[\"request_user_input_async\",\"c1\",0]"}"#
        let prompt = "<send_user_message_question_reply>[\(item)]</send_user_message_question_reply>"
        XCTAssertEqual(CodexHookFields.asyncQuestionReplies(prompt: prompt), [CodexAsyncQuestionReply(callID: "c1", index: 0)])
        XCTAssertNil(CodexHookFields.asyncQuestionReplies(prompt: "plain message"))
        XCTAssertNil(CodexHookFields.asyncQuestionReplies(prompt: nil))
        XCTAssertEqual(
            CodexHookFields.asyncQuestionReplies(prompt: "<send_user_message_question_reply>bad</send_user_message_question_reply>"),
            [], "zarf ama okunamayan öğe"
        )
    }

    func testReplyIsParsedFromTheFullPromptNotTheHead() throws {
        let item = #"{"answer":"\#(String(repeating: "x", count: 300))","questionItemId":"[\"request_user_input_async\",\"c9\",1]"}"#
        let prompt = "<send_user_message_question_reply>[\(item)]</send_user_message_question_reply>"
        let body = try JSONSerialization.data(withJSONObject: ["hook_event_name": "UserPromptSubmit", "prompt": prompt])
        let event = try XCTUnwrap(AgentHookEvent.parse(provider: .codex, terminalID: terminal, body: body))
        XCTAssertEqual(event.asyncQuestionReplies, [CodexAsyncQuestionReply(callID: "c9", index: 1)])
    }

    func testSkipQuestionInputs() {
        XCTAssertTrue(CodexHookFields.isSkipQuestionInput(Data([0x1D])))
        XCTAssertTrue(CodexHookFields.isSkipQuestionInput(Data("\u{1B}[93;5u".utf8)))
        XCTAssertFalse(CodexHookFields.isSkipQuestionInput(Data([0x1B])))
    }
}
