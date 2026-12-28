import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Açılan komut satırı aynı noktaya ikinci tıkla kapanır — liste dipteyken de.
/// Saha bildirimi: "bazı çalışmış komutların foldout'unu açınca kapatamıyorum,
/// kaydırınca düzeliyor". Dipte açılan satırda `ChatScrollPin` konumu SwiftUI'ın
/// dip çapasına karşı geri yazar; tık o çekişmeden sonra da başlığa düşmelidir.
@MainActor
final class TerminalChatFoldoutClickTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private func stage(_ entries: [TerminalChatEntry]) -> TerminalChatStage {
        let stage = TerminalChatStage(TerminalChatStage.openChat(entries, in: shell), shell: shell)
        addTeardownBlock { @MainActor in stage.close() }
        return stage
    }

    private func command(_ id: String, summary: String? = "Run the tests", lines: Int = 30) -> TerminalChatToolCall {
        TerminalChatToolCall(
            id: id, name: "Bash", label: "make test", detail: "make test",
            output: (0..<lines).map { "line \($0)" }.joined(separator: "\n"),
            category: .command, summary: summary, isFinished: true
        )
    }

    private func tools(_ id: String, _ calls: [TerminalChatToolCall]) -> TerminalChatEntry {
        TerminalChatEntry(id: id, author: .assistant, text: "", timestamp: nil, kind: .tools, tools: calls, turnID: "u7")
    }

    /// Açık ↔ kapalı: satırın boyu ölçülür.
    private func toggle(_ rowID: String, at spot: NSPoint, in stage: TerminalChatStage, opens: Bool, _ message: String) throws {
        let before = try XCTUnwrap(stage.height(of: rowID))
        try stage.click(spot)
        let changed = stage.waitUntil(timeout: 2) {
            guard let height = stage.height(of: rowID) else { return false }
            return opens ? height > before + 1 : height < before - 1
        }
        XCTAssertTrue(changed, message)
    }

    /// Sohbetin son satırı: açılan içerik görünen alanın altına taşar.
    func testRowOpenedAtTheBottomClosesOnTheSameSpot() throws {
        let stage = stage(TerminalChatStage.conversation(8) + [tools("t", [command("c1")])])
        XCTAssertTrue(try stage.pin().isPinned, "liste dipte açılmalı")
        let closed = try XCTUnwrap(stage.height(of: "t"))
        let spot = try stage.point("t", offset: CGPoint(x: 40, y: closed / 2))

        // Okurun tuttuğu süre (hold) içinde.
        try toggle("t", at: spot, in: stage, opens: true, "satır açılmadı")
        try toggle("t", at: spot, in: stage, opens: false, "açılır açılmaz aynı noktaya tık kapatmadı")

        // Hold bittikten sonra.
        try toggle("t", at: spot, in: stage, opens: true, "satır ikinci kez açılmadı")
        stage.settle(ChatScrollPin.holdDuration + 0.3)
        XCTAssertEqual(try stage.point("t", offset: CGPoint(x: 40, y: closed / 2)).y, spot.y, accuracy: 1, "başlık elin altından kaydı")
        try toggle("t", at: spot, in: stage, opens: false, "hold bittikten sonra aynı noktaya tık kapatmadı")
        XCTAssertEqual(try XCTUnwrap(stage.height(of: "t")), closed, accuracy: 1)
    }

    /// Altında satır varken: açılan içerik aşağıdakileri iter.
    func testRowAboveTheLastAnswerClosesOnTheSameSpot() throws {
        let answer = TerminalChatEntry(id: "last", author: .assistant, text: "Done.", timestamp: nil, turnID: "u7")
        let stage = stage(TerminalChatStage.conversation(8) + [tools("t", [command("c1")]), answer])
        let closed = try XCTUnwrap(stage.height(of: "t"))
        let spot = try stage.point("t", offset: CGPoint(x: 40, y: closed / 2))

        try toggle("t", at: spot, in: stage, opens: true, "satır açılmadı")
        stage.settle(ChatScrollPin.holdDuration + 0.3)
        try toggle("t", at: spot, in: stage, opens: false, "hold bittikten sonra aynı noktaya tık kapatmadı")
    }
}
