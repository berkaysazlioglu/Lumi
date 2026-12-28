import Foundation

/// `/context` dökümünün chat'teki hâli (karar 212).
///
/// Claude Code aynı dökümü iki kez yazar: terminal için renkli ⛁ ızgarası
/// (`local_command` çıktısı) ve hemen ardından modelin okuduğu markdown
/// tabloları (`isMeta` bir user kaydı). Chat ikincisini gösterir; ızgara
/// renksiz ve oransal yazıda okunmaz. Yalnız ızgaranın altında yazan
/// öneriler karta eklenir.
public struct TerminalChatReport: Codable, Sendable, Equatable {
    /// Her zaman görünen kısım: toplamlar, kategori tablosu ve öneriler.
    public let overview: String
    /// Uzun listeler (araçlar, skill'ler…); yoksa boş.
    public let details: String

    public init(overview: String, details: String = "") {
        self.overview = overview
        self.details = details
    }

    static let heading = "## Context Usage"
    private static let sectionPrefix = "### "
    private static let suggestionsHeading = "Suggestions"
    private static let suggestionMarkers: Set<Unicode.Scalar> = ["⚠", "ℹ"]

    /// Metin bir context dökümü değilse `nil`.
    public init?(markdown: String) {
        guard markdown.hasPrefix(Self.heading) else { return nil }
        let lines = markdown.components(separatedBy: "\n")
        let sections = lines.indices.filter { lines[$0].hasPrefix(Self.sectionPrefix) }
        guard sections.count > 1 else {
            self.init(overview: markdown.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        self.init(overview: Self.joined(lines[..<sections[1]]), details: Self.joined(lines[sections[1]...]))
    }

    /// Terminal çıktısının önerileri özetin sonuna eklenmiş hâli.
    func addingSuggestions(fromTerminalOutput output: String) -> TerminalChatReport {
        let lines = output.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let start = lines.firstIndex(of: Self.suggestionsHeading) else { return self }
        var items: [String] = []
        for line in lines[(start + 1)...] where !line.isEmpty {
            // İlk karakter değil ilk scalar: işaretin ardında görünmez bir
            // varyasyon seçici olabilir (`⚠️`).
            if let marker = line.unicodeScalars.first, Self.suggestionMarkers.contains(marker) {
                items.append("- **\(line.dropFirst().trimmingCharacters(in: .whitespaces))**")
            } else if !items.isEmpty {
                items[items.count - 1] += "  \n  \(line)"
            }
        }
        guard !items.isEmpty else { return self }
        let list = items.joined(separator: "\n")
        return TerminalChatReport(
            overview: "\(overview)\n\n\(Self.sectionPrefix)\(Self.suggestionsHeading)\n\n\(list)", details: details
        )
    }

    private static func joined(_ lines: ArraySlice<String>) -> String {
        lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
