import AppKit
import LumiKit
import SwiftTerm

/// Karar 161: ⌃Tab değiştiricisinin önizlemesi — kayıtlı canlı view'ın
/// görünür satırları. Lumi'nin kendi view'ı değilse önizleme boştur.
extension TerminalViewRegistry: TerminalScreenReading {
    public func screenLines(_ id: TerminalID) -> [String] {
        guard let view = view(for: id) as? DropAwareTerminalView else { return [] }
        let terminal = view.getTerminal()
        var lines: [String] = []
        for row in 0 ..< terminal.rows {
            let text = TerminalLinkLocator.rowText(in: terminal, row: row)?.text ?? ""
            lines.append(String(text.reversed().drop(while: \.isWhitespace).reversed()))
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// Karar 214: chat'in TUI'yi sürerken baktığı ekran.
    public func screen(_ id: TerminalID) -> TerminalScreen {
        guard let view = view(for: id) as? DropAwareTerminalView else { return TerminalScreen(lines: []) }
        return TerminalLiveRegion.read(view.getTerminal())
    }
}

/// Buffer'ın programın yazabildiği son `rows` satırı. Görünür alan değildir:
/// kullanıcı scrollback'e çıkmışsa ikisi ayrılır.
enum TerminalLiveRegion {
    @MainActor
    static func read(_ terminal: Terminal) -> TerminalScreen {
        var last = terminal.buffer.totalLinesTrimmed + terminal.buffer.yDisp + terminal.rows - 1
        while terminal.getScrollInvariantLine(row: last + 1) != nil { last += 1 }
        let first = last - terminal.rows + 1
        let rows = (first ... last).map { row in
            terminal.getScrollInvariantLine(row: row).map { cells(of: $0, in: terminal) } ?? []
        }
        let cursor = terminal.getCursorLocation()
        return TerminalScreen(rows: rows, cursor: .init(column: cursor.x, row: cursor.y))
    }

    @MainActor
    private static func cells(of line: BufferLine, in terminal: Terminal) -> [TerminalScreen.Cell] {
        (0 ..< min(terminal.cols, line.count)).map { column in
            let data = line[column]
            guard data.width > 0 else { return .init(" ", isContinuation: true) }
            let character = terminal.getCharacter(for: data)
            return .init(character == "\u{0}" ? " " : character, style: style(of: data.attribute))
        }
    }

    private static func style(of attribute: Attribute) -> TerminalScreen.Style {
        var style: TerminalScreen.Style = []
        if attribute.style.contains(.bold) { style.insert(.bold) }
        if attribute.style.contains(.dim) { style.insert(.dim) }
        if attribute.style.contains(.inverse) { style.insert(.inverse) }
        if attribute.bg != .defaultColor { style.insert(.filled) }
        return style
    }
}
