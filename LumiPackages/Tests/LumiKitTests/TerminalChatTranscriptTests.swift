import Foundation
import XCTest
@testable import LumiKit

/// Karar 152: transkript mesajlarından chat balonları.
final class TerminalChatTranscriptTests: XCTestCase {
    private func message(_ id: String, _ role: ChatRole, _ blocks: [ChatBlock], at ms: Int? = nil) -> ChatMessage {
        ChatMessage(id: id, role: role, blocks: blocks, timestampMs: ms, turnId: id)
    }

    func testOnlyTextOfUserAndAssistantBecomesBubbles() {
        let entries = TerminalChatTranscript.entries(from: [
            message("u1", .user, [.text("merhaba", presentation: nil)], at: 2000),
            message("a1", .assistant, [.toolCall(name: "Bash", inputPreview: "ls", state: nil)]),
            message("u2", .user, [.toolResult(output: "a.txt", isError: false)]),
            message("a2", .assistant, [.text("bitti", presentation: nil)]),
            message("s1", .system, [.text("gizli", presentation: nil)]),
        ])
        XCTAssertEqual(entries.map(\.id), ["u1", "a2"])
        XCTAssertEqual(entries.map(\.author), [.user, .assistant])
        XCTAssertEqual(entries.first?.timestamp, Date(timeIntervalSince1970: 2))
    }

    func testTextBlocksAreJoinedAndToolBlocksDropped() {
        let entries = TerminalChatTranscript.entries(from: [
            message("a1", .assistant, [
                .text("önce", presentation: nil),
                .toolCall(name: "Read", inputPreview: "x", state: nil),
                .text("sonra", presentation: nil),
            ]),
        ])
        XCTAssertEqual(entries.map(\.text), ["önce\n\nsonra"])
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
