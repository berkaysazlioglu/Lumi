import Foundation

/// Chat listesinde aynı anda çizilen satır aralığının saf kuralları (karar 207).
///
/// Liste tembel değildir: SwiftUI'ın `LazyVStack`'i çizilmemiş satırların
/// yüksekliğini çizilenlerin ortalamasından tahmin eder ve chat satırları tek
/// satırlık araç özetinden yüzlerce paragraflık cevaba kadar değiştiği için
/// tahmin gerçeğin birkaç katına çıkabilir — liste o hayali belgenin dibine
/// kaydırılır ve ekran boş kalır. Yükseklikler kesin olsun diye pencere
/// bütünüyle çizilir; maliyeti sınırlamak için pencere satır sayısıyla değil
/// **ağırlıkla** (yaklaşık metin miktarı) sayfalanır.
public enum TerminalChatWindow {
    /// Bir sayfanın ağırlık bütçesi (≈ karakter; ~5 ekran). Katlanan turlarla
    /// sayfa kısa araç satırlarından değil düz metinden oluşur (karar 214).
    public static let pageBudget = 26_000
    /// Sayfa en az / en çok bu kadar satır taşır: dev mesajlarda bile birkaç
    /// satır birlikte görünür, minik araç satırları sayfayı sınırsız uzatmaz.
    public static let minimumPageEntries = 4
    public static let maximumPageEntries = 80
    /// Pencerenin ağırlık sınırı. Kuyruk penceresi (sohbetin sonu) dipteyken
    /// bunu aşarsa tek sayfaya kırpılır; kaydırdıkça uzayan pencere karşı
    /// uçtan satır bırakır (karar 210) — kare başına maliyet çizilen satır
    /// sayısıyla büyür, uzun bir oturum pencereyi sınırsız büyütmez.
    public static let trimBudget = 3 * pageBudget
    /// Kaydırırken kendiliğinden gelen satırların bütçesi (karar 210). Tam sayfa
    /// kaydırmayı ~80 ms durduruyordu; küçük adımlar sık ama fark edilmez gelir.
    public static let stepBudget = pageBudget / 6
    public static let maximumStepEntries = 12

    /// Satırın çizim maliyetinin kaba ölçüsü. Tek satırlık çubuk ve ayraçlar
    /// (karar 214) sayfayı doldurmaz.
    public static func weight(of entry: TerminalChatEntry) -> Int {
        switch entry.kind {
        case .turnBar, .divider, .reasoning:
            return lineWeight
        case .changedFiles:
            return rowWeight + (entry.changedFiles?.files.count ?? 0) * lineWeight
        case .message, .tools, .agent, .command, .notice, .report, .compaction, .alert:
            return rowWeight + entry.text.utf8.count + entry.steps.count * lineWeight + entry.images.count * imageWeight
        }
    }

    private static let rowWeight = 300
    private static let lineWeight = 100
    private static let imageWeight = 1_500

    public static func weight(of entries: ArraySlice<TerminalChatEntry>) -> Int {
        entries.reduce(0) { $0 + weight(of: $1) }
    }

    /// `end`'de (hariç) biten sayfanın ilk satırı.
    public static func pageStart(in entries: [TerminalChatEntry], endingAt end: Int) -> Int {
        start(in: entries, endingAt: end, minimum: minimumPageEntries, maximum: maximumPageEntries, budget: pageBudget)
    }

    /// `start`'ta başlayan sayfanın sonu (hariç).
    public static func pageEnd(in entries: [TerminalChatEntry], startingAt start: Int) -> Int {
        end(in: entries, startingAt: start, minimum: minimumPageEntries, maximum: maximumPageEntries, budget: pageBudget)
    }

    /// `end`'de (hariç) biten kaydırma adımının ilk satırı.
    public static func stepStart(in entries: [TerminalChatEntry], endingAt end: Int) -> Int {
        start(in: entries, endingAt: end, minimum: 1, maximum: maximumStepEntries, budget: stepBudget)
    }

    /// `start`'ta başlayan kaydırma adımının sonu (hariç).
    public static func stepEnd(in entries: [TerminalChatEntry], startingAt start: Int) -> Int {
        end(in: entries, startingAt: start, minimum: 1, maximum: maximumStepEntries, budget: stepBudget)
    }

    private static func start(
        in entries: [TerminalChatEntry], endingAt end: Int, minimum: Int, maximum: Int, budget: Int
    ) -> Int {
        let end = min(max(end, 0), entries.count)
        var start = end
        var total = 0
        while start > 0, end - start < maximum {
            let next = weight(of: entries[start - 1])
            if end - start >= minimum, total + next > budget { break }
            total += next
            start -= 1
        }
        return start
    }

    private static func end(
        in entries: [TerminalChatEntry], startingAt start: Int, minimum: Int, maximum: Int, budget: Int
    ) -> Int {
        let start = min(max(start, 0), entries.count)
        var end = start
        var total = 0
        while end < entries.count, end - start < maximum {
            let next = weight(of: entries[end])
            if end - start >= minimum, total + next > budget { break }
            total += next
            end += 1
        }
        return end
    }

    /// `trimBudget`'ı aşan aralığın sonundan satır bırakır; `keep` ve öncesi
    /// kalır (ekranda görünen satır hiçbir zaman bırakılmaz).
    public static func trimmingEnd(
        of range: Range<Int>, in entries: [TerminalChatEntry], keepingThrough keep: Int
    ) -> Range<Int> {
        var end = range.upperBound
        var total = weight(of: entries[range])
        while total > trimBudget, end > max(keep + 1, range.lowerBound) {
            end -= 1
            total -= weight(of: entries[end])
        }
        return range.lowerBound..<end
    }

    /// `trimBudget`'ı aşan aralığın başından satır bırakır; `keep` ve sonrası kalır.
    public static func trimmingStart(
        of range: Range<Int>, in entries: [TerminalChatEntry], keepingFrom keep: Int
    ) -> Range<Int> {
        var start = range.lowerBound
        var total = weight(of: entries[range])
        while total > trimBudget, start < min(keep, range.upperBound) {
            total -= weight(of: entries[start])
            start += 1
        }
        return start..<range.upperBound
    }

    /// `index` satırını içeren, onu ortalayan sayfa: yarım sayfa öncesi +
    /// yarım sayfa sonrası.
    public static func page(in entries: [TerminalChatEntry], around index: Int) -> Range<Int> {
        guard !entries.isEmpty else { return 0..<0 }
        let index = min(max(index, 0), entries.count - 1)
        var start = index
        var end = index + 1
        var before = 0
        var after = weight(of: entries[index])
        let half = pageBudget / 2
        while start > 0, index - start < maximumPageEntries / 2 {
            let next = weight(of: entries[start - 1])
            if index - start >= minimumPageEntries / 2, before + next > half { break }
            before += next
            start -= 1
        }
        while end < entries.count, end - index < maximumPageEntries / 2 {
            let next = weight(of: entries[end])
            if end - index > minimumPageEntries / 2, after + next > half { break }
            after += next
            end += 1
        }
        return start..<end
    }
}
