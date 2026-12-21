import Foundation
import LumiKit

/// Terminal kartı chat görünümünün transkript kaynağı (karar 192). Telefonun
/// `TranscriptChatSource`'u ile aynı kuyruk okuyucusunu (`TranscriptTail`)
/// paylaşır ama satırları `TerminalTranscriptRecordDecoder` ile çözer: görsel
/// yerleri ve araç kimlikleri yalnız burada açılır, telefon payload'ı değişmez.
public struct TerminalChatTranscriptSource: TerminalChatTranscriptSourcing {
    private let home: URL
    private let pollInterval: Duration

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                pollInterval: Duration = .milliseconds(500)) {
        self.home = home
        self.pollInterval = pollInterval
    }

    public func stream(sessionID: String, repoPath: String) -> AsyncStream<TerminalChatTranscriptEvent> {
        let file = TranscriptChatSource.transcriptURL(home: home, sessionID: sessionID, repoPath: repoPath)
        return TranscriptTail.stream(file: file, pollInterval: pollInterval) { lines, isSnapshot in
            let records = Self.decode(lines, file: file, sessionID: sessionID, repoPath: repoPath)
            if isSnapshot { return .snapshot(records) }
            return records.isEmpty ? nil : .append(records)
        }
    }

    public func updates(
        sessionID: String, repoPath: String, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        let file = TranscriptChatSource.transcriptURL(home: home, sessionID: sessionID, repoPath: repoPath)
        let start = cursor.map { TranscriptTail.Position(offset: $0.offset, index: $0.lineIndex) }
        return TranscriptTail.stream(file: file, pollInterval: pollInterval, resumingAt: start) { lines, isSnapshot, position in
            let records = Self.decode(lines, file: file, sessionID: sessionID, repoPath: repoPath)
            let cursor = TerminalChatTranscriptCursor(offset: position.offset, lineIndex: position.index)
            if isSnapshot { return TerminalChatTranscriptUpdate(event: .snapshot(records), cursor: cursor) }
            // Çözülemeyen satırlar da okunmuştur: kalınan yer yine ilerler.
            return lines.isEmpty ? nil : TerminalChatTranscriptUpdate(event: .append(records), cursor: cursor)
        }
    }

    static func decode(_ lines: [TranscriptLine], file: URL, sessionID: String, repoPath: String) -> [TerminalTranscriptRecord] {
        lines.compactMap { line in
            guard let record = (try? JSONSerialization.jsonObject(with: line.data)) as? [String: Any] else { return nil }
            let location = TranscriptLineLocation(
                transcriptPath: file.path, sessionID: sessionID, offset: line.offset, length: line.data.count
            )
            return TerminalTranscriptRecordDecoder.decode(record, index: line.index, line: location, fallbackCwd: repoPath)
        }
    }
}
