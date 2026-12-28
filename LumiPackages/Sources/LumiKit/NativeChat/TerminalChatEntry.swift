import Foundation

/// Terminal kartının chat görünümündeki tek satır (karar 154, 192, 196):
/// kullanıcı balonu, Claude'un markdown cevabı, ardışık araç çağrılarının tek
/// soluk satırı, alt ajan kartı, slash komutu + çıktısı ya da sıkıştırma
/// ayracı. Pikselleri değil görsellerin yerini taşır. `var` alanlar yalnız
/// `TerminalChatTimelineBuilder` içindir: büyüyen satır kopyalanmadan değişir.
public struct TerminalChatEntry: Identifiable, Equatable, Sendable {
    public enum Author: Sendable, Equatable {
        case user
        case assistant
    }

    public enum Kind: Sendable, Equatable {
        case message
        /// Ardışık araç çağrıları (`tools`); metni yoktur.
        case tools
        /// Alt ajan kartı (`agent`).
        case agent
        /// Kullanıcının çalıştırdığı slash komutu; `text` = `/model opus`.
        case command
        /// Yerel komutun çıktısı (`text`); `isError` = stderr.
        case notice
        /// Komutun tablolu dökümü (`report`) — `/context`.
        case report
        /// Sıkıştırma sınırı (`compaction`); `text` = özet.
        case compaction
        /// Tek başına duran düşünce (`steps`'te tek `thought`).
        case reasoning
        /// Turun süresi + katlama düğmesi (`turn`).
        case turnBar
        /// Biten turun değiştirdiği dosyalar (`changedFiles`).
        case changedFiles
        /// Kutulu hata / uyarı (`alert`).
        case alert
        /// Tam genişlik ayraç (`divider`).
        case divider
    }

    public let id: String
    public let author: Author
    public internal(set) var kind: Kind
    /// Görünen metin — kullanıcı balonunda baştaki/sondaki `[Image #N]` kırpılır.
    public internal(set) var text: String
    /// Kopyalanan metin: transkriptteki özgün hâli.
    public internal(set) var copyText: String
    public let timestamp: Date?
    /// Kullanıcı ekleri ya da (araç satırında) araç sonuçlarının görselleri.
    public internal(set) var images: [TerminalChatImage]
    /// Metinde kalan `[Image #N]` numaraları — küçük resimde `#N` rozeti çıkar.
    public let inlineImageNumbers: Set<Int>
    /// `tools` / `reasoning` satırının üyeleri, sırasıyla (karar 214).
    public internal(set) var steps: [TerminalChatRunStep]
    public internal(set) var agent: TerminalChatAgentRun?
    public internal(set) var compaction: TerminalChatCompaction?
    public let report: TerminalChatReport?
    public let turn: TerminalChatTurn?
    public let changedFiles: TerminalChatChangedFiles?
    public let alert: TerminalChatAlert?
    public let divider: TerminalChatDivider?
    /// Satırın ait olduğu tur (`TerminalChatTurn.id`).
    public internal(set) var turnID: String?
    /// Kullanıcı balonunda: tur sürerken gönderildi (yönlendirme).
    public let isSteer: Bool
    /// Asistan düzyazısında: işin yanında söylenen söz — cevap değildir, eylem
    /// satırı (kopyala / cevapla) taşımaz.
    public let isNarration: Bool
    /// `notice` satırında: çıktı stderr'den geldi.
    public let isError: Bool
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
        steps: [TerminalChatRunStep]? = nil,
        agent: TerminalChatAgentRun? = nil,
        compaction: TerminalChatCompaction? = nil,
        report: TerminalChatReport? = nil,
        turn: TerminalChatTurn? = nil,
        changedFiles: TerminalChatChangedFiles? = nil,
        alert: TerminalChatAlert? = nil,
        divider: TerminalChatDivider? = nil,
        turnID: String? = nil,
        isSteer: Bool = false,
        isError: Bool = false,
        isPending: Bool = false,
        isNarration: Bool = false
    ) {
        self.id = id
        self.author = author
        self.kind = kind
        self.text = text
        self.copyText = copyText ?? text
        self.timestamp = timestamp
        self.images = images
        self.inlineImageNumbers = inlineImageNumbers
        self.steps = steps ?? tools.map(TerminalChatRunStep.call)
        self.agent = agent
        self.compaction = compaction
        self.report = report
        self.turn = turn
        self.changedFiles = changedFiles
        self.alert = alert
        self.divider = divider
        self.turnID = turnID
        self.isSteer = isSteer
        self.isError = isError
        self.isPending = isPending
        self.isNarration = isNarration
    }

    /// Satırdaki araç çağrıları.
    public var tools: [TerminalChatToolCall] { steps.compactMap(\.call) }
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

    /// Yalnız mesaj balonları aranır (araç, ajan, komut ve sıkıştırma satırları değil).
    public func matches(_ entry: TerminalChatEntry) -> Bool {
        guard let needle, entry.kind == .message else { return false }
        return entry.text.range(of: needle, options: compareOptions) != nil
    }

    /// Eşleşen balonların `entries` içindeki indeksleri (eskiden yeniye).
    public func matchIndices(in entries: [TerminalChatEntry]) -> [Int] {
        guard needle != nil else { return [] }
        return entries.indices.filter { matches(entries[$0]) }
    }
}
