import Foundation

/// Emülatörün canlı bölgesinin biçimiyle okunmuş hâli (karar 214). Chat TUI'yi
/// sürerken yalnız metne bakmak yetmez: Codex'in boş kutusundaki yer tutucu
/// soluk, seçili satır ters renklidir ve klavyenin kimde olduğunu imleç söyler.
public struct TerminalScreen: Sendable, Equatable {
    public struct Style: OptionSet, Sendable, Hashable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let bold = Style(rawValue: 1 << 0)
        public static let dim = Style(rawValue: 1 << 1)
        public static let inverse = Style(rawValue: 1 << 2)
        /// Varsayılandan farklı zemin (Codex'in mesaj kutusu).
        public static let filled = Style(rawValue: 1 << 3)
    }

    public struct Cell: Sendable, Equatable {
        public let character: Character
        public let style: Style
        /// Geniş karakterin ikinci hücresi: metne girmez, sütun sayar.
        public let isContinuation: Bool

        public init(_ character: Character, style: Style = [], isContinuation: Bool = false) {
            self.character = character
            self.style = style
            self.isContinuation = isContinuation
        }
    }

    public struct Position: Sendable, Equatable {
        public let column: Int
        public let row: Int

        public init(column: Int, row: Int) {
            self.column = column
            self.row = row
        }
    }

    public let rows: [[Cell]]
    /// `nil` = yalnız metin okunabildi; biçime ve imlece bakan kurallar işlemez.
    public let cursor: Position?
    /// Sağdaki boşluklar ve sondaki boş satırlar kırpılmış metin.
    public let lines: [String]

    public init(rows: [[Cell]], cursor: Position?) {
        self.rows = rows
        self.cursor = cursor
        var lines = rows.map { Self.text($0) }
        while lines.last?.isEmpty == true { lines.removeLast() }
        self.lines = lines
    }

    /// Biçimsiz okuma.
    public init(lines: [String]) {
        self.init(rows: lines.map { $0.map { Cell($0) } }, cursor: nil)
    }

    /// Hücrelerin metni, sağdaki boşluklar kırpılmış.
    static func text(_ cells: some Sequence<Cell>) -> String {
        let text = String(cells.lazy.filter { !$0.isContinuation }.map(\.character))
        return String(text.reversed().drop(while: \.isWhitespace).reversed())
    }
}

/// Ajanın mesaj kutusunun şu anki hâli.
public enum TerminalPromptLine: Sendable, Equatable {
    /// Okunamadı (biçimsiz ekran, tanınmayan sürüm): kural uygulanmaz.
    case unknown
    case empty
    /// Kutuda gönderilmemiş metin var. `isComplete`: tamamı okunabildi — uzun
    /// yapıştırma çipi, görsel eki ya da kaydırılmış taslak okunamaz.
    case draft(String, isComplete: Bool)
    /// Klavye mesaj kutusunda değil: menü, pager, yan sohbet ya da shell modu.
    case blocked

    public var draft: String? {
        if case .draft(let text, _) = self { return text }
        return nil
    }

    /// Kutudaki metnin içinde bu mesaj var mı (sarma farkı yok sayılır).
    public func contains(_ text: String) -> Bool {
        draft.map { TerminalPromptText.contains($0, text) } ?? false
    }

    /// Kutuda bu mesajdan başka bir şey yok mu. Yalnız harf ve rakama bakılır:
    /// birleşik emoji hücrelere bölünür. Okunamayan kutu için soru sorulmaz.
    public func holdsOnly(_ text: String) -> Bool {
        guard let draft else { return true }
        let letters = { (text: String) in text.filter { $0.isLetter || $0.isNumber } }
        let shown = letters(draft.replacingOccurrences(of: TerminalPromptText.chip, with: "", options: .regularExpression))
        return shown.isEmpty || letters(text).contains(shown)
    }

    /// Kutudaki metin bu mu (sarma farkı yok sayılır).
    public func holds(_ text: String) -> Bool {
        draft.map { TerminalPromptText.matches($0, text) } ?? false
    }
}

/// Mesaj kutusu metninin ortak kuralları.
enum TerminalPromptText {
    /// Uzun yapıştırmanın ve görselin yer tutucusu (iki ajanda da).
    static let chip = #"\[(Pasted text|Pasted Content|Image) #?\d[^\]]*\]"#

    /// Satır sonu bir boşluktan mı kırılmış: sıradaki kelime sığmayacaksa evet.
    static func unwrapped(_ rows: [String], width: Int) -> String {
        rows.reduce(into: (text: "", last: "")) { result, row in
            guard !result.text.isEmpty else {
                result = (row, row)
                return
            }
            let nextWord = row.prefix { !$0.isWhitespace }.count
            let isSoft = !row.isEmpty && !result.last.isEmpty && result.last.count + 1 + nextWord >= width
            result = (result.text + (isSoft ? " " : "\n") + row, row)
        }.text
    }

    /// Sarma ve kırpma farkı yok sayılarak aynı metin mi.
    static func matches(_ shown: String, _ written: String) -> Bool {
        let shown = compact(shown)
        return !shown.isEmpty && shown == compact(written)
    }

    static func contains(_ shown: String, _ written: String) -> Bool {
        let written = compact(written)
        return !written.isEmpty && compact(shown).contains(written)
    }

    static func compact(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }
}

/// Claude Code'un mesaj kutusu: iki çizgi arasında `❯` ile başlayan satırlar.
/// Diyalog (klasör onayı, izin, `/model`, `/rewind`…) kutunun YERİNE çizilir;
/// kutu yoksa klavye orada değildir. Gerçek 2.1.358 ekranlarından ölçüldü.
public enum ClaudePromptScreen {
    private static let glyph: Character = "❯"
    private static let shellGlyph: Character = "!"
    private static let rule: Character = "─"
    private static let minimumRule = 8
    /// `❯` + bölünmez boşluk; devam satırları da bu kadar girintilidir.
    private static let indent = 2
    /// Uzun taslağın görünmeyen kısmı üst çizgide yazar: `─── ↑ 37 more ───`.
    private static let scrollMark: Character = "↑"
    private static let hintRows = 5
    private static let dialogKeys = #"\besc to (cancel|close|go back|exit)\b"#
    /// Oturum listesi aynı kutuyu gösterir ama yazılan YENİ bir oturum açar.
    private static let sessionListKeys = #"\benter to (return|create|open)\b"#

    public static func promptLine(in screen: TerminalScreen) -> TerminalPromptLine {
        guard screen.cursor != nil, !screen.lines.isEmpty else { return .unknown }
        guard let box = box(in: screen), !isShellMode(box, in: screen), !isSessionList(screen, below: box) else { return .blocked }
        let rows = screen.rows[box].map(typedText)
        let text = TerminalPromptText.unwrapped(rows, width: screen.rows[box.lowerBound].count - indent)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        let hasChip = text.range(of: TerminalPromptText.chip, options: .regularExpression) != nil
        return .draft(text, isComplete: !hasChip && screen.rows[box.lowerBound].first?.character == glyph)
    }

    /// Klavyeyi tutan ekran kullanıcıdan bir şey bekliyor (açılış ya da yeniden
    /// çizim değil).
    public static func showsDialog(_ screen: TerminalScreen) -> Bool {
        if let box = box(in: screen) { return isShellMode(box, in: screen) || isSessionList(screen, below: box) }
        // Dar kartta ipucu satırı sarılır.
        let hints = screen.lines.filter { !$0.isEmpty }.suffix(hintRows)
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        return hints.range(of: dialogKeys, options: .regularExpression) != nil
    }

    /// Alt çizgi satırında başka bir şey yoktur; üst çizginin içinde oturumun
    /// adı yazabilir ama hep çizgiyle biter.
    private static func box(in screen: TerminalScreen) -> Range<Int>? {
        for bottom in screen.rows.indices.reversed() where isRule(screen.rows[bottom]) {
            guard let top = screen.rows[..<bottom].lastIndex(where: { lastCharacter($0) == rule }), top + 1 < bottom else { continue }
            let first = screen.rows[top + 1].first?.character
            if first == glyph || first == shellGlyph || screen.rows[top].contains(where: { $0.character == scrollMark }) {
                return top + 1 ..< bottom
            }
        }
        return nil
    }

    private static func isRule(_ row: [TerminalScreen.Cell]) -> Bool {
        let line = row.prefix { $0.character == rule }
        return line.count >= minimumRule && row.dropFirst(line.count).allSatisfy { $0.character == " " }
    }

    private static func lastCharacter(_ row: [TerminalScreen.Cell]) -> Character? {
        row.last { $0.character != " " }?.character
    }

    private static func isShellMode(_ box: Range<Int>, in screen: TerminalScreen) -> Bool {
        screen.rows[box.lowerBound].first?.character == shellGlyph
    }

    private static func isSessionList(_ screen: TerminalScreen, below box: Range<Int>) -> Bool {
        screen.lines.dropFirst(box.upperBound).contains { $0.range(of: sessionListKeys, options: .regularExpression) != nil }
    }

    /// Soluk hücreler yer tutucudur. İmleç ters renkli bir hücredir ve boş
    /// kutuda yer tutucunun ilk harfini kaplar.
    private static func typedText(_ row: [TerminalScreen.Cell]) -> String {
        let cells = row.dropFirst(indent)
        let typed = cells.enumerated().filter { offset, cell in
            if cell.style.contains(.dim) { return false }
            guard cell.style.contains(.inverse) else { return true }
            return cells.dropFirst(offset + 1).first?.style.contains(.dim) != true
        }
        return TerminalScreen.text(typed.map(\.element))
    }
}
