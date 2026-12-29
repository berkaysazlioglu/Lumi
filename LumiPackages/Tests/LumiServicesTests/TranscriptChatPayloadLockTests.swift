import Foundation
import LumiKit
import Testing
@testable import LumiServices

/// Karar 192: terminal chat'i görselleri, araç gruplarını ve kuyruktaki
/// prompt'ları kendi kaynağından (`TerminalChatTranscriptSource`) okur; telefon
/// chat'inin (`TranscriptChatSource` → `ChatMessage.toDict`) payload'ı BAYT
/// DÜZEYİNDE aynı kalmalı ve base64 asla tele girmemeli.
@Suite struct TranscriptChatPayloadLockTests {
    static let sessionID = "33333333-3333-3333-3333-333333333333"
    static let repo = "/Users/x/lock"
    static let pngBase64 = "iVBORw0KGgoAAAANSUhEUg=="
    static let toolBase64 = "QUJDREVGR0hJSktMTU5PUA=="

    static let lines = [
        #"{"type":"user","uuid":"u1","timestamp":"2026-12-01T10:00:00.000Z","imagePasteIds":[1],"message":{"role":"user","content":[{"type":"text","text":"[Image #1] bu ne?"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(pngBase64)"}}]}}"#,
        #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-01T10:00:01.000Z","message":{"content":[{"type":"tool_use","id":"toolu_1","name":"Read","input":{"file_path":"/tmp/x/1.png"}}]}}"#,
        #"{"type":"user","uuid":"u2","timestamp":"2026-12-01T10:00:02.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_1","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(toolBase64)"}}]}]}}"#,
        #"{"type":"attachment","uuid":"q1","timestamp":"2026-12-01T10:00:03.000Z","attachment":{"type":"queued_command","prompt":"devam et","commandMode":"prompt"}}"#,
        #"{"type":"assistant","uuid":"a2","timestamp":"2026-12-01T10:00:04.000Z","message":{"content":[{"type":"text","text":"Bu bir **görsel**."}]}}"#,
    ]

    /// Karar 192'den önceki kodun çıktısı + karar 222'nin görsel kimlikleri.
    static let golden = #"[{"blocks":[{"text":"[Image #1] bu ne?","type":"text"},{"id":"u1#1","type":"image"}],"id":"u1","role":"user","timestamp":1796119200000,"turnId":"u1"},{"blocks":[{"inputPreview":"\/tmp\/x\/1.png","name":"Read","state":"completed","type":"tool-call"}],"id":"a1","role":"assistant","timestamp":1796119201000,"turnId":"a1"},{"blocks":[{"images":["u2#0.0"],"isError":false,"output":"","type":"tool-result"}],"id":"u2","role":"user","timestamp":1796119202000,"turnId":"u2"},{"blocks":[{"text":"Bu bir **görsel**.","type":"text"}],"id":"a2","role":"assistant","timestamp":1796119204000,"turnId":"a2"}]"#

    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumi-chat-lock-\(UUID().uuidString)")
        let dir = home.appendingPathComponent(".claude/projects/\(AgentDataRoots.encodedProjectName(Self.repo))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(Self.sessionID).jsonl")
        try Data((Self.lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        return home
    }

    @Test func phonePayloadIsByteIdenticalAndCarriesNoBase64() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let messages = TranscriptChatSource(home: home).tailMessages(sessionID: Self.sessionID, repoPath: Self.repo)
        let data = try JSONSerialization.data(
            withJSONObject: messages.map { $0.toDict() },
            options: [.sortedKeys]
        )
        let json = String(decoding: data, as: UTF8.self)
        #expect(json == Self.golden)
        #expect(!json.contains(Self.pngBase64))
        #expect(!json.contains(Self.toolBase64))
    }

    /// Ortak kuyruk okuyucusu: boş satır atlanır ve sayılmaz, yarım son satır
    /// sonraki okumaya kalır, ofsetler satırın dosyadaki başlangıcıdır.
    @Test func tailReaderOffsetsSkipBlankLinesAndHoldThePartialLine() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("ab\n\ncde\nfg".utf8).write(to: file)
        let read = TranscriptTail.readLines(file, from: 0, index: 0)
        #expect(read.lines.map { String(decoding: $0.data, as: UTF8.self) } == ["ab", "cde"])
        #expect(read.lines.map(\.offset) == [0, 4])
        #expect(read.lines.map(\.index) == [0, 1])
        #expect(read.offset == 8)
        #expect(read.index == 2)
    }
}
