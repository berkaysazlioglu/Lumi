import LumiKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 214: chat'in okuduğu ekran — biçim, imleç ve kaydırılmış terminal.
@MainActor
final class TerminalLiveRegionTests: XCTestCase {
    private func makeView() -> DropAwareTerminalView {
        let view = DropAwareTerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 300), font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        view.getTerminal().resize(cols: 40, rows: 5)
        return view
    }

    func testStylesAndCursorAreRead() throws {
        let view = makeView()
        view.feed(text: "\u{1B}[48;5;236m\u{1B}[1m›\u{1B}[22m hi \u{1B}[2mghost\u{1B}[22m \u{1B}[7msel\u{1B}[0m 界x")
        let screen = TerminalLiveRegion.read(view.getTerminal())
        let row = try XCTUnwrap(screen.rows.first)
        XCTAssertEqual(row[0].character, "›")
        XCTAssertEqual(row[0].style, [.bold, .filled])
        XCTAssertEqual(row[5].style, [.dim, .filled])
        XCTAssertEqual(row[11].style, [.inverse, .filled])
        XCTAssertTrue(row[16].isContinuation)
        XCTAssertEqual(screen.lines, ["› hi ghost sel 界x"])
        XCTAssertEqual(screen.cursor, .init(column: 18, row: 0))
    }

    /// Kullanıcı scrollback'e çıkmışken de TUI'nin şu anki ekranı okunur.
    func testScrolledTerminalStillReadsTheLiveRows() {
        let view = makeView()
        view.feed(text: (1...30).map { "row \($0)" }.joined(separator: "\r\n"))
        let live = TerminalLiveRegion.read(view.getTerminal())
        XCTAssertEqual(live.lines, (26...30).map { "row \($0)" })
        view.scrollUp(lines: 12)
        XCTAssertEqual(TerminalLiveRegion.read(view.getTerminal()), live)
    }
}
