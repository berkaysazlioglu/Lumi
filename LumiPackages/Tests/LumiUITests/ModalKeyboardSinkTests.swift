import AppKit
import XCTest
@testable import LumiUI

/// Karar 187: Settings açıkken Esc (ve yazılan tuşlar) arkadaki terminale
/// gitmez; kapanınca klavye terminale döner.
@MainActor
final class ModalKeyboardSinkTests: XCTestCase {
    /// Terminal view'ının `acceptsFirstResponder == true` davranışını temsil eder.
    private final class FocusableView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        return window
    }

    /// Sink odağı bir tur ertelenmiş alır/verir; ana kuyruğu boşaltır.
    private func drainMainQueue() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    /// SwiftUI'ın modal kapanışındaki sırası: `dismantleNSView`, sonra kaldırma.
    private func close(_ sink: ModalKeyboardSink.SinkView) {
        sink.relinquishFocus()
        sink.removeFromSuperview()
    }

    // MARK: - Odak

    func testTakesFocusFromTheTerminalAndGivesItBackOnClose() {
        let window = makeWindow()
        let terminal = FocusableView()
        window.contentView?.addSubview(terminal)
        window.makeFirstResponder(terminal)

        let sink = ModalKeyboardSink.SinkView()
        window.contentView?.addSubview(sink)
        drainMainQueue()
        XCTAssertTrue(window.firstResponder === sink, "modal açıkken tuşlar terminale gitmemeli")

        close(sink)
        drainMainQueue()
        XCTAssertTrue(window.firstResponder === terminal, "modal kapanınca klavye terminale dönmeli")
    }

    /// Modal kapanırken odağı başka bir görünüm aldıysa (ör. bir akış
    /// terminale geçti) sink onu ezmez.
    func testDoesNotOverrideFocusTakenElsewhereDuringClose() {
        let window = makeWindow()
        let terminal = FocusableView()
        let other = FocusableView()
        window.contentView?.addSubview(terminal)
        window.contentView?.addSubview(other)
        window.makeFirstResponder(terminal)

        let sink = ModalKeyboardSink.SinkView()
        window.contentView?.addSubview(sink)
        drainMainQueue()
        window.makeFirstResponder(other)

        close(sink)
        drainMainQueue()
        XCTAssertTrue(window.firstResponder === other)
    }

    /// Modalın kendi metin alanı odaktaysa sink onu elinden almaz.
    func testLeavesAFocusedTextFieldAlone() {
        let window = makeWindow()
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let editor = window.firstResponder
        XCTAssertTrue((editor as? NSTextView)?.isFieldEditor == true, "ön koşul: field editor odakta")

        let sink = ModalKeyboardSink.SinkView()
        window.contentView?.addSubview(sink)
        drainMainQueue()
        XCTAssertTrue(window.firstResponder === editor)
    }

    // MARK: - Esc kararı

    private func decide(
        keyCode: UInt16 = ModalKeyboardSink.SinkView.escapeKeyCode,
        modifiers: NSEvent.ModifierFlags = [],
        isInModalWindow: Bool = true,
        hasOpenChildWindow: Bool = false,
        isComposingText: Bool = false
    ) -> Bool {
        ModalKeyboardSink.shouldHandleEscape(
            keyCode: keyCode,
            modifiers: modifiers,
            isInModalWindow: isInModalWindow,
            hasOpenChildWindow: hasOpenChildWindow,
            isComposingText: isComposingText
        )
    }

    func testPlainEscapeClosesTheModal() {
        XCTAssertTrue(decide())
        // Caps Lock / fn gibi bayraklar düz Esc'i bozmaz.
        XCTAssertTrue(decide(modifiers: [.capsLock, .function]))
    }

    func testOtherKeysAndChordsAreIgnored() {
        XCTAssertFalse(decide(keyCode: 0))
        XCTAssertFalse(decide(modifiers: .command))
        XCTAssertFalse(decide(modifiers: .option))
        XCTAssertFalse(decide(modifiers: .control))
        XCTAssertFalse(decide(modifiers: .shift))
    }

    func testEscapeElsewhereIsIgnored() {
        XCTAssertFalse(decide(isInModalWindow: false))
    }

    /// Açılır liste açıkken Esc yalnız listeyi kapatır.
    func testOpenDropdownOwnsEscape() {
        XCTAssertFalse(decide(hasOpenChildWindow: true))
    }

    /// Yazı birleştirme (IME) sürerken Esc giriş yönteminindir.
    func testComposingTextOwnsEscape() {
        XCTAssertFalse(decide(isComposingText: true))
    }
}
