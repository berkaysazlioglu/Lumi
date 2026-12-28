import Foundation
import XCTest
@testable import LumiKit

/// Karar 192: terminal chat'inin transkript çözümü — görsel yerleri, araç
/// kimlikleri, kuyruk prompt'ları; base64 okunmaz.
final class TerminalTranscriptRecordDecoderTests: XCTestCase {
    private let line = TranscriptLineLocation(transcriptPath: "/t/s.jsonl", sessionID: "sid", offset: 120, length: 64)

    private func decode(_ json: String, index: Int = 0) throws -> TerminalTranscriptRecord? {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let record = try XCTUnwrap(object as? [String: Any])
        return TerminalTranscriptRecordDecoder.decode(record, index: index, line: line, fallbackCwd: "/repo")
    }

    func testUserImageCarriesPasteNumberLocationAndOriginalCandidates() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"u1","cwd":"/Users/x/proj","sessionId":"s-1","imagePasteIds":[3],
         "message":{"content":[{"type":"text","text":"[Image #3] bu ne?"},
           {"type":"image","source":{"type":"base64","media_type":"image/png","data":"AAAA"}}]}}
        """#))
        XCTAssertEqual(record.role, .user)
        guard case .text(let text) = record.parts[0], case .image(let image) = record.parts[1] else {
            return XCTFail("metin + görsel bekleniyordu")
        }
        XCTAssertEqual(text, "[Image #3] bu ne?")
        XCTAssertEqual(image.id, "u1#1")
        XCTAssertEqual(image.pasteNumber, 3)
        XCTAssertEqual(image.mediaType, "image/png")
        let directory = ClaudePastedImages.directory(cwd: "/Users/x/proj", sessionID: "s-1")
        XCTAssertEqual(image.candidatePaths.first, "\(directory)/3.png")
        XCTAssertEqual(image.location, TranscriptImageLocation(line: line, path: [.key("message"), .key("content"), .index(1)]))
    }

    func testToolUseKeepsIDAndFilePathAndResultKeepsOutputAndImages() throws {
        let use = try XCTUnwrap(decode(#"""
        {"type":"assistant","uuid":"a1","message":{"content":[
          {"type":"tool_use","id":"toolu_1","name":"Read","input":{"file_path":"/tmp/shots/1.png"}}]}}
        """#))
        guard case .toolUse(let call) = use.parts.first else { return XCTFail("araç çağrısı bekleniyordu") }
        XCTAssertEqual(call.id, "toolu_1")
        XCTAssertEqual(call.name, "Read")
        XCTAssertEqual(call.label, "1.png")
        XCTAssertEqual(call.filePath, "/tmp/shots/1.png")

        let result = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"u2","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_1","is_error":true,
          "content":[{"type":"text","text":"çıktı"},{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"BBBB"}}]}]}}
        """#))
        guard case let .toolResult(toolResult) = result.parts.first else {
            return XCTFail("araç sonucu bekleniyordu")
        }
        let images = toolResult.images
        XCTAssertEqual(toolResult.toolUseID, "toolu_1")
        XCTAssertTrue(toolResult.isError)
        XCTAssertEqual(toolResult.output, "çıktı")
        XCTAssertEqual(images.map(\.id), ["u2#0.1"])
        XCTAssertEqual(images.first?.location?.path, [.key("message"), .key("content"), .index(0), .key("content"), .index(1)])
        XCTAssertEqual(images.first?.candidatePaths, [])
    }

    func testQueuedPromptBecomesUserTextAndUnknownAttachmentsAreDropped() throws {
        let queued = try XCTUnwrap(decode(#"""
        {"type":"attachment","uuid":"q1","attachment":{"type":"queued_command","prompt":"devam et","commandMode":"prompt"}}
        """#))
        XCTAssertEqual(queued.role, .user)
        XCTAssertEqual(queued.parts, [.text("devam et")])
        XCTAssertNil(try decode(#"""
        {"type":"attachment","uuid":"q2","attachment":{"type":"queued_command","prompt":"<task-notification>x</task-notification>","commandMode":"task-notification"}}
        """#), "görev kimliği olmayan bildirim bir şeye bağlanamaz")
        XCTAssertNil(try decode(#"{"type":"attachment","uuid":"n1","attachment":{"type":"nested_memory","path":"/x"}}"#))
    }

    func testMetaAndSidechainTurnsAreHiddenAndCommandEnvelopeBecomesACommand() throws {
        XCTAssertNil(try decode(#"{"type":"user","uuid":"m1","isMeta":true,"message":{"content":"x"}}"#))
        XCTAssertNil(try decode(#"{"type":"user","uuid":"sc","isSidechain":true,"message":{"content":"alt ajan"}}"#))
        XCTAssertNil(try decode(#"{"type":"user","uuid":"sr","message":{"content":"<system-reminder>x</system-reminder>"}}"#))
        let builtIn = try XCTUnwrap(decode(#"{"type":"user","uuid":"h1","message":{"content":"<command-name>/clear</command-name>"}}"#))
        XCTAssertEqual(builtIn.parts, [.command(name: "clear", args: "")])
        let skill = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"s1","message":{"content":"<command-name>/review</command-name><command-args>pr 12</command-args>"}}
        """#))
        XCTAssertEqual(skill.parts, [.command(name: "review", args: "pr 12")])
    }

    func testInterruptNoteNextToAToolResultIsNotABubble() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"user","uuid":"i1","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"x"},
          {"type":"text","text":"[Request interrupted by user for tool use]"}]}}
        """#))
        XCTAssertEqual(record.parts, [
            .toolResult(TerminalChatToolResult(toolUseID: "t1", output: "x")),
            .turn(.ended(outcome: .interrupted, durationMs: nil)),
        ], "önce çağrı cevabını alır, sonra tur kapanır")
    }

    func testEmptyThinkingIsDroppedAndMissingUUIDFallsBackToIndex() throws {
        let record = try XCTUnwrap(decode(#"""
        {"type":"assistant","message":{"content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"text","text":" tamam "}]}}
        """#, index: 7))
        XCTAssertEqual(record.id, "idx-7")
        XCTAssertEqual(record.parts, [.text("tamam")])
    }

    func testToolLabels() {
        XCTAssertEqual(TerminalChatToolSummary.call(id: "1", name: "Bash", input: ["command": "swift build\n  --verbose"]).label, "swift build")
        XCTAssertEqual(TerminalChatToolSummary.call(id: "2", name: "Grep", input: ["pattern": "TODO"]).label, "TODO")
        XCTAssertEqual(TerminalChatToolSummary.call(id: "3", name: "mcp__claude-in-chrome__computer", input: [:]).name, "computer")
        let long = String(repeating: "a", count: 200)
        XCTAssertEqual(TerminalChatToolSummary.call(id: "4", name: "Bash", input: ["command": long]).label.count,
                       TerminalChatToolSummary.maxLabelLength + 1)
        XCTAssertNil(TerminalChatToolSummary.call(id: "5", name: "Bash", input: ["file_path": "/x"]).filePath)
    }
}
