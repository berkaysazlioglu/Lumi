import Foundation
import LumiWire

/// Terminal kartının chat görünümündeki tek balon (karar 152): kullanıcının
/// yazdığı ya da Claude'un cevapladığı METİN. Araç çağrıları, araç sonuçları
/// ve görsel referansları bu görünümde yoktur.
public struct TerminalChatEntry: Identifiable, Equatable, Sendable {
    public enum Author: Sendable, Equatable {
        case user
        case assistant
    }

    public let id: String
    public let author: Author
    public let text: String
    public let timestamp: Date?

    public init(id: String, author: Author, text: String, timestamp: Date?) {
        self.id = id
        self.author = author
        self.text = text
        self.timestamp = timestamp
    }
}

/// Transkript mesajlarından chat balonlarına saf dönüşüm.
public enum TerminalChatTranscript {
    private static let blockSeparator = "\n\n"
    private static let millisecondsPerSecond = 1000.0

    /// Yalnız metin taşıyan kullanıcı/asistan mesajları balon olur; tamamı araç
    /// çağrısı/sonucu olan kayıt (ör. `tool_result` taşıyan user turu) düşer.
    public static func entries(from messages: [ChatMessage]) -> [TerminalChatEntry] {
        messages.compactMap(entry)
    }

    static func entry(from message: ChatMessage) -> TerminalChatEntry? {
        let author: TerminalChatEntry.Author
        switch message.role {
        case .user: author = .user
        case .assistant: author = .assistant
        case .tool, .reasoning, .system: return nil
        }
        let texts = message.blocks.compactMap { block -> String? in
            guard case let .text(text, _) = block, !text.isEmpty else { return nil }
            return text
        }
        guard !texts.isEmpty else { return nil }
        return TerminalChatEntry(
            id: message.id,
            author: author,
            text: texts.joined(separator: blockSeparator),
            timestamp: message.timestampMs.map {
                Date(timeIntervalSince1970: Double($0) / millisecondsPerSecond)
            }
        )
    }
}

/// Chat araması: düz metin, isteğe bağlı büyük/küçük harf duyarlılığı.
public struct TerminalChatSearchQuery: Equatable, Sendable {
    public var text = ""
    public var isCaseSensitive = false

    public init(text: String = "", isCaseSensitive: Bool = false) {
        self.text = text
        self.isCaseSensitive = isCaseSensitive
    }

    /// Aranacak metin; boş sorgu arama değildir.
    public var needle: String? { text.isEmpty ? nil : text }

    public var compareOptions: String.CompareOptions {
        isCaseSensitive ? [] : [.caseInsensitive, .diacriticInsensitive]
    }

    public func matches(_ entry: TerminalChatEntry) -> Bool {
        guard let needle else { return false }
        return entry.text.range(of: needle, options: compareOptions) != nil
    }

    /// Eşleşen balonların `entries` içindeki indeksleri (eskiden yeniye).
    public func matchIndices(in entries: [TerminalChatEntry]) -> [Int] {
        guard needle != nil else { return [] }
        return entries.indices.filter { matches(entries[$0]) }
    }
}
