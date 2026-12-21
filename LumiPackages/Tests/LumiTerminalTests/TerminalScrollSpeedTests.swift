import AppKit
import Foundation
import LumiKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 197: Settings ▸ Terminal ▸ Scroll Speed. Alt-buffer'da (Claude, less,
/// vim) tekerleği Lumi çevirir — üretilen adım sayısı çarpanla ölçeklenir;
/// normal buffer'da çarpan SwiftTerm'in `scrollSensitivity`'sine iner.
@MainActor
final class TerminalScrollSpeedTests: XCTestCase {
    private final class SendCapturingDelegate: TerminalViewDelegate {
        var sent: [[UInt8]] = []
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) { sent.append(Array(data)) }
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    private static let enterAlternateScreen = "\u{1b}[?1049h"
    private static let arrowUp = Array(EscapeSequences.moveUpNormal)

    private var view: DropAwareTerminalView!
    private var delegate: SendCapturingDelegate!

    override func setUp() async throws {
        view = DropAwareTerminalView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 480),
            font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
        delegate = SendCapturingDelegate()
        view.terminalDelegate = delegate
    }

    override func tearDown() async throws {
        view = nil
        delegate = nil
    }

    /// Mouse modu kapalı alt-buffer'da (pager) bir tekerlek çentiği yön tuşu
    /// olur; çentik başına kaç ok gittiği hızı doğrudan gösterir.
    private func arrowsSent(forWheelDelta delta: CGFloat) -> Int {
        view.feed(text: Self.enterAlternateScreen)
        XCTAssertTrue(view.getTerminal().isCurrentBufferAlternate)
        delegate.sent.removeAll()
        _ = view.consumeScroll(deltaY: delta, isPrecise: false, locationInWindow: .zero)
        return delegate.sent.filter { $0 == Self.arrowUp }.count
    }

    func testDefaultSpeedKeepsOneStepPerLine() {
        XCTAssertEqual(view.scrollSpeed, 1)
        XCTAssertEqual(arrowsSent(forWheelDelta: 4), 4)
    }

    func testSlowerSpeedSendsFewerSteps() {
        view.scrollSpeed = 0.5

        XCTAssertEqual(arrowsSent(forWheelDelta: 4), 2)
    }

    func testFasterSpeedSendsMoreSteps() {
        view.scrollSpeed = 3

        XCTAssertEqual(arrowsSent(forWheelDelta: 2), 6)
    }

    func testSpeedIsMirroredIntoSwiftTermScrollSensitivity() {
        view.scrollSpeed = 0.75

        XCTAssertEqual(view.scrollSensitivity, 0.75)
    }
}
