import Foundation
import LumiKit

/// Claude transcript JSONL'ini polling ile tail edip chat olayları yayar
/// (orca `transcript-watch`/`transcript-tail-boundary` Faz 1 alt kümesi).
/// Değişmez durum (hepsi `let`) → `struct` + otomatik `Sendable`; aktör izolasyonu
/// gerekmez (dosya okuma saf, self mutasyonu yok).
public struct TranscriptChatSource: ChatTranscriptSourcing {
    private let home: URL
    private let pollInterval: Duration
    private let decoder = ClaudeTranscriptChatDecoder()

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                pollInterval: Duration = .milliseconds(500)) {
        self.home = home
        self.pollInterval = pollInterval
    }

    public func stream(sessionID: String, repoPath: String) -> AsyncStream<ChatMirrorEvent> {
        let file = TranscriptFile(claudeSession: sessionID, cwd: repoPath, home: home)
        let decoder = self.decoder
        return TranscriptTail.stream(file: file, pollInterval: pollInterval) { lines, isSnapshot in
            let messages = Self.decode(lines, decoder: decoder)
            if isSnapshot { return .snapshot(messages) }
            return messages.isEmpty ? nil : .append(messages)
        }
    }

    /// Büyük transkriptte arama dosya kuyruğunda koşar, havuzu tutmaz (karar 86).
    public func image(sessionID: String, repoPath: String, imageID: String) async -> Data? {
        guard let id = TranscriptImageID(imageID) else { return nil }
        let file = TranscriptFile(claudeSession: sessionID, cwd: repoPath, home: home)
        return await withCheckedContinuation { continuation in
            Self.imageQueue.async { continuation.resume(returning: id.data(in: file.located())) }
        }
    }

    private static let imageQueue = DispatchQueue(label: "com.lumi.transcript-image", qos: .userInitiated)

    /// Kuyruk okuması: büyük transkriptin yalnız son `maxBytes`'ı çözülür
    /// (ortadan başlayan ilk yarım satır JSON olmadığı için kendiliğinden atlanır).
    public func tailMessages(sessionID: String, repoPath: String, maxBytes: Int = Self.tailBytes) -> [ChatMessage] {
        let file = TranscriptFile(claudeSession: sessionID, cwd: repoPath, home: home).located()
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0
        let offset = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        return readAppended(file, from: offset, index: 0).0
    }

    /// `read_terminal` için yeterli kuyruk (son birkaç düzine mesaj).
    public static let tailBytes = 2 * 1024 * 1024

    /// `<home>/.claude/projects/<encoded-cwd>/<sid>.jsonl`. Klasör adı Claude'un
    /// kuralıyla kodlanır: cwd'deki alfanümerik OLMAYAN her karakter `-` olur
    /// (`_`, `.` dahil). Yalnız `/`→`-` yapmak alt çizgili/nokta içeren repo'da
    /// (ör. `sandout_word-puzzle`) yanlış klasöre bakıp transcript'i kaçırırdı —
    /// tek kaynak `AgentDataRoots.encodedProjectName`. Claude başka bir dizinde
    /// başlatıldıysa dosya burada değildir: okuyanlar `TranscriptFile`'dan geçer.
    static func transcriptURL(home: URL, sessionID: String, repoPath: String) -> URL {
        let encoded = AgentDataRoots.encodedProjectName(repoPath)
        return home.appendingPathComponent(".claude/projects/\(encoded)/\(sessionID).jsonl")
    }

    /// Offset'ten itibaren tam satırları okuyup decode eder (yarım son satır
    /// bir sonraki okumaya kalır — `TranscriptTail`).
    private func readAppended(_ file: URL, from offset: UInt64, index: Int) -> ([ChatMessage], UInt64, Int) {
        let read = TranscriptTail.readLines(file, from: offset, index: index)
        return (Self.decode(read.lines, decoder: decoder), read.offset, read.index)
    }

    private static func decode(_ lines: [TranscriptLine], decoder: ClaudeTranscriptChatDecoder) -> [ChatMessage] {
        lines.compactMap { line in
            guard let record = (try? JSONSerialization.jsonObject(with: line.data)) as? [String: Any] else { return nil }
            return decoder.decode(record, index: line.index)
        }
    }
}

extension TranscriptChatSource: TerminalTranscriptReading {
    /// Dosya okuması main actor'ı tutmasın diye ayrık görevde koşar.
    public func recentClaudeMessages(sessionID: String, cwd: String) async -> [ChatMessage] {
        await Task.detached(priority: .utility) {
            self.tailMessages(sessionID: sessionID, repoPath: cwd)
        }.value
    }
}
