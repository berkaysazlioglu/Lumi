import Foundation

/// Model kimliğinden / `/model` çıktısından chat'te gösterilen ad (karar 196).
public enum ClaudeModelName {
    private static let claudePrefix = "claude-"
    private static let announcement = "Set model to "
    private static let dateTokenLength = 8
    /// Duyurudaki adın bittiği yerler (`… and saved as your default`).
    private static let announcementTerminators = [" and ", " with ", " (", "\n"]

    /// `claude-fable-5-2` → `Fable 5.2`, `claude-3-5-sonnet-20241022` →
    /// `Sonnet 3.5`. Claude olmayan kimlik (özel model kaydı) aynen döner;
    /// harness'in sentetik kayıtları (`<synthetic>`) model değildir.
    public static func displayName(_ id: String) -> String? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return nil }
        let base = trimmed.split(separator: "[").first.map(String.init) ?? trimmed
        guard base.lowercased().hasPrefix(claudePrefix) else { return base }
        var words: [String] = []
        var numbers: [String] = []
        for token in base.dropFirst(claudePrefix.count).split(separator: "-") {
            if token.allSatisfy(\.isNumber) {
                if token.count < dateTokenLength { numbers.append(String(token)) }
            } else if token.lowercased() != "latest" {
                words.append(token.prefix(1).uppercased() + token.dropFirst())
            }
        }
        let name = (words + (numbers.isEmpty ? [] : [numbers.joined(separator: ".")])).joined(separator: " ")
        return name.isEmpty ? base : name
    }

    /// `/model` çıktısı: ``Set model to `Opus 5.5` and saved…`` → `Opus 5.5`.
    public static func announcedName(in text: String) -> String? {
        guard let start = text.range(of: announcement) else { return nil }
        let rest = text[start.upperBound...]
        let name: Substring
        if rest.hasPrefix("`"), let close = rest.dropFirst().firstIndex(of: "`") {
            name = rest[rest.index(after: rest.startIndex)..<close]
        } else {
            let end = announcementTerminators.compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
            name = rest[..<end]
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
