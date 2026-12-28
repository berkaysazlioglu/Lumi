import Foundation

/// TUI'de açık olan numaralı seçim menüsü, ekrandan okunmuş (karar 211): izin
/// ve plan onayı, `/rewind` seçenekleri. `parse` Claude'unkini okur; Codex'inki
/// `CodexScreen.menu`'dedir.
///
/// Seçenekler sabit değildir — aynı aracın izni bir oturumda üç, ötekinde dört
/// seçenek sunar ve `2`'nin anlamı değişir ("always allow…", "switch to
/// accept edits"). Hook gövdesi bunu söylemez; doğru cevabı verebilen tek
/// kaynak kullanıcının terminalde göreceği menünün kendisidir.
public struct TerminalScreenMenu: Sendable, Equatable {
    public struct Option: Sendable, Equatable, Identifiable {
        /// Basılacak rakam.
        public let number: Int
        public let label: String
        /// Seçeneğin yanındaki açıklama (Codex).
        public let detail: String

        public init(number: Int, label: String, detail: String = "") {
            self.number = number
            self.label = label
            self.detail = detail
        }

        public var id: Int { number }

        /// Seçilince metin isteyen satır (`Tell Claude what to change`).
        public var takesText: Bool {
            TerminalScreenMenu.textEntryPrefixes.contains { label.hasPrefix($0) }
        }

        public var isRejection: Bool { label == TerminalScreenMenu.rejection }
    }

    /// Düz ret satırı (`4. No`).
    static let rejection = "No"

    /// Menünün hemen üstündeki satır (`Do you want to proceed?`).
    public let title: String
    /// Menünün üstündeki açıklama (neye izin istendiği). Eşitliğe girer:
    /// aynı seçenekli iki ardışık izin böyle ayırt edilir.
    public let context: String
    public let options: [Option]

    public init(title: String, context: String = "", options: [Option]) {
        self.title = title
        self.context = context
        self.options = options
    }

    static let textEntryPrefixes = ["Tell Claude", "Type something"]
    static let marker: Character = "❯"
    private static let frame: Set<Character> = ["│", "┃", "|"]

    /// Ekranın en altındaki işaretli (`❯ 1.`) menü; yoksa `nil`. Planın
    /// içindeki numaralı listeler işaretsiz olduğu için karışmaz.
    public static func parse(_ lines: [String]) -> TerminalScreenMenu? {
        let rows = lines.map(unframed)
        guard let marked = rows.lastIndex(where: { optionRow($0)?.isMarked == true }),
              let markedRow = optionRow(rows[marked]) else { return nil }
        // Seçenekler 1'den başlar: işaretli satırdan yukarı doğru 1 aranır.
        var first = marked
        var expected = markedRow.number
        while expected > 1 {
            guard let above = rows[..<first].lastIndex(where: { optionRow($0)?.number == expected - 1 }) else { return nil }
            first = above
            expected -= 1
        }
        var options: [Option] = []
        var index = first
        while index < rows.count {
            if let row = optionRow(rows[index]) {
                guard row.number == options.count + 1 else { break }
                options.append(Option(number: row.number, label: row.label))
            } else {
                // Sarılan etiket numaranın sağından devam eder; daha soldaki
                // satır menünün altındaki ipucudur.
                let text = rows[index].trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, indentation(rows[index]) > markedRow.column, let last = options.last else { break }
                if !last.takesText {
                    options[options.count - 1] = Option(number: last.number, label: last.label + " " + text)
                }
            }
            index += 1
        }
        guard options.count > 1 else { return nil }
        let above = rows[..<first].map { $0.trimmingCharacters(in: .whitespaces) }
        let dialog = above[((above.lastIndex(where: isRule) ?? -1) + 1)...].filter { !$0.isEmpty && !isInnerRule($0) }
        return TerminalScreenMenu(
            title: dialog.last ?? "", context: dialog.dropLast().joined(separator: "\n"), options: options
        )
    }

    private static let rules: Set<Character> = ["─", "▔", "━"]
    private static let innerRule: Character = "╌"
    private static let minimumRuleLength = 8

    /// Diyaloğu ekranın geri kalanından ayıran çizgi.
    private static func isRule(_ line: String) -> Bool {
        line.count >= minimumRuleLength && line.allSatisfy(rules.contains)
    }

    private static func isInnerRule(_ line: String) -> Bool {
        line.count >= minimumRuleLength && line.allSatisfy { $0 == innerRule }
    }

    private struct OptionRow {
        let number: Int
        let label: String
        let isMarked: Bool
        /// Rakamın sütunu.
        let column: Int
    }

    private static func optionRow(_ line: String) -> OptionRow? {
        var column = 0
        var rest = Substring(line)
        var isMarked = false
        while let character = rest.first, character == " " || character == marker {
            if character == marker { isMarked = true }
            rest = rest.dropFirst()
            column += 1
        }
        let digits = rest.prefix(while: \.isNumber)
        guard (1...2).contains(digits.count), let number = Int(digits) else { return nil }
        rest = rest.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        let label = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : OptionRow(number: number, label: label, isMarked: isMarked, column: column)
    }

    private static func indentation(_ line: String) -> Int {
        line.prefix { $0 == " " }.count
    }

    /// Eski sürümler menüyü çerçeve içinde çizer: kenar çizgileri boşluk sayılır.
    private static func unframed(_ line: String) -> String {
        guard let first = line.first(where: { $0 != " " }), frame.contains(first) else { return line }
        return String(line.map { frame.contains($0) ? " " : $0 })
    }
}

/// `/rewind` ekranı (karar 211): gönderilmiş mesajların listesi, işaret
/// (`❯`) ↑ ile yukarı taşınır.
public enum TerminalRewindScreen {
    private static let heading = "Rewind"
    private static let currentRow = "(current)"
    /// Liste kaydırılınca `(current)` ekrandan çıkar; ipucu satırı kalır.
    private static let listHint = "enter to continue"
    private static let ellipsis = "…"

    /// Mesaj listesi açık mı.
    public static func isListOpen(_ lines: [String]) -> Bool {
        lines.contains { $0.trimmingCharacters(in: .whitespaces) == heading }
            && lines.contains { $0.contains(currentRow) || $0.contains(listHint) }
    }

    /// `/rewind`'ın herhangi bir adımı (liste ya da seçenekler) ekranda mı.
    public static func isOpen(_ lines: [String]) -> Bool {
        lines.contains { $0.trimmingCharacters(in: .whitespaces) == heading }
            && lines.contains { $0.contains("esc to go back") || $0.contains("esc to cancel") }
    }

    /// İşaretli satırın metni; liste açık değilse `nil`.
    public static func markedRow(_ lines: [String]) -> String? {
        guard isListOpen(lines),
              let row = lines.last(where: { $0.trimmingCharacters(in: .whitespaces).first == TerminalScreenMenu.marker })
        else { return nil }
        return String(row.trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    /// Listedeki satır bu mesaj mı. Claude yalnız ilk satırı yazar ve sığmayanı
    /// `…` ile keser.
    public static func matches(row: String, prompt: String) -> Bool {
        let target = normalized(prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
        let shown = normalized(row)
        guard !target.isEmpty, !shown.isEmpty else { return false }
        guard shown.hasSuffix(ellipsis) else { return shown == target }
        let head = shown.dropLast(ellipsis.count).trimmingCharacters(in: .whitespaces)
        return !head.isEmpty && target.hasPrefix(head)
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
