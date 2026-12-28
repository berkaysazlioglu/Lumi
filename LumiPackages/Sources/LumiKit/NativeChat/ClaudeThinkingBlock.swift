import Foundation

/// Claude'un `thinking` bloğu ya özel düşüncedir ya da işin yanında kullanıcıya
/// söylenen söz ("narration"). Farkı yalnız imza taşır (karar 214, Orca
/// paritesi): söz düzyazı çizilir, düşünce kapalı bir satırdır.
///
/// İmzanın zarfı belgesizdir; yalnız gözlemlenen açık metin alanı okunur
/// (protobuf: 1 = 4, 2 → 1 → alan 8 = alt tür). Tanınmayan imza düşünce sayılır.
enum ClaudeThinkingBlock {
    private static let narration = Array("narration".utf8)
    private static let subtypeTag: UInt64 = 0x42
    /// Alt tür zarfın başındadır; imzanın tamamı (KB'larca) çözülmez.
    private static let base64HeadLength = 512

    static func isNarration(signature: String?) -> Bool {
        guard let signature else { return false }
        let head = String(signature.prefix(base64HeadLength))
        guard let data = Data(base64Encoded: head.count == signature.count ? head : String(head.prefix(head.count / 4 * 4)))
        else { return false }
        var reader = Reader(bytes: Array(data))
        guard reader.byte() == 0x08, reader.varint() == 4,
              reader.byte() == 0x12, reader.varint() != nil,
              reader.byte() == 0x0a, let size = reader.varint() else { return false }
        let end = reader.offset + Int(clamping: size)
        while reader.offset < end, let tag = reader.varint() {
            switch tag % 8 {
            case 0:
                guard reader.varint() != nil else { return false }
            case 2:
                guard let length = reader.varint(), let field = reader.take(Int(clamping: length)) else { return false }
                if tag == subtypeTag { return Array(field) == narration }
            default:
                return false
            }
        }
        return false
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        mutating func byte() -> UInt8? {
            guard offset < bytes.count else { return nil }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func varint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: UInt64(0), through: 63, by: 7) {
                guard let next = byte() else { return nil }
                value |= UInt64(next & 0x7f) << shift
                if next < 0x80 { return value }
            }
            return nil
        }

        mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, count <= bytes.count - offset else { return nil }
            defer { offset += count }
            return bytes[offset..<(offset + count)]
        }
    }
}
