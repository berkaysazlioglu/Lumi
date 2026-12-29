import Foundation

/// Transkriptin tam bir satırı ve dosyadaki yeri.
struct TranscriptLine: Sendable {
    let data: Data
    /// Satırın dosyadaki başlangıç baytı.
    let offset: UInt64
    /// Boş olmayan satırların sırası (decoder'ların `idx-N` yedek kimliği).
    let index: Int
}

/// Claude transkript JSONL'inin polling ile kuyruk takibi — telefon chat'i
/// (`TranscriptChatSource`) ve terminal chat'i (`TerminalChatTranscriptSource`,
/// karar 192) aynı okuyucuyu paylaşır; yalnız satırların çözümü ayrıdır.
enum TranscriptTail {
    /// `offset`'ten itibaren tam satırlar; yarım son satır sonraki okumaya kalır.
    /// Boş satırlar atlanır ve sayılmaz (önceki `split` davranışı).
    static func readLines(
        _ file: URL, from offset: UInt64, index: Int, log: TranscriptReadLog = .shared
    ) -> (lines: [TranscriptLine], offset: UInt64, index: Int) {
        guard let data = readTail(of: file, from: offset, log: log), !data.isEmpty,
              let lastNewline = data.lastIndex(of: 0x0A) else { return ([], offset, index) }
        var lines: [TranscriptLine] = []
        var nextIndex = index
        var start = data.startIndex
        while start <= lastNewline, let end = data[start...lastNewline].firstIndex(of: 0x0A) {
            if end > start {
                lines.append(TranscriptLine(
                    data: Data(data[start..<end]),
                    offset: offset + UInt64(start - data.startIndex),
                    index: nextIndex
                ))
                nextIndex += 1
            }
            start = data.index(after: end)
        }
        return (lines, offset + UInt64(data.index(after: lastNewline) - data.startIndex), nextIndex)
    }

    /// `offset`'ten dosya sonuna kadarki baytlar; okunamıyorsa `nil`. Dosyanın
    /// henüz olmaması olağandır; başka her arıza (izin, G/Ç) günlüğe yazılır —
    /// yoksa sohbet nedensiz boş görünür.
    private static func readTail(of file: URL, from offset: UInt64, log: TranscriptReadLog) -> Data? {
        let key = TranscriptReadLog.fileKey(file)
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: offset)
            let data = try handle.readToEnd()
            log.clear(key)
            return data
        } catch {
            guard !TranscriptReadLog.isMissingFile(error) else { return nil }
            log.report(key, "cannot read transcript \(file.lastPathComponent) at byte \(offset): \(error.localizedDescription)")
            return nil
        }
    }

    /// Dosyada kalınan yer: okunmuş son tam satırın ardı + satır sayacı.
    struct Position: Sendable, Equatable {
        var offset: UInt64 = 0
        var index: Int = 0
    }

    /// Okuma ve satır çözümü bu kuyrukta koşar (karar 207): büyük bir
    /// transkriptin ilk okuması — ya da açılışta aynı anda açılan birkaç chat —
    /// Swift concurrency havuzunun thread'lerini meşgul etmez (karar 86).
    private static let ioQueue = DispatchQueue(label: "com.lumi.transcript-tail", qos: .utility)

    /// İlk okuma `isSnapshot == true` ile (dosya yoksa boş) çağrılır, sonra her
    /// `pollInterval`'da eklenen satırlarla. `event` `nil` dönerse yayılmaz.
    static func stream<Event: Sendable>(
        file: TranscriptFile,
        pollInterval: Duration,
        event: @escaping @Sendable (_ lines: [TranscriptLine], _ isSnapshot: Bool) -> Event?
    ) -> AsyncStream<Event> {
        stream(file: file, pollInterval: pollInterval, resumingAt: nil) { lines, isSnapshot, _, _ in
            event(lines, isSnapshot)
        }
    }

    /// `start` verilirse dosya o noktadan sürdürülür: ilk okuma anlık görüntü
    /// değil, o noktadan sonra eklenen satırlardır. Dosya o noktadan kısaysa
    /// (yeniden yazılmış / silinmiş) baştan okunur ve yeniden anlık görüntü
    /// yayılır. Dosya büyümediyse hiç açılmaz. `event`'e okuma sonrası kalınan
    /// yer ve okunan dosya da verilir.
    static func stream<Event: Sendable>(
        file: TranscriptFile,
        pollInterval: Duration,
        resumingAt start: Position?,
        event: @escaping @Sendable (
            _ lines: [TranscriptLine], _ isSnapshot: Bool, _ position: Position, _ file: URL
        ) -> Event?
    ) -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task {
                var position = start ?? Position()
                var isSnapshot = start == nil
                var located: URL?
                var attempt = 0
                while !Task.isCancelled {
                    // Hiç mesaj almamış sohbetin dosyası yoktur ve chat açık durabilir:
                    // öteki klasörler her yoklamada taranmaz.
                    let searches = attempt % searchStride == 0
                    let url = await locate(file, known: located, searches: searches)
                    located = url
                    attempt += 1
                    let step = await poll(url ?? file.expected, from: position, isSnapshot: isSnapshot, event: event)
                    position = step.position
                    if let value = step.event { continuation.yield(value) }
                    isSnapshot = false
                    try? await Task.sleep(for: pollInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Bulunamayan dosya kaç yoklamada bir bütün proje klasörlerinde aranır.
    private static let searchStride = 4

    /// Bulunan yer durdukça bırakılmaz; `nil` = dosya (henüz) yok.
    private static func locate(_ file: TranscriptFile, known: URL?, searches: Bool) async -> URL? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let found = [known, file.expected].lazy.compactMap { $0 }.first(where: TranscriptFile.exists)
                continuation.resume(returning: found ?? (searches ? file.search() : nil))
            }
        }
    }

    /// Tek yoklama adımı, `ioQueue`'da.
    private static func poll<Event: Sendable>(
        _ file: URL,
        from position: Position,
        isSnapshot: Bool,
        event: @escaping @Sendable ([TranscriptLine], Bool, Position, URL) -> Event?
    ) async -> (position: Position, event: Event?) {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                var position = position
                var isSnapshot = isSnapshot
                let size = fileSize(file)
                if position.offset > size {
                    position = Position()
                    isSnapshot = true
                }
                // Büyümeyen dosya açılmaz (yarım son satır `size > offset` bırakır).
                guard isSnapshot || size > position.offset else {
                    continuation.resume(returning: (position, nil))
                    return
                }
                let read = readLines(file, from: position.offset, index: position.index)
                position = Position(offset: read.offset, index: read.index)
                continuation.resume(returning: (position, event(read.lines, isSnapshot, position, file)))
            }
        }
    }

    /// Dosyanın boyu; yoksa 0.
    static func fileSize(_ file: URL) -> UInt64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
    }
}
