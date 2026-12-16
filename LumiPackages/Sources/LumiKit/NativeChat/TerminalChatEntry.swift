import Foundation

/// Terminal kartının chat görünümündeki tek satır (karar 154, 192): kullanıcı
/// balonu, Claude'un markdown cevabı ya da ardışık araç çağrılarının tek soluk
/// satırı. Pikselleri değil görsellerin yerini taşır.
public struct TerminalChatEntry: Identifiable, Equatable, Sendable {
    public enum Author: Sendable, Equatable {
        case user
        case assistant
    }

    public enum Kind: Sendable, Equatable {
        case message
        /// Ardışık araç çağrıları (`tools`); metni yoktur.
        case tools
    }

    public let id: String
    public let author: Author
    public let kind: Kind
    /// Görünen metin — kullanıcı balonunda baştaki/sondaki `[Image #N]` kırpılır.
    public let text: String
    /// Kopyalanan metin: transkriptteki özgün hâli.
    public let copyText: String
    public let timestamp: Date?
    /// Kullanıcı ekleri ya da (araç satırında) araç sonuçlarının görselleri.
    public let images: [TerminalChatImage]
    /// Metinde kalan `[Image #N]` numaraları — küçük resimde `#N` rozeti çıkar.
    public let inlineImageNumbers: Set<Int>
    public let tools: [TerminalChatToolCall]
    /// Gönderildi, transkripte henüz düşmedi (karar 192 pending echo).
    public let isPending: Bool

    public init(
        id: String,
        author: Author,
        text: String,
        timestamp: Date?,
        kind: Kind = .message,
        copyText: String? = nil,
        images: [TerminalChatImage] = [],
        inlineImageNumbers: Set<Int> = [],
        tools: [TerminalChatToolCall] = [],
        isPending: Bool = false
    ) {
        self.id = id
        self.author = author
        self.kind = kind
        self.text = text
        self.copyText = copyText ?? text
        self.timestamp = timestamp
        self.images = images
        self.inlineImageNumbers = inlineImageNumbers
        self.tools = tools
        self.isPending = isPending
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

    /// Araç satırlarının metni yoktur; eşleşmez.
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
