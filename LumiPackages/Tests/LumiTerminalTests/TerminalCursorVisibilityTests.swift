import AppKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 206: imleç gizle/göster olayları `caretView`'ı view ağacından çıkarıp
/// eklemez — görünürlük bir sonraki ekran güncellemesinde uzlaşır.
@MainActor
final class TerminalCursorVisibilityTests: XCTestCase {
    private var view: DropAwareTerminalView!

    override func setUp() async throws {
        view = DropAwareTerminalView(
            frame: NSRect(x: 0, y: 0, width: 600, height: 300),
            font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
        feed("hello")
        settle()
    }

    private func feed(_ text: String) {
        view.feed(byteArray: Array(text.utf8)[...])
    }

    /// SwiftTerm ekran güncellemesini ~16 ms sonraya kuyruklar.
    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
    }

    private var isCaretAttached: Bool {
        view.subviews.contains { String(describing: type(of: $0)) == "CaretView" }
    }

    func testCaretStartsAttached() {
        XCTAssertTrue(isCaretAttached)
        XCTAssertFalse(view.isCursorHidden)
    }

    func testHideDoesNotTouchTheViewTreeUntilTheNextDisplayUpdate() {
        feed("\u{1b}[?25l")

        XCTAssertTrue(view.isCursorHidden)
        XCTAssertTrue(isCaretAttached, "besleme anında view ağacı değişmez")

        settle()
        XCTAssertFalse(isCaretAttached, "ekran güncellemesi gizli imleci kaldırır")
    }

    func testShowAfterHideBringsTheCaretBack() {
        feed("\u{1b}[?25l")
        settle()
        feed("\u{1b}[?25h")

        XCTAssertFalse(view.isCursorHidden)
        settle()
        XCTAssertTrue(isCaretAttached)
    }

    /// Claude'un karesi: gizle → çiz → göster, tek beslemede. Gizleme anında
    /// view ağacına dokunulmadığı için (yukarıdaki test) çift, imleç view'ını
    /// hiç yerinden oynatmaz; güncelleme sonrası da yerindedir.
    func testHideShowPairInsideOneFrameLeavesTheCaretInPlace() {
        for frame in 0..<5 {
            feed("\u{1b}[?25l\u{1b}[2;1Hframe \(frame)\u{1b}[?25h")
            XCTAssertTrue(isCaretAttached)
            settle()
            XCTAssertTrue(isCaretAttached)
        }
        XCTAssertFalse(view.isCursorHidden)
    }
}
