import Foundation

/// Görseli gösterilen kullanıcı mesajında `[Image #N]` yer tutucuları (karar
/// 192): metnin başındaki ve sonundaki yer tutucular kırpılır (görsel zaten
/// balonun üstünde durur); cümle ortasındakiler metin olarak kalır ve küçük
/// resimde `#N` rozeti görünür. Yalnız gösterilen görsellerin numaraları
/// kırpılır — görseli olmayan bir `[Image #N]` metinde kalır.
public enum TerminalChatImagePlaceholders {
    public struct Display: Equatable, Sendable {
        public let text: String
        /// Metinde kalan (gösterilen görsellere ait) numaralar.
        public let inlineNumbers: Set<Int>
    }

    private static let pattern = try? NSRegularExpression(pattern: #"\[Image #([1-9][0-9]{0,5})\]"#)

    public static func display(text: String, imageNumbers: Set<Int>) -> Display {
        guard !imageNumbers.isEmpty, let pattern else { return Display(text: text, inlineNumbers: []) }
        let ns = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .filter { imageNumbers.contains(number(of: $0, in: ns)) }
        guard !matches.isEmpty else { return Display(text: text, inlineNumbers: []) }

        var lower = 0
        var upper = ns.length
        var first = 0
        var last = matches.count - 1
        // Baştan: yalnız boşlukla ayrılmış ardışık yer tutucular.
        while first <= last, isBlank(ns, from: lower, to: matches[first].range.location) {
            lower = NSMaxRange(matches[first].range)
            first += 1
        }
        while last >= first, isBlank(ns, from: NSMaxRange(matches[last].range), to: upper) {
            upper = matches[last].range.location
            last -= 1
        }
        let remaining = first <= last ? Set(matches[first...last].map { number(of: $0, in: ns) }) : []
        let trimmed = ns.substring(with: NSRange(location: lower, length: max(0, upper - lower)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Display(text: trimmed, inlineNumbers: remaining)
    }

    private static func number(of match: NSTextCheckingResult, in text: NSString) -> Int {
        Int(text.substring(with: match.range(at: 1))) ?? 0
    }

    private static func isBlank(_ text: NSString, from start: Int, to end: Int) -> Bool {
        guard end > start else { return end == start }
        return text.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
