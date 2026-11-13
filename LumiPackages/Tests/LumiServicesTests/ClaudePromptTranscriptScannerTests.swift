import XCTest
import LumiKit
@testable import LumiServices

/// Karar 152: transcript'ten prompt + model çıkarımı.
final class ClaudePromptTranscriptScannerTests: XCTestCase {
    private static let timestamp = "2026-11-01T10:00:00.000Z"
    private static let date = try! Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp)

    // MARK: - Satır üreticileri (gerçek transcript'ler gibi kompakt JSON)

    static func line(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func user(
        _ uuid: String,
        content: Any,
        origin: String? = "human",
        extra: [String: Any] = [:]
    ) -> String {
        var object: [String: Any] = [
            "type": "user",
            "uuid": uuid,
            "timestamp": timestamp,
            "cwd": "/w/Lumi",
            "sessionId": "s1",
            "message": ["role": "user", "content": content],
        ]
        if let origin { object["origin"] = ["kind": origin] }
        object.merge(extra) { _, new in new }
        return line(object)
    }

    static func assistant(_ model: String, sidechain: Bool = false) -> String {
        line([
            "type": "assistant",
            "uuid": UUID().uuidString,
            "isSidechain": sidechain,
            "message": ["role": "assistant", "model": model, "content": [["type": "text", "text": "ok"]]],
        ])
    }

    private func scan(_ lines: [String], from offset: Int = 0) -> ClaudePromptTranscriptScanner.Result {
        ClaudePromptTranscriptScanner.scan(Data(lines.joined().utf8), from: offset)
    }

    // MARK: - Testler

    func testHumanPromptGetsFieldsAndModelOfNextAssistantLine() {
        let result = scan([Self.user("u1", content: "  merhaba  "), Self.assistant("claude-opus-5-5")])
        XCTAssertEqual(result.entries, [
            .init(uuid: "u1", text: "merhaba", date: Self.date, cwd: "/w/Lumi", sessionID: "s1", model: "claude-opus-5-5"),
        ])
    }

    func testSeveralPromptsBeforeOneAssistantAllGetItsModel() {
        let result = scan([
            Self.user("u1", content: "bir"),
            Self.user("u2", content: "iki"),
            Self.assistant("claude-sonnet-4-5"),
            Self.user("u3", content: "üç"),
            Self.assistant("claude-haiku-4-5-20251001"),
        ])
        XCTAssertEqual(result.entries.map(\.uuid), ["u1", "u2", "u3"])
        XCTAssertEqual(result.entries.map(\.model), ["claude-sonnet-4-5", "claude-sonnet-4-5", "claude-haiku-4-5-20251001"])
    }

    func testSyntheticAndSidechainAssistantModelsAreSkipped() {
        let result = scan([
            Self.user("u1", content: "x"),
            Self.assistant("<synthetic>"),
            Self.assistant("claude-haiku-4-5", sidechain: true),
            Self.assistant("claude-opus-5-5"),
        ])
        XCTAssertEqual(result.entries.first?.model, "claude-opus-5-5")
    }

    func testExcludedUserLines() {
        let toolResult = [["type": "tool_result", "tool_use_id": "t1", "content": "dosya"]]
        let lines = [
            Self.user("tool", content: toolResult),
            Self.user("meta", content: "x", extra: ["isMeta": true]),
            Self.user("compact", content: "x", extra: ["isCompactSummary": true]),
            Self.user("side", content: "x", extra: ["isSidechain": true]),
            Self.user("task", content: "x", origin: "task-notification"),
            Self.user("sdk", content: "x", origin: nil, extra: ["promptSource": "sdk"]),
            Self.user("legacy-sdk", content: "x", origin: nil, extra: ["entrypoint": "sdk-cli"]),
            Self.user("reminder", content: "<system-reminder>dikkat</system-reminder>"),
            Self.user("stdout", content: "<local-command-stdout>çıktı</local-command-stdout>"),
            Self.user("interrupt", content: "[Request interrupted by user]"),
            Self.user("clear", content: "<command-name>/clear</command-name><command-message>clear</command-message><command-args></command-args>"),
            Self.assistant("claude-opus-5-5"),
        ]
        XCTAssertEqual(scan(lines).entries, [])
    }

    func testIncludedVariants() {
        let blocks: [[String: Any]] = [
            ["type": "text", "text": "a"],
            ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "AAAA"]],
            ["type": "text", "text": "b"],
        ]
        let result = scan([
            Self.user("legacy", content: "eski", origin: nil, extra: ["entrypoint": "cli"]),
            Self.user("typed", content: "yazıldı", origin: nil, extra: ["promptSource": "typed"]),
            Self.user("blocks", content: blocks),
            Self.user("skill", content: "<command-name>/figma-ui</command-name><command-args>x</command-args>"),
            Self.assistant("claude-opus-5-5"),
        ])
        XCTAssertEqual(result.entries.map(\.uuid), ["legacy", "typed", "blocks", "skill"])
        XCTAssertEqual(result.entries.map(\.text), ["eski", "yazıldı", "a\nb", "/figma-ui x"])
    }

    func testTextIsCappedAtMaxLength() {
        let long = String(repeating: "x", count: PromptRecord.maxTextLength + 500)
        let result = scan([Self.user("u1", content: long)])
        XCTAssertEqual(result.entries.first?.text.count, PromptRecord.maxTextLength)
    }

    func testResumeOffsetIsEndOfLastCompleteLineWhenNothingPending() {
        let complete = Self.user("u1", content: "x") + Self.assistant("claude-opus-5-5")
        let partial = #"{"type":"user","uuid":"u2""#
        let result = ClaudePromptTranscriptScanner.scan(Data((complete + partial).utf8))
        XCTAssertEqual(result.resumeOffset, complete.utf8.count)
        XCTAssertEqual(result.entries.map(\.uuid), ["u1"])
    }

    func testPendingPromptIsRescannedWithModelOnceAssistantArrives() {
        let first = Self.user("u1", content: "eski") + Self.assistant("claude-opus-5-5")
        let pending = Self.user("u2", content: "yeni")
        var data = Data((first + pending).utf8)

        let initial = ClaudePromptTranscriptScanner.scan(data)
        XCTAssertEqual(initial.entries.map(\.uuid), ["u1", "u2"])
        XCTAssertNil(initial.entries.last?.model)
        XCTAssertEqual(initial.resumeOffset, first.utf8.count)

        data.append(Data(Self.assistant("claude-sonnet-4-5").utf8))
        let next = ClaudePromptTranscriptScanner.scan(data, from: initial.resumeOffset)
        XCTAssertEqual(next.entries.map(\.uuid), ["u2"])
        XCTAssertEqual(next.entries.first?.model, "claude-sonnet-4-5")
        XCTAssertEqual(next.resumeOffset, data.count)
    }
}
