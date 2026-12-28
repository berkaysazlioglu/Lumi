import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Mesaj metnine basışın AppKit'teki izi. Seçilebilir metin SwiftUI'ın özel bir
/// alanıdır; `TerminalViewRegistry`'nin "klavye sohbette mi" kararı burada
/// kilitlenen davranışa dayanır: tek tık salt okunur alan editörünü SEÇİMSİZ
/// odağa alır (klavye mesaj kutusuna geçer), çift tık kelime seçer (klavye
/// metinde kalır). macOS bunu değiştirirse kural değil bu testler kırılmalıdır.
@MainActor
final class TerminalChatMessageTextClickTests: XCTestCase {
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

    private func skipWithoutScreen() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere seçimi güvenilir değil")
    }

    private func stage() -> (TerminalChatStage, TerminalMeta) {
        let other = TerminalChatStage.openChat([], in: shell)
        let meta = TerminalChatStage.openChat(TerminalChatStage.conversation(1), in: shell)
        let stage = TerminalChatStage(meta, shell: shell, probesPresses: true)
        addTeardownBlock { @MainActor in stage.close() }
        shell.terminals.focus(other.id)
        return (stage, meta)
    }

    /// İlk yanıtlayıcı sohbetin salt okunur metin editörüyse o.
    private func readOnlyEditor(_ stage: TerminalChatStage) -> NSTextView? {
        guard let editor = stage.window.firstResponder as? NSTextView, !editor.isEditable else { return nil }
        return editor
    }

    func testSingleClickRestsOnAReadOnlyEditorWithoutASelection() throws {
        try skipWithoutScreen()
        let (stage, meta) = stage()
        let text = try stage.point("a0", offset: CGPoint(x: 30, y: 9))

        try stage.clickTracked(text)

        let editor = try XCTUnwrap(readOnlyEditor(stage), "tek tık salt okunur editörü odağa almadı")
        XCTAssertEqual(editor.selectedRange().length, 0, "tek tık seçim bıraktı")
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.shell.terminals.activeTerminalID == meta.id }, "kart seçilmedi")
    }

    /// Tek tıktan sonra klavye mesaj kutusuna geçer; çift tıkın ikinci basışı
    /// yine de kelimeyi seçer ve `Add to Chat` doğar.
    func testDoubleClickSelectsAWordAfterTheKeyboardMovedToTheComposer() throws {
        try skipWithoutScreen()
        let (stage, _) = stage()
        let selection = try XCTUnwrap(stage.views(TerminalChatSelectionTracker.TrackerView.self).first?.selection)
        let composer = try XCTUnwrap(stage.views(ComposerNSTextView.self).first)
        let text = try stage.point("a0", offset: CGPoint(x: 30, y: 9))

        try stage.clickTracked(text)
        XCTAssertTrue(stage.window.makeFirstResponder(composer)) // registry'nin tek tıktan sonra yaptığı
        try stage.clickTracked(text, clickCount: 2)

        let editor = try XCTUnwrap(readOnlyEditor(stage), "çift tık metni odağa almadı")
        XCTAssertGreaterThan(editor.selectedRange().length, 0, "çift tık kelime seçmedi")
        XCTAssertTrue(stage.waitUntil(timeout: 3) { selection.offer != nil }, "seçim `Add to Chat` doğurmadı")
    }

    /// Çok hızlı çift tık: ikinci basış, devrin istediği odak mesaj kutusuna
    /// oturmadan gelir. Bayat istek seçimi düşürmez.
    func testDoubleClickOutrunsThePendingComposerFocus() throws {
        try skipWithoutScreen()
        let (stage, _) = stage()
        let selection = try XCTUnwrap(stage.views(TerminalChatSelectionTracker.TrackerView.self).first?.selection)
        let composer = try XCTUnwrap(stage.views(ComposerScrollView.self).first)
        let text = try stage.point("a0", offset: CGPoint(x: 30, y: 9))

        try stage.clickTracked(text)
        stage.window.makeFirstResponder(nil) // registry'nin devri
        composer.focusSoon()
        try stage.clickTracked(text, clickCount: 2)

        XCTAssertGreaterThan(readOnlyEditor(stage)?.selectedRange().length ?? 0, 0, "bekleyen odak seçimi düşürdü")
        XCTAssertTrue(stage.waitUntil(timeout: 3) { selection.offer != nil }, "seçim `Add to Chat` doğurmadı")
    }

    /// Sürükleyerek seçim yoklama varken de oturur.
    func testDragSelectionSurvivesTheProbe() throws {
        try skipWithoutScreen()
        let (stage, meta) = stage()
        let selection = try XCTUnwrap(stage.views(TerminalChatSelectionTracker.TrackerView.self).first?.selection)
        let start = try stage.point("a0", offset: CGPoint(x: 2, y: 9))
        let end = NSPoint(x: start.x + 160, y: start.y)

        // Seçim kendi olay döngüsünde izlenir: devamı önceden kuyruğa konur.
        NSApp.postEvent(try stage.event(.leftMouseDragged, NSPoint(x: start.x + 80, y: start.y)), atStart: false)
        NSApp.postEvent(try stage.event(.leftMouseDragged, end), atStart: false)
        NSApp.postEvent(try stage.event(.leftMouseUp, end), atStart: false)
        try stage.send(try stage.event(.leftMouseDown, start))

        XCTAssertTrue(stage.waitUntil(timeout: 3) { selection.offer != nil }, "sürüklenen seçim görülmedi")
        XCTAssertGreaterThan(readOnlyEditor(stage)?.selectedRange().length ?? 0, 0)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.shell.terminals.activeTerminalID == meta.id }, "kart seçilmedi")
    }
}
