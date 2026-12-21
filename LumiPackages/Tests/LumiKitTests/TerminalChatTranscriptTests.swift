import Foundation
import XCTest
@testable import LumiKit

/// Karar 154/192: transkript kayıtlarından chat satırları — balonlar, araç
/// grupları, görsel eşleme, yer tutucu kırpma, arama.
final class TerminalChatTranscriptTests: XCTestCase {
    private func record(_ id: String, _ role: TerminalTranscriptRecord.Role, _ parts: [TerminalTranscriptRecord.Part],
                        at seconds: Double? = nil) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: seconds.map(Date.init(timeIntervalSince1970:)), parts: parts)
    }

    private func image(_ id: String, number: Int? = nil, candidates: [String] = []) -> TerminalChatImage {
        TerminalChatImage(id: id, pasteNumber: number, candidatePaths: candidates)
    }

    private func call(_ id: String, _ name: String = "Bash", filePath: String? = nil) -> TerminalTranscriptRecord.Part {
        .toolUse(TerminalChatToolCall(id: id, name: name, label: id, filePath: filePath))
    }

    func testTextBecomesBubblesAndConsecutiveToolsCollapseIntoOneRow() {
        let entries = TerminalChatTimeline.entries(from: [
            record("u1", .user, [.text("merhaba")], at: 2),
            record("a1", .assistant, [call("t1")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t1", isError: false, images: []))]),
            record("a2", .assistant, [call("t2")]),
            record("r2", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t2", isError: true, images: []))]),
            record("a3", .assistant, [.text("bitti")]),
            record("a4", .assistant, [call("t3")]),
        ])
        XCTAssertEqual(entries.map(\.id), ["u1", "tools:a1", "a3", "tools:a4"])
        XCTAssertEqual(entries.map(\.kind), [.message, .tools, .message, .tools])
        XCTAssertEqual(entries[0].timestamp, Date(timeIntervalSince1970: 2))
        XCTAssertEqual(entries[1].tools.map(\.id), ["t1", "t2"])
        XCTAssertEqual(entries[1].tools.map(\.isError), [false, true])
        XCTAssertEqual(entries[1].text, "", "araç satırı aranmaz")
    }

    func testUserMessageBreaksTheToolGroup() {
        let entries = TerminalChatTimeline.entries(from: [
            record("a1", .assistant, [call("t1")]),
            record("u1", .user, [.text("dur")]),
            record("a2", .assistant, [call("t2")]),
        ])
        XCTAssertEqual(entries.map(\.id), ["tools:a1", "u1", "tools:a2"])
    }

    func testToolResultImagesAttachToTheirCallAndReadPrefersTheOriginalFile() {
        let entries = TerminalChatTimeline.entries(from: [
            record("a1", .assistant, [call("t1", "Read", filePath: "/shots/1.png")]),
            record("a2", .assistant, [call("t2", "Read", filePath: "/docs/a.pdf")]),
            record("r1", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t1", isError: false, images: [image("r1#0.0")]))]),
            record("r2", .user, [.toolResult(TerminalChatToolResult(toolUseID: "t2", isError: false, images: [image("r2#0.0")]))]),
        ])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].images.map(\.id), ["r1#0.0", "r2#0.0"])
        XCTAssertEqual(entries[0].images[0].candidatePaths, ["/shots/1.png"])
        XCTAssertEqual(entries[0].images[1].candidatePaths, [], "PDF görselin kendisi değildir")
    }

    func testPastedImagePlaceholdersAreTrimmedAtTheEdgesOnly() {
        let entries = TerminalChatTimeline.entries(from: [
            record("u1", .user, [
                .text("[Image #1] [Image #2] şuna bak, [Image #3] ile karşılaştır [Image #4]"),
                .image(image("u1#1", number: 1)), .image(image("u1#2", number: 2)),
                .image(image("u1#3", number: 3)), .image(image("u1#4", number: 4)),
            ]),
            record("u2", .user, [.text("[Image #5]"), .image(image("u2#1", number: 5))]),
        ])
        XCTAssertEqual(entries[0].text, "şuna bak, [Image #3] ile karşılaştır")
        XCTAssertEqual(entries[0].copyText, "[Image #1] [Image #2] şuna bak, [Image #3] ile karşılaştır [Image #4]")
        XCTAssertEqual(entries[0].inlineImageNumbers, [3])
        XCTAssertEqual(entries[1].text, "", "yalnız görsel — balon metinsiz")
        XCTAssertEqual(entries[1].images.count, 1)
    }

    func testPlaceholderWithoutAShownImageStaysInText() {
        let display = TerminalChatImagePlaceholders.display(text: "[Image #9] eski görsel", imageNumbers: [1])
        XCTAssertEqual(display.text, "[Image #9] eski görsel")
        XCTAssertEqual(display.inlineNumbers, [])
    }

    func testSearchIsCaseInsensitiveByDefault() {
        let entries = [
            TerminalChatEntry(id: "1", author: .user, text: "Build HATASI", timestamp: nil),
            TerminalChatEntry(id: "2", author: .assistant, text: "tamam", timestamp: nil),
            TerminalChatEntry(id: "3", author: .assistant, text: "hatası düzeldi", timestamp: nil),
        ]
        XCTAssertEqual(TerminalChatSearchQuery(text: "hatası").matchIndices(in: entries), [2])
        XCTAssertEqual(TerminalChatSearchQuery(text: "hata").matchIndices(in: entries), [0, 2])
        XCTAssertEqual(TerminalChatSearchQuery(text: "HATA", isCaseSensitive: true).matchIndices(in: entries), [0])
        XCTAssertEqual(TerminalChatSearchQuery(text: "").matchIndices(in: entries), [], "boş sorgu arama değildir")
    }
}
