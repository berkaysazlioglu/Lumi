import Foundation
import LumiKit

/// Sohbetler (karar 153): prompt'ların okunduğu transcript dosyalarının listesi
/// ve bir sohbetin diskteki bütün izleriyle silinmesi.
extension ClaudePromptSourceService: PromptChatManaging {
    /// Transcript'ten çıkarılan, dosya değişmedikçe geçerli kalan özet.
    struct ChatSummary: Equatable {
        let modified: Date
        let size: Int
        let title: String
        let cwd: String
        let promptCount: Int
        let model: String?
    }

    private static let sessionsDirectory = "sessions"
    private static let fileHistoryDirectory = "file-history"
    private static let sessionEnvironmentDirectory = "session-env"
    /// `history.jsonl` yazılırken araya Claude'un eki girerse yeniden denenir.
    private static let historyRewriteAttempts = 3

    /// `kill(pid, 0)`: süreç var mı? `EPERM` de "var" demektir.
    public static func processExists(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    // MARK: - Liste

    public func listChats(roots: [PromptProjectRoot]) async -> [PromptChat] {
        var resolver = makeResolver(roots: roots)
        let running = runningSessions()
        var chats: [PromptChat] = []
        var seen = Set<String>()
        let transcripts = transcriptFiles()
        for url in transcripts {
            if Task.isCancelled { break }
            let sessionID = url.deletingPathExtension().lastPathComponent
            guard seen.insert(sessionID).inserted, let summary = summary(of: url) else { continue }
            chats.append(PromptChat(
                id: sessionID,
                title: summary.title,
                project: resolver.project(for: summary.cwd.isEmpty ? url.deletingLastPathComponent().path : summary.cwd),
                cwd: summary.cwd,
                transcriptPath: url.path,
                lastActivity: summary.modified,
                promptCount: summary.promptCount,
                model: summary.model,
                sizeBytes: footprint(of: url).reduce(0) { $0 + diskSize($1) },
                isRunning: running[sessionID] != nil
            ))
            await Task.yield()
        }
        // Silinmiş transcript'lerin özetleri önbellekte birikmesin.
        let livePaths = Set(transcripts.map(\.path))
        chatSummaries = chatSummaries.filter { livePaths.contains($0.key) }
        return chats.sorted { $0.lastActivity != $1.lastActivity ? $0.lastActivity > $1.lastActivity : $0.id < $1.id }
    }

    private func summary(of url: URL) -> ChatSummary? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue else { return nil }
        if let cached = chatSummaries[url.path], cached.modified == modified, cached.size == size { return cached }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        let scan = ClaudePromptTranscriptScanner.scan(data)
        let firstPrompt = scan.entries.first.map { entry in
            entry.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
        let title = scan.customTitle ?? scan.aiTitle ?? firstPrompt ?? PromptChat.untitled
        let summary = ChatSummary(
            modified: modified,
            size: size,
            title: String(title.prefix(PromptChat.maxTitleLength)),
            cwd: scan.entries.first?.cwd ?? "",
            promptCount: scan.entries.count,
            model: scan.entries.last { $0.model != nil }?.model
        )
        chatSummaries[url.path] = summary
        return summary
    }

    /// `<home>/sessions/<pid>.json`: çalışan Claude süreçleri ve oturumları —
    /// kullanıcının kendi home'u + her hesabın profil home'u (karar 190:
    /// `sessions` home'lar arasında paylaşılmaz). Süreç ölmüşse dosya bayattır.
    private func runningSessions() -> [String: Int32] {
        let homes = [claudeRoot] + profileHomes()
        let files = homes.flatMap { home in
            let directory = home.appendingPathComponent(Self.sessionsDirectory)
            return (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        }
        var running: [String: Int32] = [:]
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let sessionID = object["sessionId"] as? String,
                  let pid = (object["pid"] as? NSNumber)?.int32Value, pid > 0,
                  isProcessAlive(pid) else { continue }
            running[sessionID] = pid
        }
        return running
    }

    // MARK: - Silme

    public func deleteChat(_ chat: PromptChat) async throws {
        let transcript = URL(fileURLWithPath: chat.transcriptPath).standardizedFileURL
        let sessionID = transcript.deletingPathExtension().lastPathComponent
        // Yol listeden gelse bile Claude'un proje kökünün dışına dokunulmaz.
        guard transcript.pathExtension == Self.transcriptExtension, sessionID == chat.id,
              AgentHistoryService.isInside(transcript, root: projectsRoot) else {
            throw LumiError.chatDeletionFailed(detail: "Refusing to delete a transcript outside \(projectsRoot.path).")
        }
        if let pid = runningSessions()[sessionID] {
            throw LumiError.chatDeletionFailed(
                detail: "The chat is still running (pid \(pid)). Close its Claude session first."
            )
        }
        for url in footprint(of: transcript) {
            try remove(url)
        }
        try removeHistoryLines(of: sessionID)
        resumeOffsets[sessionID] = nil
        transcriptPaths[sessionID] = nil
        chatSummaries[transcript.path] = nil
    }

    /// Sohbetin diskte VAR OLAN bütün parçaları: transcript, `<oturum>/` yan
    /// dizini (alt ajanlar, araç sonuçları), dosya geçmişi, oturum ortamı ve
    /// geçici dizin (scratchpad, görev çıktıları).
    private func footprint(of transcript: URL) -> [URL] {
        let sessionID = transcript.deletingPathExtension().lastPathComponent
        let projectName = transcript.deletingLastPathComponent().lastPathComponent
        let candidates = [
            transcript,
            transcript.deletingPathExtension(),
            claudeRoot.appendingPathComponent(Self.fileHistoryDirectory).appendingPathComponent(sessionID),
            claudeRoot.appendingPathComponent(Self.sessionEnvironmentDirectory).appendingPathComponent(sessionID),
            temporaryRoot.appendingPathComponent(projectName).appendingPathComponent(sessionID),
        ]
        return candidates.filter { fileManager.fileExists(atPath: $0.path) }
    }

    private func diskSize(_ url: URL) -> Int64 {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        guard isDirectory.boolValue else { return fileSize(url) }
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += fileSize(file)
        }
        return total
    }

    private func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private func remove(_ url: URL) throws {
        do {
            if usesTrash {
                try fileManager.trashItem(at: url, resultingItemURL: nil)
            } else {
                try fileManager.removeItem(at: url)
            }
        } catch {
            throw LumiError.chatDeletionFailed(detail: "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Oturumun prompt'larını Claude'un `history.jsonl`'inden çıkarır — yoksa
    /// `Load All Prompts` silinen sohbetin prompt'larını oradan geri getirirdi.
    /// Dosyaya çalışan Claude oturumları da ekler: okuma ile yazma arasında
    /// boyut değiştiyse baştan okunur.
    private func removeHistoryLines(of sessionID: String) throws {
        let file = claudeRoot.appendingPathComponent(Self.historyFileName)
        let needle = Data(#""sessionId":"\#(sessionID)""#.utf8)
        for _ in 0..<Self.historyRewriteAttempts {
            guard let data = try? Data(contentsOf: file) else { return }
            let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            let kept = lines.filter { $0.range(of: needle) == nil }
            guard kept.count != lines.count else { return }
            var rewritten = Data(capacity: data.count)
            for line in kept {
                rewritten.append(line)
                rewritten.append(0x0A)
            }
            let currentSize = (try? fileManager.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue
            guard currentSize == data.count else { continue }
            do {
                try rewritten.write(to: file, options: .atomic)
                return
            } catch {
                throw LumiError.chatDeletionFailed(detail: "history.jsonl: \(error.localizedDescription)")
            }
        }
        throw LumiError.chatDeletionFailed(detail: "history.jsonl kept changing; its lines for this chat were left in place.")
    }
}
