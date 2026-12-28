import Foundation
import LumiKit

/// Terminal kartı chat görünümünün transkript kaynağı (karar 192). Telefonun
/// `TranscriptChatSource`'u ile aynı kuyruk okuyucusunu (`TranscriptTail`)
/// paylaşır ama satırları `TerminalTranscriptRecordDecoder` ile çözer: görsel
/// yerleri ve araç kimlikleri yalnız burada açılır, telefon payload'ı değişmez.
/// Codex rollout'unu `CodexRolloutTail` izler (karar 214).
public struct TerminalChatTranscriptSource: TerminalChatTranscriptSourcing {
    private let home: URL
    private let defaultCodexHome: URL
    private let pollInterval: Duration

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                pollInterval: Duration = .milliseconds(500)) {
        self.home = home
        defaultCodexHome = AgentDataRoots(home: home, environment: environment).codex
        self.pollInterval = pollInterval
    }

    public func stream(_ transcript: TerminalChatTranscriptReference) -> AsyncStream<TerminalChatTranscriptEvent> {
        let updates = updates(transcript, resumingAt: nil)
        return AsyncStream { continuation in
            let task = Task {
                for await update in updates { continuation.yield(update.event) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func updates(
        _ transcript: TerminalChatTranscriptReference, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        switch transcript.provider {
        case .claude: claudeUpdates(transcript, resumingAt: cursor)
        case .codex: codexUpdates(transcript, resumingAt: cursor)
        }
    }

    private func codexUpdates(
        _ transcript: TerminalChatTranscriptReference, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        let codexHome = transcript.codexHome.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultCodexHome
        let start = CodexRolloutTail(
            locator: CodexRolloutLocator(home: codexHome),
            // Alt ajan kendi thread'inde, kendi dosyasındadır.
            threadID: transcript.subagentID ?? transcript.sessionID,
            hint: transcript.subagentID == nil ? transcript.transcriptPath : nil,
            cwd: transcript.repoPath, resumingAt: cursor
        )
        let pollInterval = pollInterval
        return AsyncStream { continuation in
            let task = Task {
                var tail = start
                while !Task.isCancelled {
                    let step = await tail.advanced()
                    tail = step.tail
                    if let update = step.update { continuation.yield(update) }
                    try? await Task.sleep(for: pollInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func claudeUpdates(
        _ transcript: TerminalChatTranscriptReference, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        let (sessionID, repoPath) = (transcript.sessionID, transcript.repoPath)
        guard let file = claudeTranscript(transcript) else { return AsyncStream { $0.finish() } }
        let isSubagent = transcript.subagentID != nil
        let start = cursor.map { TranscriptTail.Position(offset: $0.offset, index: $0.lineIndex) }
        return TranscriptTail.stream(file: file, pollInterval: pollInterval, resumingAt: start) { lines, isSnapshot, position in
            let records = Self.decode(
                lines, file: file, sessionID: sessionID, repoPath: repoPath, includesSidechain: isSubagent
            )
            let cursor = TerminalChatTranscriptCursor(offset: position.offset, lineIndex: position.index)
            if isSnapshot { return TerminalChatTranscriptUpdate(event: .snapshot(records), cursor: cursor) }
            // Çözülemeyen satırlar da okunmuştur: kalınan yer yine ilerler.
            return lines.isEmpty ? nil : TerminalChatTranscriptUpdate(event: .append(records), cursor: cursor)
        }
    }

    /// Alt ajanınki oturum klasöründedir: `<oturum>/subagents/agent-<kimlik>.jsonl`.
    private func claudeTranscript(_ transcript: TerminalChatTranscriptReference) -> URL? {
        let session = TranscriptChatSource.transcriptURL(
            home: home, sessionID: transcript.sessionID, repoPath: transcript.repoPath
        )
        guard let agentID = transcript.subagentID else { return session }
        guard TerminalChatImageService.isSafeComponent(agentID) else { return nil }
        return session.deletingPathExtension().appendingPathComponent("subagents/agent-\(agentID).jsonl")
    }

    static func decode(
        _ lines: [TranscriptLine], file: URL, sessionID: String, repoPath: String, includesSidechain: Bool = false,
        log: TranscriptReadLog = .shared
    ) -> [TerminalTranscriptRecord] {
        var unreadable: TranscriptLine?
        let records = lines.compactMap { line -> TerminalTranscriptRecord? in
            guard let record = (try? JSONSerialization.jsonObject(with: line.data)) as? [String: Any] else {
                unreadable = unreadable ?? line
                return nil
            }
            let location = TranscriptLineLocation(
                transcriptPath: file.path, sessionID: sessionID, offset: line.offset, length: line.data.count
            )
            return TerminalTranscriptRecordDecoder.decode(
                record, index: line.index, line: location, fallbackCwd: repoPath, includesSidechain: includesSidechain
            )
        }
        // JSON olmayan satır atlanır (davranış aynı); ilki dosya başına bir kez
        // günlüğe düşer. Satırın içeriği yazılmaz.
        if let unreadable {
            log.report(
                TranscriptReadLog.lineKey(file),
                "skipped a transcript line that is not JSON in \(file.lastPathComponent) at byte \(unreadable.offset) (\(unreadable.data.count) bytes)"
            )
        }
        return records
    }
}
