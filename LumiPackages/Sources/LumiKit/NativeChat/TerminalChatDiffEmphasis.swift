import Foundation

/// Fark satırının içinde gerçekten değişen karakterler (karar 214): silinen
/// blokla onu izleyen eklenen blok aynı uzunluktaysa satırlar sırayla eşlenir
/// ve ortak baş / son dışında kalan aralık vurgulanır.
public enum TerminalChatDiffEmphasis {
    /// Satırın bundan çoğu değiştiyse vurgu bir şey anlatmaz.
    private static let maxChangedShare = 0.7

    /// `hunk.lines` indeksi → karakter aralığı.
    public static func ranges(in hunk: DiffHunk) -> [Int: Range<Int>] {
        var result: [Int: Range<Int>] = [:]
        var index = 0
        let lines = hunk.lines
        while index < lines.count {
            let removed = run(of: .deletion, in: lines, from: index)
            let added = run(of: .addition, in: lines, from: removed.upperBound)
            if !removed.isEmpty, removed.count == added.count {
                for (old, new) in zip(removed, added) {
                    guard let pair = changed(lines[old].text, lines[new].text) else { continue }
                    if !pair.old.isEmpty { result[old] = pair.old }
                    if !pair.new.isEmpty { result[new] = pair.new }
                }
            }
            index = max(added.upperBound, index + 1)
        }
        return result
    }

    private static func run(of kind: DiffLine.Kind, in lines: [DiffLine], from start: Int) -> Range<Int> {
        var end = start
        while end < lines.count, lines[end].kind == kind { end += 1 }
        return start..<end
    }

    private static func changed(_ old: String, _ new: String) -> (old: Range<Int>, new: Range<Int>)? {
        let before = Array(old)
        let after = Array(new)
        var head = 0
        while head < min(before.count, after.count), before[head] == after[head] { head += 1 }
        var tail = 0
        while tail < min(before.count, after.count) - head, before[before.count - 1 - tail] == after[after.count - 1 - tail] {
            tail += 1
        }
        let pair = (old: head..<(before.count - tail), new: head..<(after.count - tail))
        let longest = max(before.count, after.count)
        guard longest > 0, Double(max(pair.old.count, pair.new.count)) <= Double(longest) * maxChangedShare else { return nil }
        return pair
    }
}
