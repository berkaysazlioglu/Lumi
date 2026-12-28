import Foundation

/// Codex'in numaralı menüleri ve seçicileri.
public extension CodexScreen {
    /// Klavyeyi tutan işaretli (`› 1.`) menü. Pencere sohbetin üstüne açılmış
    /// olabilir: satırlar işaretin sütunundan okunur.
    static func menu(in screen: TerminalScreen) -> TerminalScreenMenu? {
        guard composer(in: screen) == nil, let marker = marker(in: screen, where: { option($0) != nil }) else { return nil }
        let rows = screen.rows.map { slice($0, from: marker.column) }
        guard let marked = option(rows[marker.row]) else { return nil }
        var first = marker.row
        var expected = marked.number
        while expected > 1 {
            guard let above = rows[..<first].lastIndex(where: { option($0)?.number == expected - 1 }) else { return nil }
            first = above
            expected -= 1
        }
        let options = options(in: rows, from: first)
        guard !options.isEmpty else { return nil }
        let heading = heading(in: rows, above: first)
        return TerminalScreenMenu(title: heading.title, context: heading.context, options: options)
    }

    /// Plan turu bitince açılan menü; hiçbir hook bildirmez.
    static func planMenu(in screen: TerminalScreen) -> TerminalScreenMenu? {
        menu(in: screen).flatMap { $0.title.hasPrefix("Implement this plan") ? $0 : nil }
    }

    /// Rakamı kart basabilir mi. Açılış menülerinde (`Hooks need review`) rakam
    /// yalnız işareti taşır; tanınmayan menü terminalde cevaplanır.
    static func isAnswerable(_ menu: TerminalScreenMenu) -> Bool {
        ["Would you like to", "Implement this plan", fullAccessTitle].contains(where: menu.title.hasPrefix)
    }

    static let fullAccessTitle = "Enable full access"

    // MARK: - Soru ekranı

    struct Question: Sendable, Equatable {
        /// 1'den başlar.
        public let index: Int
        public let total: Int
        public let title: String
        /// Not alanı açık: rakamlar metne yazılırdı.
        public let isTypingNote: Bool
    }

    static func question(in screen: TerminalScreen) -> Question? {
        let lines = screen.lines
        guard let row = lines.lastIndex(where: { questionNumbers($0) != nil }), let numbers = questionNumbers(lines[row]) else { return nil }
        let title = lines[(row + 1)...].prefix { !$0.isEmpty && option(Substring($0.drop { $0 == " " })) == nil }
        return Question(
            index: numbers.index, total: numbers.total,
            title: title.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " "),
            isTypingNote: lines.last?.contains("clear notes") == true
        )
    }

    /// `Submit with unanswered questions?` — Enter onaylar.
    static func asksToSubmitUnanswered(_ screen: TerminalScreen) -> Bool {
        menu(in: screen)?.title.hasPrefix("Submit with unanswered") == true
    }

    private static func questionNumbers(_ line: String) -> (index: Int, total: Int)? {
        let words = line.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard words.count >= 2, words[0] == "Question" else { return nil }
        let parts = words[1].split(separator: "/").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    // MARK: - Seçiciler

    enum Picker: String, Sendable {
        case permissions = "Update Model Permissions"
        case model = "Select Model and Effort"
        case effort = "Select Reasoning Level for"
        case advancedEffort = "Advanced Reasoning"
    }

    static func picker(in screen: TerminalScreen) -> Picker? {
        guard composer(in: screen) == nil else { return nil }
        // Kısa kartta başlık yukarı kaymış olabilir; en alttaki başlık geçerlidir.
        for line in screen.lines.reversed() {
            let text = line.trimmingCharacters(in: .whitespaces)
            for picker in [Picker.permissions, .model, .effort, .advancedEffort] where text.hasPrefix(picker.rawValue) { return picker }
        }
        return nil
    }

    /// Seçicide işaretli satırın adı; dokuzuncudan sonrakiler numarasızdır.
    static func markedLabel(in screen: TerminalScreen) -> String? {
        guard composer(in: screen) == nil, let marker = marker(in: screen, where: { _ in true }) else { return nil }
        let row = slice(screen.rows[marker.row], from: marker.column)
        if let option = option(row) { return plainLabel(split(option.label).label) }
        let label = split(String(row.dropFirst()).trimmingCharacters(in: .whitespaces)).label
        return label.isEmpty ? nil : plainLabel(label)
    }

    /// Seçim yalnız bu oturuma uygulanabilir (`s session`); yoksa Enter
    /// kullanıcının varsayılanını değiştirir.
    static func offersSessionOnly(_ screen: TerminalScreen) -> Bool {
        screen.lines.contains { $0.contains("s session") }
    }

    /// Aynı ad mı: `GPT-6-Astra` ↔ `GPT-6 Astra`.
    static func isSameName(_ lhs: String, _ rhs: String) -> Bool {
        func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." } }
        return key(lhs) == key(rhs)
    }

    // MARK: - Konuşmayı geri sarma

    /// Boş kutuda ilk Esc'ten sonra: ikincisi eski mesajları açar.
    static func isRewindArmed(_ screen: TerminalScreen) -> Bool {
        screen.lines.suffix(3).contains { $0.contains("esc again to edit previous") }
    }

    /// Eski mesajlar arasında geziliyor mu.
    static func isBrowsingPrompts(_ screen: TerminalScreen) -> Bool {
        screen.lines.suffix(3).contains { $0.contains("↵ rewind") }
    }

    /// Gezilirken ters renkle işaretlenen mesaj.
    static func selectedPrompt(in screen: TerminalScreen) -> String? {
        guard isBrowsingPrompts(screen) else { return nil }
        let isSelected = { (row: [TerminalScreen.Cell]) in
            row.dropFirst(indent).contains { $0.style.contains(.inverse) && $0.character != " " }
        }
        let isPrompt = { (row: [TerminalScreen.Cell]) in row.first.map { glyphs.contains($0.character) } == true }
        guard let top = screen.rows.lastIndex(where: { isPrompt($0) && isSelected($0) }) else { return nil }
        let end = screen.rows[(top + 1)...].firstIndex { !isSelected($0) || isPrompt($0) } ?? screen.rows.count
        let rows = screen.rows[top ..< end].map { row in
            TerminalScreen.text(row.dropFirst(indent).filter { $0.style.contains(.inverse) })
        }
        return TerminalPromptText.unwrapped(rows, width: screen.rows[top].count - indent)
    }
}

// MARK: - Satırları okumak

extension CodexScreen {
    /// Klavyenin menüde olduğu işaret: kalın ama soluk olmayan `›`.
    private static func marker(
        in screen: TerminalScreen, where accepts: (Substring) -> Bool
    ) -> (row: Int, column: Int)? {
        for index in screen.rows.indices.reversed() {
            let row = screen.rows[index]
            guard let column = row.firstIndex(where: { glyphs.contains($0.character) && !$0.style.contains(.dim) }),
                  accepts(slice(row, from: column)) else { continue }
            return (index, column)
        }
        return nil
    }

    private static func slice(_ row: [TerminalScreen.Cell], from column: Int) -> Substring {
        Substring(TerminalScreen.text(row.dropFirst(column)))
    }

    /// İpucu satırı olmayan menü (`Background server has…`): işaretli numaranın
    /// komşusu da numaralıdır. Kutu zeminli çizilir, menü satırı çizilmez.
    static func isBareMenuRow(_ index: Int, in screen: TerminalScreen) -> Bool {
        let rows = screen.rows
        guard rows[index].first?.style.contains(.filled) != true,
              let number = option(slice(rows[index], from: 0))?.number else { return false }
        return [(index - 1, number - 1), (index + 1, number + 1)].contains { row, expected in
            rows.indices.contains(row) && option(slice(rows[row], from: 0))?.number == expected
        }
    }

    /// `› 1. Yes, proceed (y)` ya da `  2. …`.
    private static func option(_ row: Substring) -> (number: Int, label: String)? {
        let body = row.drop { $0 == " " || glyphs.contains($0) }
        let digits = body.prefix(while: \.isNumber)
        guard (1 ... 2).contains(digits.count), let number = Int(digits), body.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        let label = body.dropFirst(digits.count + 2).trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? nil : (number, label)
    }

    private static func options(in rows: [Substring], from first: Int) -> [TerminalScreenMenu.Option] {
        /// Numaranın sağı: sarılan satırlar buradan devam eder.
        let continuation = 4
        var options: [(number: Int, label: String, detail: String)] = []
        for row in rows[first...] {
            if let next = option(row) {
                guard next.number == options.count + 1 else { break }
                let parts = split(next.label)
                options.append((next.number, parts.label, parts.detail))
                continue
            }
            let text = row.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, row.prefix(while: { $0 == " " }).count >= continuation, let last = options.last else { break }
            if last.detail.isEmpty {
                options[options.count - 1].label += " " + text
            } else {
                options[options.count - 1].detail += " " + text
            }
        }
        return options.map { TerminalScreenMenu.Option(number: $0.number, label: plainLabel($0.label), detail: $0.detail) }
    }

    /// Ad ile açıklama arasında en az iki boşluk vardır.
    private static func split(_ text: String) -> (label: String, detail: String) {
        guard let gap = text.range(of: "  ") else { return (text, "") }
        return (String(text[..<gap.lowerBound]), text[gap.upperBound...].trimmingCharacters(in: .whitespaces))
    }

    /// Kısayol ve durum ekleri (`(y)`, `(current)`) düşer.
    private static func plainLabel(_ label: String) -> String {
        label.replacingOccurrences(
            of: #"( \((y|a|p|d|n|esc|current|default)\))+$"#, with: "", options: .regularExpression
        )
    }

    private static let titles = [
        "Would you like to", "Implement this plan", fullAccessTitle, "Submit with unanswered", "Do you want",
    ]

    /// Başlık + açıklama: seçeneklerin üstünden iki boş satıra kadar.
    private static func heading(in rows: [Substring], above first: Int) -> (title: String, context: String) {
        var block: [String] = []
        var blanks = 0
        for row in rows[..<first].reversed() {
            let text = row.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                blanks += 1
                if blanks > 1, !block.isEmpty { break }
                continue
            }
            blanks = 0
            block.insert(text, at: 0)
            if titles.contains(where: text.hasPrefix) { break }
        }
        return (block.first ?? "", block.dropFirst().joined(separator: "\n"))
    }
}
