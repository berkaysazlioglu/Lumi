import SwiftUI

/// Render edilmiş markdown metninde arama vurgusu (karar 152 — chat araması).
/// Eşleşmeler karakter ofsetiyle bulunur ve her biri taze indekslerle boyanır:
/// `AttributedString` değişince eski indeksleri geçersiz sayar.
struct MarkdownTextHighlight: Equatable {
    private static let backgroundOpacity = 0.4

    let needle: String
    let options: String.CompareOptions

    func apply(to text: AttributedString) -> AttributedString {
        let plain = String(text.characters)
        var spans: [(start: Int, length: Int)] = []
        var searchRange = plain.startIndex..<plain.endIndex
        while let match = plain.range(of: needle, options: options, range: searchRange), !match.isEmpty {
            spans.append((
                plain.distance(from: plain.startIndex, to: match.lowerBound),
                plain.distance(from: match.lowerBound, to: match.upperBound)
            ))
            searchRange = match.upperBound..<plain.endIndex
        }
        guard !spans.isEmpty else { return text }
        var result = text
        for span in spans {
            let lower = result.index(result.startIndex, offsetByCharacters: span.start)
            let upper = result.index(lower, offsetByCharacters: span.length)
            result[lower..<upper].backgroundColor = Theme.warning.opacity(Self.backgroundOpacity)
        }
        return result
    }
}
