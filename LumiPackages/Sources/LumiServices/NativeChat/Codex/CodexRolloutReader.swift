import Foundation
import LumiKit

/// Rollout satırlarını parça parça okuyup çözücüye verir (karar 214).
///
/// Dosyalar 100 MB'ı, tek satır 16 MB'ı aşabilir ama kayıt sayısı azdır: satırın
/// türü başından anlaşılır, istenmeyen gövde belleğe alınmadan geçilir.
enum CodexRolloutReader {
    struct Position: Sendable, Equatable {
        var offset: UInt64 = 0
        var index = 0
    }

    private static let chunkSize = 1 << 20
    /// Bundan uzun gövde ayrıştırılmaz (görünür öğelerin en büyüğü ~8 MB).
    fileprivate static let bodyLimit = 32 << 20

    /// `position`'dan `end`'e (yoksa dosya sonuna) kadarki tam satırlar; yarım
    /// son satır sonraki okumaya kalır.
    static func read(
        _ file: URL, sessionID: String, from position: Position, upTo end: UInt64? = nil,
        decoder: inout CodexRolloutDecoder, log: TranscriptReadLog = .shared
    ) -> (records: [TerminalTranscriptRecord], position: Position) {
        guard let handle = open(file, at: position.offset, log: log) else { return ([], position) }
        defer { try? handle.close() }
        var assembler = CodexLineAssembler(file: file, sessionID: sessionID, position: position)
        var records: [TerminalTranscriptRecord] = []
        var remaining = end.map { $0 > position.offset ? $0 - position.offset : 0 } ?? .max
        let unreadable = decoder.unreadableLines
        while remaining > 0 {
            let count = Int(min(UInt64(chunkSize), remaining))
            // JSON nesneleri parça başına bırakılır.
            let read = autoreleasepool { () -> Int in
                guard let chunk = nextChunk(of: handle, count: count, file: file, log: log) else { return 0 }
                assembler.consume(chunk, decoder: &decoder, into: &records)
                return chunk.count
            }
            guard read > 0 else { break }
            remaining -= UInt64(read)
        }
        if decoder.unreadableLines > unreadable {
            log.report(
                TranscriptReadLog.lineKey(file),
                "skipped \(decoder.unreadableLines - unreadable) rollout line(s) that are not JSON in \(file.lastPathComponent) after byte \(position.offset)"
            )
        }
        return (records, assembler.position)
    }

    /// Okuma arızası "dosya büyümedi" gibi görünür ve sohbet nedensiz donar:
    /// dosya başına bir kez günlüğe yazılır, okuma düzelince kayıt bırakılır.
    private static func open(_ file: URL, at offset: UInt64, log: TranscriptReadLog) -> FileHandle? {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            try handle.seek(toOffset: offset)
            log.clear(TranscriptReadLog.fileKey(file))
            return handle
        } catch {
            report(error, reading: file, log: log)
            return nil
        }
    }

    /// Dosya sonunda `nil` ya da boş döner; hata da öyle sayılır (davranış aynı).
    private static func nextChunk(of handle: FileHandle, count: Int, file: URL, log: TranscriptReadLog) -> Data? {
        do {
            return try handle.read(upToCount: count)
        } catch {
            report(error, reading: file, log: log)
            return nil
        }
    }

    private static func report(_ error: Error, reading file: URL, log: TranscriptReadLog) {
        log.report(TranscriptReadLog.fileKey(file), "cannot read rollout \(file.lastPathComponent): \(error.localizedDescription)")
    }

    /// Dosyanın ilk kaydı (`session_meta.payload`); satır tamamlanmadıysa `nil`,
    /// başka bir kayıtsa (eski biçim) boş.
    static func header(of file: URL, log: TranscriptReadLog = .shared) -> [String: Any]? {
        guard let handle = open(file, at: 0, log: log) else { return nil }
        defer { try? handle.close() }
        var line = Data()
        while line.count < bodyLimit, let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty {
            if let newline = chunk.firstIndex(of: 0x0A) {
                line.append(chunk[..<newline])
                let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
                return record?["type"] as? String == "session_meta" ? record?["payload"] as? [String: Any] ?? [:] : [:]
            }
            line.append(chunk)
        }
        return nil
    }
}

/// Parçalardan satır kurar. Gövde ancak çözücü isterse biriktirilir.
private struct CodexLineAssembler {
    let file: URL
    let sessionID: String
    /// Okunmuş son tam satırın ardı.
    private(set) var position: CodexRolloutReader.Position

    private var head = Data()
    private var body = Data()
    private var length = 0
    private var interest: CodexRolloutInterest?

    init(file: URL, sessionID: String, position: CodexRolloutReader.Position) {
        self.file = file
        self.sessionID = sessionID
        self.position = position
    }

    mutating func consume(
        _ chunk: Data, decoder: inout CodexRolloutDecoder, into records: inout [TerminalTranscriptRecord]
    ) {
        chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var at = 0
            while at < bytes.count {
                let newline = memchr(base + at, 0x0A, bytes.count - at).map { UnsafeRawPointer($0) - base }
                append(UnsafeRawBufferPointer(rebasing: bytes[at..<(newline ?? bytes.count)]), decoder: decoder)
                guard let newline else { return }
                finishLine(decoder: &decoder, into: &records)
                at = newline + 1
            }
        }
    }

    private mutating func append(_ bytes: UnsafeRawBufferPointer, decoder: CodexRolloutDecoder) {
        length += bytes.count
        if head.count < CodexRolloutLineHead.byteLimit {
            head.append(contentsOf: bytes.prefix(CodexRolloutLineHead.byteLimit - head.count))
            if head.count == CodexRolloutLineHead.byteLimit { decide(decoder) }
        }
        guard interest == nil || interest == .body else { return }
        body.append(contentsOf: bytes)
        if body.count > CodexRolloutReader.bodyLimit { interest = .head }
    }

    private mutating func decide(_ decoder: CodexRolloutDecoder) {
        interest = decoder.interest(in: CodexRolloutLineHead(head))
    }

    private mutating func finishLine(
        decoder: inout CodexRolloutDecoder, into records: inout [TerminalTranscriptRecord]
    ) {
        defer { reset() }
        guard length > 0 else { return }
        if interest == nil { decide(decoder) }
        if interest != .skip {
            let location = TranscriptLineLocation(
                transcriptPath: file.path, sessionID: sessionID, offset: position.offset, length: length
            )
            records += decoder.decode(CodexRolloutLine(
                head: head, body: interest == .body ? body : nil, location: location, index: position.index
            ))
        }
        position.index += 1
    }

    private mutating func reset() {
        position.offset += UInt64(length) + 1
        head = Data()
        body = Data()
        length = 0
        interest = nil
    }
}
