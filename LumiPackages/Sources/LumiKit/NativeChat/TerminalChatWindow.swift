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
    /// Bir sayfanın ağırlık bütçesi (≈ karakter).
    public static let pageBudget = 30_000
    /// Sayfa en az / en çok bu kadar satır taşır: dev mesajlarda bile birkaç
    /// satır birlikte görünür, minik araç satırları sayfayı sınırsız uzatmaz.
    public static let minimumPageEntries = 4
    public static let maximumPageEntries = 80
    /// Kuyruk penceresi (sohbetin sonu) dipteyken bu ağırlığı aşarsa tek
    /// sayfaya kırpılır — uzun bir oturum pencereyi sınırsız büyütmez.
    public static let trimBudget = 3 * pageBudget

    /// Satırın çizim maliyetinin kaba ölçüsü.
    public static func weight(of entry: TerminalChatEntry) -> Int {
        let fixed = 300
        return fixed + entry.text.utf8.count + entry.tools.count * 100 + entry.images.count * 1_500
    }

    public static func weight(of entries: ArraySlice<TerminalChatEntry>) -> Int {
        entries.reduce(0) { $0 + weight(of: $1) }
    }

    /// `end`'de (hariç) biten sayfanın ilk satırı.
    public static func pageStart(in entries: [TerminalChatEntry], endingAt end: Int) -> Int {
        let end = min(max(end, 0), entries.count)
        var start = end
        var total = 0
        while start > 0, end - start < maximumPageEntries {
            let next = weight(of: entries[start - 1])
            if end - start >= minimumPageEntries, total + next > pageBudget { break }
            total += next
            start -= 1
        }
        return start
    }

    /// `start`'ta başlayan sayfanın sonu (hariç).
    public static func pageEnd(in entries: [TerminalChatEntry], startingAt start: Int) -> Int {
        let start = min(max(start, 0), entries.count)
        var end = start
        var total = 0
        while end < entries.count, end - start < maximumPageEntries {
            let next = weight(of: entries[end])
            if end - start >= minimumPageEntries, total + next > pageBudget { break }
            total += next
            end += 1
        }
        return end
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
