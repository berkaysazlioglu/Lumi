import Foundation

/// Codex TUI'sinin ekranını okumak (karar 214). Kurallar gerçek Codex 0.180
/// ekranlarından ölçüldü; hiçbiri eşleşmezse yazılmaz, tahmin edilmez.
public enum CodexScreen {
    /// `»`: Ultra seviyesinde.
    static let glyphs: Set<Character> = ["›", "»"]
    private static let shellGlyph: Character = "!"
    static let indent = 2
    /// Yan sohbet aynı kutuyu gösterir ama mesaj ana konuşmaya gitmez.
    private static let sideConversation = "Side from main thread"
    private static let planMode = "Plan mode"
    /// Alttaki ipucu satırları için bakılan dolu satır sayısı.
    private static let hintRows = 3
    /// `esc close`, `esc back`… — klavyeyi menü ya da pager tutuyor.
    private static let menuKeys = #"\besc (to )?(go back|back|cancel|close|skip|exit)\b|\benter to submit (answer|all)\b|\benter (select|confirm|default)\b|\bpress enter to (confirm|continue)\b"#

    /// Kutunun ekrandaki satırları.
    struct Composer {
        let rows: Range<Int>
        let isShell: Bool
    }

    // MARK: - Mesaj kutusu

    public static func promptLine(in screen: TerminalScreen) -> TerminalPromptLine {
        guard screen.cursor != nil, !screen.lines.isEmpty else { return .unknown }
        guard let composer = composer(in: screen), !composer.isShell, !isSideConversation(screen, below: composer) else {
            return .blocked
        }
        let rows = screen.rows[composer.rows].map { TerminalScreen.text($0.dropFirst(indent).filter(isTyped)) }
        let width = (screen.rows[composer.rows.lowerBound].count) - indent
        let text = TerminalPromptText.unwrapped(rows, width: width).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        let hasChip = text.range(of: TerminalPromptText.chip, options: .regularExpression) != nil
        let isScrolled = screen.rows[composer.rows].contains { row in
            row.contains { $0.style.contains(.dim) && ($0.character == "↑" || $0.character == "↓") }
        }
        return .draft(text, isComplete: !hasChip && !isScrolled)
    }

    /// Klavyeyi tutan ekran kullanıcıdan bir şey bekliyor (açılış ya da yeniden
    /// çizim değil).
    public static func showsDialog(_ screen: TerminalScreen) -> Bool {
        if let composer = composer(in: screen) { return composer.isShell || isSideConversation(screen, below: composer) }
        return showsMenuKeys(screen) || menu(in: screen) != nil
    }

    public static func composer(isVisibleIn screen: TerminalScreen) -> Bool {
        composer(in: screen) != nil
    }

    /// Kutu, klavye ondaysa. İmleç kutunun dışındaysa (kutunun üstüne açılan
    /// pencere, yan panel) yazılan metin oraya giderdi.
    static func composer(in screen: TerminalScreen) -> Composer? {
        guard let cursor = screen.cursor, !showsMenuKeys(screen),
              let top = screen.rows.lastIndex(where: isPromptRow), !isBareMenuRow(top, in: screen) else { return nil }
        let isFilled = screen.rows[top][0].style.contains(.filled)
        let end = screen.rows[(top + 1)...].firstIndex { row in
            isFilled ? row.first?.style.contains(.filled) != true : TerminalScreen.text(row).isEmpty
        } ?? screen.rows.count
        // Zeminsiz temada boş satırdan sonrası okunmaz; imleç oradaysa taslak sürüyordur.
        let rows = top ..< max(end, isFilled ? end : min(cursor.row, screen.rows.count - 1) + 1)
        guard rows.contains(cursor.row) else { return nil }
        return Composer(rows: rows, isShell: screen.rows[top][0].character == shellGlyph)
    }

    /// Kutunun işareti kalındır; sohbetteki eski mesajların işareti ayrıca soluktur.
    private static func isPromptRow(_ row: [TerminalScreen.Cell]) -> Bool {
        guard let first = row.first, glyphs.contains(first.character) || first.character == shellGlyph else { return false }
        return first.style.contains(.bold) && !first.style.contains(.dim)
    }

    /// Yer tutucu soluktur; boş kutunun çevresinde gezen yıldızlar Braille'dir.
    private static func isTyped(_ cell: TerminalScreen.Cell) -> Bool {
        guard !cell.style.contains(.dim) else { return false }
        return !cell.character.unicodeScalars.contains { (0x2800 ... 0x28FF).contains($0.value) }
    }

    private static func isSideConversation(_ screen: TerminalScreen, below composer: Composer) -> Bool {
        screen.lines.dropFirst(composer.rows.upperBound).contains { $0.contains(sideConversation) }
    }

    /// `enter insert · esc close` kutunun üstündeki öneri listesidir: metin yine kutuya gider.
    private static func showsMenuKeys(_ screen: TerminalScreen) -> Bool {
        screen.lines.filter { !$0.isEmpty }.suffix(hintRows).contains { line in
            line.range(of: menuKeys, options: [.regularExpression, .caseInsensitive]) != nil && !line.contains("insert ·")
        }
    }

    // MARK: - Durum satırı

    public struct Status: Sendable, Equatable {
        public let modelTitle: String
        public let effortID: String?
    }

    /// `GPT-6.3 Astra high · ~/repo`. Kullanıcı satırı değiştirdiyse `nil`.
    public static func status(in screen: TerminalScreen) -> Status? {
        guard let composer = composer(in: screen),
              let line = screen.lines.dropFirst(composer.rows.upperBound).first(where: { !$0.isEmpty }),
              let head = line.components(separatedBy: " · ").first, head != line else { return nil }
        var words = head.split(separator: " ").map(String.init)
        if words.last == "fast" { words.removeLast() }
        guard words.count > 1, let last = words.last, CodexEffort.ids.contains(last) else { return nil }
        return Status(modelTitle: words.dropLast().joined(separator: " "), effortID: last)
    }

    /// `nil` = kutu görünmüyor, mod bilinmiyor.
    public static func isPlanMode(in screen: TerminalScreen) -> Bool? {
        guard let composer = composer(in: screen) else { return nil }
        return screen.lines.dropFirst(composer.rows.upperBound).contains { $0.contains(planMode) }
    }

    /// `/x` tanınmadı: komut kutuda kalır.
    public static func rejectedCommand(in screen: TerminalScreen, _ command: String) -> Bool {
        screen.lines.contains { $0.contains("Unrecognized command '\(command)'") }
    }
}

/// Codex'in effort seviyeleri: rollout'taki kimlik ↔ seçici ekrandaki ad.
public enum CodexEffort {
    public static let ids = ["minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"]

    public static func title(_ id: String) -> String {
        id == "xhigh" ? "Extra high" : id.prefix(1).uppercased() + id.dropFirst()
    }

    /// Bu seviyeler `More reasoning…` satırının ardındadır.
    private static let advanced: Set<String> = ["max", "ultra", "persistent"]

    public static func isAdvanced(_ id: String) -> Bool { advanced.contains(id) }
}
