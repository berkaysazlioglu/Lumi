import Foundation
import LumiKit

/// Bellekte duran prompt kütüphanesi diski (karar 152): yazılanları kaydeder,
/// `load` aynı günlüğü yeniden oynatır.
public final class FakePromptLibraryFile: PromptLibraryPersisting, @unchecked Sendable {
    private let lock = NSLock()
    private var _snapshot: PromptLibrarySnapshot
    private var _appended: [[PromptLibraryChange]] = []
    private var _savedSettings: [PromptLibrarySettings] = []
    private var _resetCount = 0
    private var writeError: LumiError?

    public init(snapshot: PromptLibrarySnapshot = PromptLibrarySnapshot()) {
        _snapshot = snapshot
    }

    public var appended: [[PromptLibraryChange]] { lock.withLock { _appended } }
    public var savedSettings: [PromptLibrarySettings] { lock.withLock { _savedSettings } }
    public var resetCount: Int { lock.withLock { _resetCount } }
    /// Sonraki yazımlar bu hatayı fırlatır (`nil` = başarılı).
    public func failWrites(with error: LumiError?) { lock.withLock { writeError = error } }

    public func load() async -> PromptLibrarySnapshot { lock.withLock { _snapshot } }

    public func append(_ changes: [PromptLibraryChange]) async throws {
        try lock.withLock {
            if let writeError { throw writeError }
            _appended.append(changes)
            for change in changes {
                switch change {
                case .upsert(let record):
                    _snapshot.records.removeAll { $0.id == record.id }
                    _snapshot.records.append(record)
                    _snapshot.deletedIDs.remove(record.id)
                case .delete(let id):
                    _snapshot.records.removeAll { $0.id == id }
                    _snapshot.deletedIDs.insert(id)
                }
            }
        }
    }

    public func reset() async throws {
        try lock.withLock {
            if let writeError { throw writeError }
            _resetCount += 1
            _snapshot.records = []
            _snapshot.deletedIDs = []
        }
    }

    public func saveSettings(_ settings: PromptLibrarySettings) async throws {
        try lock.withLock {
            if let writeError { throw writeError }
            _savedSettings.append(settings)
            _snapshot.settings = settings
        }
    }
}

/// Sahte prompt kaynağı: toplu yükleme ve oturum taraması için hazır cevaplar.
public final class FakePromptSource: PromptSourceReading, @unchecked Sendable {
    private let lock = NSLock()
    private var importResult: [PromptRecord] = []
    private var sessionResults: [String: [PromptRecord]] = [:]
    private var _importCalls: [Set<String>] = []
    private var _scannedSessions: [String] = []
    private var _lastRoots: [PromptProjectRoot] = []

    public init() {}

    public func stubImport(_ records: [PromptRecord]) { lock.withLock { importResult = records } }
    public func stubSession(_ sessionID: String, _ records: [PromptRecord]) {
        lock.withLock { sessionResults[sessionID] = records }
    }

    /// Her `importAll` çağrısının `knownSessions` argümanı.
    public var importCalls: [Set<String>] { lock.withLock { _importCalls } }
    public var scannedSessions: [String] { lock.withLock { _scannedSessions } }
    public var lastRoots: [PromptProjectRoot] { lock.withLock { _lastRoots } }

    public func importAll(
        knownSessions: Set<String>,
        roots: [PromptProjectRoot],
        progress: @escaping @Sendable (PromptImportProgress) -> Void
    ) async -> [PromptRecord] {
        let records = lock.withLock { () -> [PromptRecord] in
            _importCalls.append(knownSessions)
            _lastRoots = roots
            return importResult
        }
        progress(PromptImportProgress(filesDone: 1, filesTotal: 1, promptsFound: records.count))
        return records
    }

    public func scanSession(_ sessionID: String, roots: [PromptProjectRoot]) async -> [PromptRecord] {
        lock.withLock {
            _scannedSessions.append(sessionID)
            _lastRoots = roots
            return sessionResults[sessionID] ?? []
        }
    }
}

/// Sahte etiketleyici: öneri ve atama için hazır cevap ya da hata.
public final class FakePromptTagger: PromptTagging, @unchecked Sendable {
    private let lock = NSLock()
    private var suggestion: Result<[PromptTag], LumiError> = .success([])
    private var assignment: @Sendable ([PromptTagInput], [PromptTag]) throws -> [String: [String]] = { prompts, tags in
        Dictionary(uniqueKeysWithValues: prompts.map { ($0.id, tags.first.map { [$0.name] } ?? []) })
    }
    private var _suggestCalls: [(samples: [String], focus: String)] = []
    private var _assignCalls: [[PromptTagInput]] = []

    public init() {}

    public func stubSuggestion(_ result: Result<[PromptTag], LumiError>) { lock.withLock { suggestion = result } }
    public func stubAssignment(
        _ handler: @escaping @Sendable ([PromptTagInput], [PromptTag]) throws -> [String: [String]]
    ) {
        lock.withLock { assignment = handler }
    }

    public var suggestCalls: [(samples: [String], focus: String)] { lock.withLock { _suggestCalls } }
    public var assignCalls: [[PromptTagInput]] { lock.withLock { _assignCalls } }

    public func suggestTags(samples: [String], focus: String) async throws -> [PromptTag] {
        try lock.withLock {
            _suggestCalls.append((samples, focus))
            return try suggestion.get()
        }
    }

    public func assignTags(to prompts: [PromptTagInput], tags: [PromptTag]) async throws -> [String: [String]] {
        let handler = lock.withLock { () -> @Sendable ([PromptTagInput], [PromptTag]) throws -> [String: [String]] in
            _assignCalls.append(prompts)
            return assignment
        }
        return try handler(prompts, tags)
    }
}

/// Sahte sohbet servisi (karar 153): listeyi döner, silmeleri kaydeder.
public final class FakePromptChats: PromptChatManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var chats: [PromptChat] = []
    private var deleteError: LumiError?
    private var _deleted: [String] = []
    private var _listCount = 0

    public init(chats: [PromptChat] = []) {
        self.chats = chats
    }

    public func stub(_ chats: [PromptChat]) { lock.withLock { self.chats = chats } }
    /// Sonraki silmeler bu hatayı fırlatır (`nil` = başarılı).
    public func failDeletes(with error: LumiError?) { lock.withLock { deleteError = error } }

    public var deleted: [String] { lock.withLock { _deleted } }
    public var listCount: Int { lock.withLock { _listCount } }

    public func listChats(roots: [PromptProjectRoot]) async -> [PromptChat] {
        lock.withLock {
            _listCount += 1
            return chats
        }
    }

    public func deleteChat(_ chat: PromptChat) async throws {
        try lock.withLock {
            if let deleteError { throw deleteError }
            _deleted.append(chat.id)
            chats.removeAll { $0.id == chat.id }
        }
    }
}
