import Foundation

/// PTY akışında OSC 7501 kayıtlarına dokunan her şey, byte sırasıyla.
enum ProgramStatusStreamEvent: Equatable, Sendable {
    case message(ProgramStatusMessage)
    /// Yeni shell prompt'u (OSC 133;A): program bitti.
    case promptStart
    /// RIS (`ESC c`): bütün kayıtlar düşer.
    case fullReset
}

/// Tek PTY akışı için durumlu OSC 7501 tarayıcısı (karar 189; Orca
/// `osc-scanner.ts` portu). Akıştan hiçbir şey SÖKMEZ — emülatör aynı
/// byte'ları görür (SwiftTerm bilinmeyen OSC'yi yalnız loglar, yanıt üretmez).
///
/// `OSCStreamParser`'dan ayrıdır çünkü (1) spec kayıt ömrünü OSC dışı bir
/// diziye (RIS) de bağlar, (2) xterm gibi ST olmayan bir ESC'yi sonlandırıcı
/// sayar ve CAN/SUB ile iptal eder, (3) sınırı byte cinsinden uygular.
/// Byte düzeyinde çalışır: belirteçler ASCII'dir, gövde dilbilgisi de ASCII.
///
/// Yalnız canlı PTY çıktısında koşar; Lumi'de replay yolu yoktur (kalıcı
/// emülatör topolojisi, design/00 Ek A.2) ve tarayıcı hiçbir yanıt üretmez.
final class ProgramStatusScanner {
    private static let escape: UInt8 = 0x1B
    private static let bell: UInt8 = 0x07
    private static let cancel: UInt8 = 0x18
    private static let substitute: UInt8 = 0x1A
    private static let stringTerminator: UInt8 = 0x5C  // "\"
    private static let semicolon: UInt8 = 0x3B
    private static let promptStartMarker: [UInt8] = Array("\u{1B}]133;A".utf8)
    private static let fullResetMarker: [UInt8] = Array("\u{1B}c".utf8)
    private static let markers = [ProgramStatusProtocol.oscPrefix, promptStartMarker, fullResetMarker]
    private static let maxBodyLength = ProgramStatusProtocol.maxBodyBytes
    /// Prompt-start işaretinin sonlandırıcıdan önce taşıyabileceği `;k=v` seçenekleri.
    private static let maxPromptStartOptionsLength = 512

    private var pending: [UInt8] = []

    func feed(_ data: Data) -> [ProgramStatusStreamEvent] {
        if pending.isEmpty, !data.contains(Self.escape) { return [] }
        let combined = pending + [UInt8](data)
        pending = []
        var events: [ProgramStatusStreamEvent] = []
        var cursor = 0
        while let esc = Self.index(of: Self.escape, in: combined, from: cursor) {
            if combined.hasMarker(Self.fullResetMarker, at: esc) {
                cursor = esc + Self.fullResetMarker.count
                events.append(.fullReset)
                continue
            }
            if combined.hasMarker(Self.promptStartMarker, at: esc) {
                guard let next = scanPromptStart(combined, esc: esc, into: &events) else { break }
                cursor = next
                continue
            }
            guard combined.hasMarker(ProgramStatusProtocol.oscPrefix, at: esc) else {
                if combined.count - esc < ProgramStatusProtocol.oscPrefix.count {
                    pending = Self.markerPrefixCarry(Array(combined[esc...]))
                    if !pending.isEmpty { break }
                }
                cursor = esc + 1
                continue
            }
            guard let next = scanReport(combined, esc: esc, into: &events) else { break }
            cursor = next
        }
        return events
    }

    /// Terminal kapanışında yarım dizi bir sonraki oturuma taşınmaz.
    func reset() {
        pending = []
    }

    // MARK: - Diziler

    /// Dönüş: devam imleci; `nil` = dizi yarım, `pending`'e alındı.
    private func scanPromptStart(_ bytes: [UInt8], esc: Int, into events: inout [ProgramStatusStreamEvent]) -> Int? {
        let afterMark = esc + Self.promptStartMarker.count
        let next: UInt8? = afterMark < bytes.count ? bytes[afterMark] : nil
        // `133;AB` başka bir işarettir; bölünmüş dizi programı erken bitirmesin.
        let isPromptStart = next == Self.bell || next == Self.escape || next == Self.semicolon
        if isPromptStart,
           let end = Self.terminator(in: bytes, from: afterMark, limit: afterMark + Self.maxPromptStartOptionsLength) {
            if !end.aborted { events.append(.promptStart) }
            return end.index + end.length
        }
        if (next == nil || isPromptStart), bytes.count - afterMark < Self.maxPromptStartOptionsLength {
            pending = Array(bytes[esc...])
            return nil
        }
        return afterMark
    }

    private func scanReport(_ bytes: [UInt8], esc: Int, into events: inout [ProgramStatusStreamEvent]) -> Int? {
        let bodyStart = esc + ProgramStatusProtocol.oscPrefix.count
        guard let end = Self.terminator(in: bytes, from: bodyStart, limit: bodyStart + Self.maxBodyLength + 1) else {
            // +1: sonda kalan ESC, sınırdaki bir gövdenin ST'sini açıyor olabilir.
            let retainable = Self.maxBodyLength + (bytes.last == Self.escape ? 1 : 0)
            if bytes.count - bodyStart <= retainable {
                pending = Array(bytes[esc...])
                return nil
            }
            // Dizi sınırını aştı: bütünüyle at, girişin ardından devam et.
            return bodyStart
        }
        if !end.aborted {
            let body = String(decoding: bytes[bodyStart ..< end.index], as: UTF8.self)
            if let message = ProgramStatusProtocol.parseBody(body) {
                events.append(.message(message))
            }
        }
        return end.index + end.length
    }

    // MARK: - Yardımcılar

    private struct FrameEnd {
        let index: Int
        let length: Int
        let aborted: Bool
    }

    /// BEL, ST ya da (xterm gibi) tüketilmeyen ST-dışı ESC; CAN/SUB iptal eder.
    /// `nil` = hâlâ tamamlanabilir. Tarama `[from, limit)` ile sınırlıdır.
    private static func terminator(in bytes: [UInt8], from: Int, limit: Int) -> FrameEnd? {
        let end = min(limit, bytes.count)
        var index = from
        while index < end {
            switch bytes[index] {
            case bell:
                return FrameEnd(index: index, length: 1, aborted: false)
            case cancel, substitute:
                return FrameEnd(index: index, length: 1, aborted: true)
            case escape where index + 1 < bytes.count:
                return FrameEnd(index: index, length: bytes[index + 1] == stringTerminator ? 2 : 0, aborted: false)
            default:
                break
            }
            index += 1
        }
        return nil
    }

    /// Bir belirtece büyüyebilecek en uzun sonek.
    private static func markerPrefixCarry(_ bytes: [UInt8]) -> [UInt8] {
        guard let lastEsc = bytes.lastIndex(of: escape),
              bytes.count - lastEsc < ProgramStatusProtocol.oscPrefix.count else { return [] }
        let suffix = Array(bytes[lastEsc...])
        let grows = markers.contains { $0.count > suffix.count && Array($0.prefix(suffix.count)) == suffix }
        return grows ? suffix : []
    }

    private static func index(of byte: UInt8, in bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        return bytes[start...].firstIndex(of: byte)
    }
}

private extension Array where Element == UInt8 {
    func hasMarker(_ marker: [UInt8], at index: Int) -> Bool {
        guard index + marker.count <= count else { return false }
        return self[index ..< index + marker.count].elementsEqual(marker)
    }
}
