import Foundation

/// "NEW" çizgisinin saf kuralı (karar 214): okur sohbetten ayrılıp döndüğünde
/// arada gelen ya da büyüyen ilk satırın üstüne konur. Kendi mesajları sayılmaz.
public enum TerminalChatNewMarker {
    /// Okurun kaldığı yer: son satır ve o anki boyu (yazılmakta olan cevap büyür).
    public struct Mark: Sendable, Equatable {
        public let lastID: String?
        public let size: Int

        public init(lastID: String?, size: Int) {
            self.lastID = lastID
            self.size = size
        }
    }

    /// Ham satırlardaki kaçırılan aralık; iki ucu da satır kimliğidir.
    public struct Missed: Sendable, Equatable {
        public let firstID: String
        public let lastID: String

        public init(firstID: String, lastID: String) {
            self.firstID = firstID
            self.lastID = lastID
        }
    }

    public static func mark(_ entries: [TerminalChatEntry]) -> Mark {
        Mark(lastID: entries.last?.id, size: entries.last.map(size) ?? 0)
    }

    /// `returnedAt` sonrasında yazılan satırları okur görmüştür; saati
    /// bilinmeyen satır kaçırılmış sayılır. Kalınan satır artık yoksa (`/clear`,
    /// geri sarma) kıyas yapılamaz: `nil`.
    public static func missed(
        since mark: Mark, in entries: [TerminalChatEntry], returnedAt: Date
    ) -> Missed? {
        var start = 0
        if let lastID = mark.lastID {
            guard let index = entries.lastIndex(where: { $0.id == lastID }) else { return nil }
            start = size(of: entries[index]) > mark.size && isFromAgent(entries[index]) ? index : index + 1
        }
        let arrived = entries[start...].filter { isFromAgent($0) && ($0.timestamp ?? .distantPast) <= returnedAt }
        guard let first = arrived.first, let last = arrived.last else { return nil }
        return Missed(firstID: first.id, lastID: last.id)
    }

    /// Çizginin üstüne konacağı ÇİZİLEN satır: ilk kaçırılan satır; katlı bir
    /// turun içindeyse (ya da tur çubuğunun hemen altındaysa) o turun çubuğu.
    public static func anchor(
        for missed: Missed, raw: [TerminalChatEntry], drawn: [TerminalChatEntry]
    ) -> String? {
        guard let first = raw.firstIndex(where: { $0.id == missed.firstID }),
              let last = raw[first...].firstIndex(where: { $0.id == missed.lastID }) else { return nil }
        let rows = raw[first...last].filter(isFromAgent)
        let ids = Set(rows.map(\.id))
        let turns = Set(rows.compactMap(\.turnID))
        guard let index = drawn.firstIndex(where: { entry in
            ids.contains(entry.id) || entry.turn.map { isFolded($0) && turns.contains($0.id) } == true
        }) else { return nil }
        let isUnderBar = index > 0 && drawn[index - 1].kind == .turnBar
        return isUnderBar ? drawn[index - 1].id : drawn[index].id
    }

    private static func isFolded(_ turn: TerminalChatTurn) -> Bool { turn.hiddenCount > 0 && !turn.isExpanded }

    private static func isFromAgent(_ entry: TerminalChatEntry) -> Bool {
        entry.author == .assistant && !entry.isPending
    }

    private static func size(of entry: TerminalChatEntry) -> Int {
        entry.text.utf8.count + entry.steps.count + entry.images.count + (entry.agent?.report?.utf8.count ?? 0)
    }
}
