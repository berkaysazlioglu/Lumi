import Foundation

/// Composer'daki `@dosya` yazımı (karar 211): imlecin solundaki `@sorgu` ve
/// Claude Code'un anladığı referans biçimi (`@src/a.swift`, boşluklu yolda
/// `@"/x/a b.pdf"`).
public enum TerminalChatFileMention {
    /// Taslakta yazılmakta olan referans.
    public struct Query: Sendable, Equatable {
        /// `@`'ten sonraki metin.
        public let text: String
        /// `@` dahil yazılan aralık (UTF-16) — tamamlanınca yerine yol geçer.
        public let range: NSRange

        public init(text: String, range: NSRange) {
            self.text = text
            self.range = range
        }
    }

    /// İmleç bir `@…` kelimesinin içindeyse sorgu. `@` satır başında ya da
    /// boşluktan sonra gelmelidir (`a@b.com` referans değildir).
    public static func query(in draft: String, caret: Int) -> Query? {
        let text = draft as NSString
        guard caret > 0, caret <= text.length else { return nil }
        var start = caret
        while start > 0 {
            let previous = text.substring(with: NSRange(location: start - 1, length: 1))
            if previous.rangeOfCharacter(from: .whitespacesAndNewlines) != nil { break }
            start -= 1
        }
        let word = text.substring(with: NSRange(location: start, length: caret - start))
        guard word.hasPrefix("@"), !word.hasPrefix("@\"") else { return nil }
        return Query(text: String(word.dropFirst()), range: NSRange(location: start, length: caret - start))
    }

    /// Sorgunun yerine referans yazılır; imleç onun ardındaki boşluğa geçer.
    public static func complete(_ query: Query, with path: String, in draft: String) -> (draft: String, caret: Int) {
        let reference = reference(to: path) + " "
        let completed = (draft as NSString).replacingCharacters(in: query.range, with: reference)
        return (completed, query.range.location + (reference as NSString).length)
    }

    public static func reference(to path: String) -> String {
        path.contains(where: \.isWhitespace) ? "@\"\(path)\"" : "@\(path)"
    }

    /// Checkout'un içindeki dosya göreli yazılır (Claude da öyle gösterir).
    public static func displayPath(_ path: String, relativeTo root: String) -> String {
        path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }
}
