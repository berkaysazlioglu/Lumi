import Foundation

/// Sohbetin sağ kenarındaki mesaj rayının saf kuralları (karar 214): kullanıcının
/// her mesajı bir çentik; uzun sohbette eşit aralıkla örneklenir.
public enum TerminalChatRail {
    public struct Prompt: Sendable, Equatable, Identifiable {
        /// Mesajın satır kimliği.
        public let id: String
        /// Tek satıra indirilmiş metin; yalnız görselse "Image attachment".
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public static let maximumTicks = 20
    public static let minimumTicks = 3
    /// Rayın liste yüksekliğindeki en büyük payı.
    public static let heightShare = 0.7
    /// Önizlemede bir mesajdan / cevaptan gösterilen karakter.
    private static let previewLength = 200

    /// Kullanıcının mesajları, eskiden yeniye; bekleyen balonlar hariç.
    public static func prompts(in entries: [TerminalChatEntry]) -> [Prompt] {
        entries.compactMap { entry in
            guard isPrompt(entry) else { return nil }
            let text = singleLine(entry.text)
            return Prompt(id: entry.id, title: text.isEmpty ? "Image attachment" : text)
        }
    }

    public static func isPrompt(_ entry: TerminalChatEntry) -> Bool {
        entry.author == .user && entry.kind == .message && !entry.isPending
    }

    /// Mesajın cevabının başı: o mesajdan sonraki, bir sonraki mesajdan önceki
    /// son cevap. İşin yanında söylenen söz (`isNarration`) cevap değildir.
    public static func reply(to id: String, in entries: [TerminalChatEntry]) -> String? {
        guard let start = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let turn = entries[(start + 1)...].prefix { !isPrompt($0) }
        guard let answer = turn.last(where: {
            $0.author == .assistant && $0.kind == .message && !$0.isNarration && !$0.text.isEmpty
        }) else { return nil }
        return singleLine(answer.text)
    }

    /// Yüksekliğe sığan çentik sayısı.
    public static func capacity(listHeight: Double, pitch: Double) -> Int {
        guard pitch > 0, listHeight > 0 else { return minimumTicks }
        return min(maximumTicks, max(minimumTicks, Int(listHeight * heightShare / pitch)))
    }

    /// Çizilen çentiklerin `prompts` indeksleri: ilk, son ve etkin olan hep
    /// vardır, kalanlar eşit aralıklıdır.
    public static func ticks(count: Int, active: Int?, capacity: Int) -> [Int] {
        guard count > capacity, capacity > 1 else { return Array(0..<max(0, count)) }
        var picked = (0..<capacity).map { ($0 * (count - 1) + (capacity - 1) / 2) / (capacity - 1) }
        if let active, (0..<count).contains(active), !picked.contains(active) {
            let inner = picked.indices.dropFirst().dropLast()
            // Uçlar yerinde kalır; etkin mesaj kendisine en yakın çentiğe oturur.
            guard let nearest = inner.min(by: { abs(picked[$0] - active) < abs(picked[$1] - active) }) else { return picked }
            picked[nearest] = active
        }
        return picked.sorted()
    }

    /// Görünen alanın üstündeki satırın ait olduğu mesaj: kendisi ya da ondan
    /// önceki son mesaj; hiç yoksa ilk mesaj.
    public static func activePrompt(topRowID: String?, in entries: [TerminalChatEntry]) -> String? {
        guard let topRowID, let top = entries.firstIndex(where: { $0.id == topRowID }) else { return nil }
        return (entries[...top].last(where: isPrompt) ?? entries.first(where: isPrompt))?.id
    }

    /// `index`'in iki yanındaki en çok `radius` mesaj, kendisi dahil.
    public static func neighbours(of index: Int, count: Int, radius: Int) -> Range<Int> {
        guard (0..<count).contains(index) else { return 0..<0 }
        return max(0, index - radius)..<min(count, index + radius + 1)
    }

    private static func singleLine(_ text: String) -> String {
        text.prefix(previewLength).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
