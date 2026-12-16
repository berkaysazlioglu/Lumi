import Foundation
import LumiKit

/// Claude'un kendi kayıtlarından prompt okur (karar 152):
/// `~/.claude/projects/*/<oturum>.jsonl` transcript'leri + transcript'i silinmiş
/// oturumlar için `~/.claude/history.jsonl`.
///
/// Canlı yakalama da buradan geçer: hook yalnız "bu oturumda bir şey oldu" der,
/// prompt'un kendisi transcript'ten okunur — böylece yakalanan kayıt ile toplu
/// yüklenen kayıt aynı kimliği (turun `uuid`'si) ve aynı alanları taşır.
public actor ClaudePromptSourceService: PromptSourceReading {
    private let home: URL
    private let environment: [String: String]
    private let managedWorkspaceRoot: String
    let fileManager = FileManager.default
    /// Claude Code'un oturum başına geçici dizinlerinin kökü
    /// (`/private/tmp/claude-<uid>/<proje>/<oturum>/` — scratchpad, görevler).
    let temporaryRoot: URL
    /// `true`: silinen sohbet dosyaları çöp kutusuna taşınır; testler kalıcı siler.
    let usesTrash: Bool
    let isProcessAlive: @Sendable (Int32) -> Bool
    /// Oturum başına son taramanın kaldığı bayt (canlı yakalama artımlıdır).
    var resumeOffsets: [String: Int] = [:]
    /// Oturum kimliği → transcript yolu (bir kez bulunur).
    var transcriptPaths: [String: URL] = [:]
    /// Sohbet listesi önbelleği: transcript değişmediyse yeniden taranmaz.
    var chatSummaries: [String: ChatSummary] = [:]

    /// Karar 190: yönetilen hesapların profil home'ları. Geçmiş dizinleri
    /// varsayılan home'a linkli olduğu için transcript'ler aynı yerdedir, ama
    /// canlı süreç kaydı (`sessions/`) home'a özeldir.
    let profileHomes: @Sendable () -> [URL]

    static let transcriptExtension = "jsonl"
    static let historyFileName = "history.jsonl"
    private static let pasteCacheDirectory = "paste-cache"

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        managedWorkspaceRoot: String = WorkspaceService.defaultRoot.path,
        temporaryRoot: URL = URL(fileURLWithPath: "/private/tmp/claude-\(getuid())"),
        usesTrash: Bool = true,
        isProcessAlive: @escaping @Sendable (Int32) -> Bool = ClaudePromptSourceService.processExists,
        profileHomes: @escaping @Sendable () -> [URL] = { [] }
    ) {
        self.profileHomes = profileHomes
        self.home = home
        self.environment = environment
        self.managedWorkspaceRoot = managedWorkspaceRoot
        self.temporaryRoot = temporaryRoot
        self.usesTrash = usesTrash
        self.isProcessAlive = isProcessAlive
    }

    var claudeRoot: URL { AgentDataRoots(home: home, environment: environment).claude }
    var projectsRoot: URL { claudeRoot.appendingPathComponent("projects") }

    // MARK: - Toplu yükleme

    public func importAll(
        knownSessions: Set<String>,
        roots: [PromptProjectRoot],
        progress: @escaping @Sendable (PromptImportProgress) -> Void
    ) async -> [PromptRecord] {
        var resolver = makeResolver(roots: roots)
        let transcripts = transcriptFiles()
        var records: [PromptRecord] = []
        var seen = Set<String>()
        var transcriptSessions = knownSessions
        progress(PromptImportProgress(filesDone: 0, filesTotal: transcripts.count, promptsFound: 0))

        for (index, url) in transcripts.enumerated() {
            if Task.isCancelled { return records }
            let sessionID = url.deletingPathExtension().lastPathComponent
            transcriptSessions.insert(sessionID)
            if let data = try? Data(contentsOf: url, options: .alwaysMapped) {
                for entry in ClaudePromptTranscriptScanner.scan(data).entries where seen.insert(entry.uuid).inserted {
                    records.append(record(from: entry, fallbackSession: sessionID, resolver: &resolver))
                }
            } else {
                LumiLog.logger("prompts").error("unreadable transcript: \(url.path, privacy: .public)")
            }
            progress(PromptImportProgress(
                filesDone: index + 1, filesTotal: transcripts.count, promptsFound: records.count
            ))
            // Yüzlerce dosyalık tarama iptale ve diğer actor çağrılarına yer açsın.
            await Task.yield()
        }

        for entry in historyEntries() where seen.insert(entry.id).inserted {
            if let sessionID = entry.sessionID, transcriptSessions.contains(sessionID) { continue }
            records.append(PromptRecord(
                id: entry.id,
                text: entry.text,
                date: entry.date,
                cwd: entry.project,
                project: resolver.project(for: entry.project),
                sessionID: entry.sessionID
            ))
        }
        progress(PromptImportProgress(
            filesDone: transcripts.count, filesTotal: transcripts.count, promptsFound: records.count
        ))
        return records
    }

    // MARK: - Canlı yakalama

    public func scanSession(_ sessionID: String, roots: [PromptProjectRoot]) async -> [PromptRecord] {
        guard let url = transcriptURL(for: sessionID),
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        // Dosya küçüldüyse (yeniden yazıldı) baştan okunur.
        let offset = min(resumeOffsets[sessionID] ?? 0, data.count)
        let result = ClaudePromptTranscriptScanner.scan(data, from: offset)
        resumeOffsets[sessionID] = result.resumeOffset
        var resolver = makeResolver(roots: roots)
        return result.entries.map { record(from: $0, fallbackSession: sessionID, resolver: &resolver) }
    }

    // MARK: - Yardımcılar

    private func record(
        from entry: ClaudePromptTranscriptScanner.Entry,
        fallbackSession: String,
        resolver: inout PromptProjectResolver
    ) -> PromptRecord {
        PromptRecord(
            id: entry.uuid,
            text: entry.text,
            date: entry.date,
            cwd: entry.cwd,
            project: resolver.project(for: entry.cwd),
            model: entry.model,
            sessionID: entry.sessionID ?? fallbackSession
        )
    }

    func makeResolver(roots: [PromptProjectRoot]) -> PromptProjectResolver {
        let fileManager = fileManager
        return PromptProjectResolver(roots: roots, managedWorkspaceRoot: managedWorkspaceRoot) { directory in
            PromptProjectResolver.vcsMarkers.contains {
                fileManager.fileExists(atPath: (directory as NSString).appendingPathComponent($0))
            }
        }
    }

    /// Her proje dizininin ÜST düzey transcript'leri — alt ajan zincirleri
    /// (`<oturum>/subagents/`) kullanıcının yazdığı prompt taşımaz.
    func transcriptFiles() -> [URL] {
        let projects = (try? fileManager.contentsOfDirectory(
            at: projectsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        return projects.flatMap { project in
            ((try? fileManager.contentsOfDirectory(
                at: project, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []).filter { $0.pathExtension == Self.transcriptExtension }
        }
        .sorted { $0.path < $1.path }
    }

    private func transcriptURL(for sessionID: String) -> URL? {
        if let known = transcriptPaths[sessionID], fileManager.fileExists(atPath: known.path) { return known }
        // Kimlik hook'tan gelir; dosya adı olarak kullanılmadan önce sınırlanır.
        guard !sessionID.isEmpty, !sessionID.contains("/"), !sessionID.hasPrefix(".") else { return nil }
        let projects = (try? fileManager.contentsOfDirectory(
            at: projectsRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        let fileName = "\(sessionID).\(Self.transcriptExtension)"
        let found = projects.lazy
            .map { $0.appendingPathComponent(fileName) }
            .first { self.fileManager.fileExists(atPath: $0.path) }
        transcriptPaths[sessionID] = found
        return found
    }

    private func historyEntries() -> [ClaudePromptHistoryParser.Entry] {
        guard let data = try? Data(contentsOf: claudeRoot.appendingPathComponent(Self.historyFileName)) else {
            return []
        }
        let cache = claudeRoot.appendingPathComponent(Self.pasteCacheDirectory)
        return ClaudePromptHistoryParser.parse(data) { hash in
            // Hash dosya adına girer; yalnız onaltılık karakterler kabul edilir.
            guard !hash.isEmpty, hash.allSatisfy(\.isHexDigit) else { return nil }
            return try? String(contentsOf: cache.appendingPathComponent("\(hash).txt"), encoding: .utf8)
        }
    }
}
