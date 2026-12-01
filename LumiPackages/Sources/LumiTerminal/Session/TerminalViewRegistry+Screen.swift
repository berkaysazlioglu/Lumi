import AppKit
import LumiKit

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
}
