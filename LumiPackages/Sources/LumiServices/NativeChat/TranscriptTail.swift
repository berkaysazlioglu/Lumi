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
    static func readLines(_ file: URL, from offset: UInt64, index: Int) -> (lines: [TranscriptLine], offset: UInt64, index: Int) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return ([], offset, index) }
        defer { try? handle.close() }
        do { try handle.seek(toOffset: offset) } catch { return ([], offset, index) }
        guard let data = try? handle.readToEnd(), !data.isEmpty,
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

    /// İlk okuma `isSnapshot == true` ile (dosya yoksa boş) çağrılır, sonra her
    /// `pollInterval`'da eklenen satırlarla. `event` `nil` dönerse yayılmaz.
    static func stream<Event: Sendable>(
        file: URL,
        pollInterval: Duration,
        event: @escaping @Sendable (_ lines: [TranscriptLine], _ isSnapshot: Bool) -> Event?
    ) -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task {
                var offset: UInt64 = 0
                var index = 0
                var isSnapshot = true
                while !Task.isCancelled {
                    let read = readLines(file, from: offset, index: index)
                    offset = read.offset
                    index = read.index
                    if let value = event(read.lines, isSnapshot) { continuation.yield(value) }
                    isSnapshot = false
                    try? await Task.sleep(for: pollInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
