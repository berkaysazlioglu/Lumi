import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Yoklama ile SwiftUI düğmesi birlikte. Üretimde her fare basışında sensör
/// yoklanır (`contentView.hitTest`, sensörler o an kendini döndürür) ve AYNI olay
/// sonra düğmeye gitmelidir. Hosting view yoklamadan etkilenseydi sohbetin bütün
/// düğmeleri ölürdü: tık hem düğmenin işini görmeli hem kartı seçmelidir.
@MainActor
final class TerminalChatProbedClickTests: XCTestCase {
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

    // MARK: - Düzenek

    /// Sohbeti yoklamalı düzenekte açar; seçili kart BAŞKA bir terminaldir.
    private func inactiveCard(_ entries: [TerminalChatEntry]) -> (TerminalChatStage, TerminalMeta) {
        let other = TerminalChatStage.openChat([], in: shell)
        let meta = TerminalChatStage.openChat(entries, in: shell)
        let stage = TerminalChatStage(meta, shell: shell, probesPresses: true)
        addTeardownBlock { @MainActor in stage.close() }
        shell.terminals.focus(other.id)
        return (stage, meta)
    }

    private func commandRow(_ id: String) -> TerminalChatEntry {
        let call = TerminalChatToolCall(
            id: "c1", name: "Bash", label: "make test", detail: "make test",
            output: (0..<30).map { "line \($0)" }.joined(separator: "\n"),
            category: .command, summary: "Run the tests", isFinished: true
        )
        return TerminalChatEntry(id: id, author: .assistant, text: "", timestamp: nil, kind: .tools, tools: [call], turnID: "u7")
    }

    // MARK: - Listenin içindeki düğme

    /// Komut satırının başlığı: ilk tık açar VE kartı seçer, ikinci tık kapatır.
    func testFoldoutOnAnInactiveCardOpensSelectsAndClosesAgain() throws {
        let answer = TerminalChatEntry(id: "last", author: .assistant, text: "Done.", timestamp: nil, turnID: "u7")
        let (stage, meta) = inactiveCard(TerminalChatStage.conversation(8) + [commandRow("t"), answer])
        let closed = try XCTUnwrap(stage.height(of: "t"))
        let spot = try stage.point("t", offset: CGPoint(x: 40, y: closed / 2))

        try stage.click(spot)
        XCTAssertTrue(
            stage.waitUntil(timeout: 2) { (stage.height(of: "t") ?? 0) > closed + 1 }, "yoklanan tık satırı açmadı"
        )
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.shell.terminals.activeTerminalID == meta.id }, "kart seçilmedi")
        XCTAssertEqual(stage.pressProbe?.pressedCards, [meta.id])

        stage.settle(ChatScrollPin.holdDuration + 0.3)
        try stage.click(spot)
        XCTAssertTrue(
            stage.waitUntil(timeout: 2) { abs((stage.height(of: "t") ?? 0) - closed) < 1 }, "ikinci tık satırı kapatmadı"
        )
        XCTAssertEqual(stage.pressProbe?.pressedCards, [meta.id, meta.id])
    }

    // MARK: - Listenin üstündeki düğme

    /// `Jump to latest` kaydırma alanının dışında, kök hosting view'da çizilir.
    func testJumpButtonOnAnInactiveCardJumpsAndSelects() throws {
        let (stage, meta) = inactiveCard(TerminalChatStage.conversation(8))
        let pin = try stage.pin()
        let scroll = try XCTUnwrap(pin.enclosingScrollView)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { !pin.isPinned }, "liste dipten ayrılmadı")
        stage.settle(0.5) // düğme belirir
        let list = scroll.convert(scroll.bounds, to: nil)
        let button = NSPoint(x: list.midX, y: list.minY + Theme.Chat.jumpInset + Theme.Chat.jumpSide / 2)
        // Düğmenin dışına tık listeyi yerinden oynatmaz: dibe dönen şey düğmenin eylemidir.
        try stage.clickTracked(NSPoint(x: list.minX + 6, y: list.midY))
        stage.settle(0.3)
        XCTAssertFalse(pin.isPinned)

        try stage.click(button)

        XCTAssertTrue(stage.waitUntil(timeout: 3) { pin.isPinned }, "yoklanan tık sohbetin sonuna götürmedi")
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.shell.terminals.activeTerminalID == meta.id }, "kart seçilmedi")
    }
}
