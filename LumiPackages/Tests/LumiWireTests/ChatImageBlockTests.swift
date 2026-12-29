import XCTest
@testable import LumiWire

/// Karar 222: görsel kimlikleri telde ve çizim listesinde.
final class ChatImageBlockTests: XCTestCase {
    func testBlocksRoundTripAndOmitAnEmptyImageList() {
        for block in [ChatBlock.image(id: "u1#1"), .toolResult(output: "", isError: false, images: ["u2#0.0"])] {
            XCTAssertEqual(ChatBlock.decode(block.toDict()), block)
        }
        XCTAssertNil(ChatBlock.toolResult(output: "x", isError: false).toDict()["images"])
    }

    func testReadImageStaysInItsToolRowAndUserMarksAreTrimmed() {
        let turns = foldChatMessages([
            ChatMessage(id: "u", role: .user, blocks: [.text("[Image #1] şu [Image #2] ne? [Image #3]", presentation: nil), .image(id: "u#1")],
                        timestampMs: nil, turnId: nil),
            ChatMessage(id: "a", role: .assistant, blocks: [.toolCall(name: "Read", inputPreview: "x.png", state: nil)], timestampMs: nil, turnId: nil),
            ChatMessage(id: "r", role: .user, blocks: [.toolResult(output: "", isError: false, images: ["r#0.0"])], timestampMs: nil, turnId: nil),
        ])
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(tuiItems(for: turns[0]), [
            .user("şu [Image #2] ne?"), .image(id: "u#1"),
            .tool(name: "Read", preview: "x.png", result: TUIToolResult(output: "", isError: false, images: ["r#0.0"])),
        ])
    }

    /// Görselsiz mesajda kullanıcının yazdığı işaret metindir.
    func testMarksWithoutAnImageStay() {
        let turn = foldChatMessages([ChatMessage(id: "u", role: .user, blocks: [.text("[Image #1]", presentation: nil)], timestampMs: nil, turnId: nil)])[0]
        XCTAssertEqual(tuiItems(for: turn), [.user("[Image #1]")])
    }
}
