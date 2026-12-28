import Foundation

/// Rollout dosyasının tek satırı. Satırlar 16 MB'a çıkar (araç çıktısındaki
/// base64 görseller): gövde yalnız çözücü isterse okunur, `head` hep vardır.
public struct CodexRolloutLine: Sendable {
    /// Satırın en fazla `CodexRolloutLineHead.byteLimit` baytlık başı.
    public let head: Data
    /// Satırın tamamı; `CodexRolloutInterest.body` değilse `nil`.
    public let body: Data?
    public let location: TranscriptLineLocation
    /// Boş olmayan satırların sırası.
    public let index: Int

    public init(head: Data, body: Data?, location: TranscriptLineLocation, index: Int) {
        self.head = head
        self.body = body
        self.location = location
        self.index = index
    }
}

/// Çözücünün bir satırdan beklediği.
public enum CodexRolloutInterest: Sendable, Equatable {
    case skip
    /// Baş yeter (araç çıktısının çağrı kimliği ve ilk satırı).
    case head
    case body
}

/// Satırın JSON ayrıştırmadan okunan kimliği. Codex anahtarları hep aynı sırayla
/// yazar: `{"timestamp":…,"ordinal":…,"type":…,"payload":{"type":…`.
public struct CodexRolloutLineHead: Sendable, Equatable {
    public static let byteLimit = 4_096
    /// Kimlik alanları satırın bu kadarında biter.
    private static let identityLimit = 1_024

    public let timestamp: String
    public let ordinal: Int?
    /// `event_msg`, `response_item`, `turn_context`…
    public let type: String
    /// `item_completed`, `custom_tool_call`… (`payload.type`).
    public let payloadType: String?

    private let bytes: Data

    /// Tanınmayan düzende `nil` — satırın gövdesine bakılır.
    public init?(_ line: Data) {
        let bytes = line.prefix(Self.byteLimit)
        var scanner = CodexHeadScanner(bytes: Data(bytes.prefix(Self.identityLimit)))
        guard scanner.take("{\"timestamp\":\""), let timestamp = scanner.string() else { return nil }
        ordinal = scanner.take(",\"ordinal\":") ? scanner.integer() : nil
        guard scanner.take(",\"type\":\""), let type = scanner.string() else { return nil }
        payloadType = scanner.take(",\"payload\":{\"type\":\"") ? scanner.string() : nil
        self.timestamp = timestamp
        self.type = type
        self.bytes = Data(bytes)
    }

    /// Başta geçen `"anahtar":"değer"` — kaçışsız kısa değerler için. JSON
    /// metinlerindeki tırnaklar kaçışlı olduğundan eşleşme gerçek bir anahtardır.
    public func value(for key: String) -> String? {
        guard let range = bytes.range(of: Data("\"\(key)\":\"".utf8)),
              let end = bytes[range.upperBound...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return String(decoding: bytes[range.upperBound..<end], as: UTF8.self)
    }

    public func contains(_ text: String) -> Bool {
        bytes.range(of: Data(text.utf8)) != nil
    }

    /// Araç çıktısının ilk satırı: `"output":"…"` ya da ilk metin parçası.
    /// `\n` JSON kaçışında durur.
    public var outputFirstLine: String? {
        let start = Self.outputOpenings.lazy.compactMap { bytes.range(of: Data($0.utf8))?.upperBound }.first
        guard let start else { return nil }
        let text = bytes[start...].prefix { $0 != UInt8(ascii: "\\") && $0 != UInt8(ascii: "\"") }
        return String(decoding: text, as: UTF8.self)
    }

    private static let outputOpenings = ["\"output\":\"", "\"output\":[{\"type\":\"input_text\",\"text\":\""]
}

private struct CodexHeadScanner {
    let bytes: Data
    private var at: Int

    init(bytes: Data) {
        self.bytes = bytes
        at = bytes.startIndex
    }

    mutating func take(_ literal: String) -> Bool {
        let expected = literal.utf8
        guard bytes.endIndex - at >= expected.count,
              bytes[at..<at + expected.count].elementsEqual(expected) else { return false }
        at += expected.count
        return true
    }

    /// Kapanan tırnağa kadar; kaçış beklenmez.
    mutating func string() -> String? {
        guard let end = bytes[at...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        defer { at = end + 1 }
        return String(decoding: bytes[at..<end], as: UTF8.self)
    }

    mutating func integer() -> Int? {
        let digits = bytes[at...].prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        at += digits.count
        return Int(String(decoding: digits, as: UTF8.self))
    }
}
