import Foundation
import LumiKit

/// Hub'ın çözdüğü transkript (karar 215). Kalınan yer hub'da durur; buradaki imleç
/// yalnız onun numarasıdır.
struct RemoteTranscriptSource: TerminalChatTranscriptSourcing {
    /// Akış açar; hub bağlı değilse hemen biter ve görünüm yeniden dener.
    let open: @MainActor @Sendable (TerminalChatTranscriptReference, _ resumeToken: UInt64?) -> AsyncStream<RemoteChatPush>

    func stream(_ transcript: TerminalChatTranscriptReference) -> AsyncStream<TerminalChatTranscriptEvent> {
        let updates = updates(transcript, resumingAt: nil)
        return AsyncStream { continuation in
            let task = Task {
                for await update in updates { continuation.yield(update.event) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func updates(
        _ transcript: TerminalChatTranscriptReference, resumingAt cursor: TerminalChatTranscriptCursor?
    ) -> AsyncStream<TerminalChatTranscriptUpdate> {
        AsyncStream { continuation in
            let task = Task {
                for await push in await open(transcript, cursor?.offset) {
                    guard case .transcript(let records, let isSnapshot, let token) = push else { continue }
                    continuation.yield(TerminalChatTranscriptUpdate(
                        event: isSnapshot ? .snapshot(records) : .append(records),
                        cursor: token == 0 ? nil : TerminalChatTranscriptCursor(offset: token, lineIndex: 0)))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Görseller ekrana gelince istenir ve önbelleğe yazılır. Hub'daki yol bu Mac'te de
/// var olabilir (aynı kullanıcı adı): yerel diske hiçbir zaman o yolla bakılmaz.
actor RemoteChatImages: TerminalChatImageServicing {
    private let directory: URL
    private let local: any TerminalChatImageServicing
    private let fetch: @MainActor @Sendable (TerminalChatImage) async -> (data: Data, ext: String)?
    private var known: [String: URL] = [:]
    private var loading: [String: Task<URL?, Never>] = [:]

    init(
        directory: URL, local: any TerminalChatImageServicing,
        fetch: @escaping @MainActor @Sendable (TerminalChatImage) async -> (data: Data, ext: String)?
    ) {
        self.directory = directory
        self.local = local
        self.fetch = fetch
    }

    /// Buradan eklenen dosyanın hub'daki yolu: geri indirilmez.
    func remember(_ file: URL, for remotePath: String) { known[remotePath] = file }

    func file(for image: TerminalChatImage) async -> URL? {
        if let uploaded = image.candidatePaths.lazy.compactMap({ self.known[$0] }).first { return uploaded }
        if let cached = known[image.id], FileManager.default.fileExists(atPath: cached.path) { return cached }
        if let task = loading[image.id] { return await task.value }
        let (directory, fetch) = (directory, fetch)
        let task = Task<URL?, Never> {
            guard let loaded = await fetch(image) else { return nil }
            let ext = loaded.ext.allSatisfy { $0.isLetter || $0.isNumber } && !loaded.ext.isEmpty ? loaded.ext : "png"
            let file = directory.appendingPathComponent(UUID().uuidString + "." + ext)
            do {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try loaded.data.write(to: file, options: .atomic)
                return file
            } catch { return nil }
        }
        loading[image.id] = task
        let file = await task.value
        loading[image.id] = nil
        known[image.id] = file
        return file
    }

    func storeAttachment(_ data: Data) async throws -> URL { try await local.storeAttachment(data) }

    /// Bağlantı bitti: indirilen görseller diskte bırakılmaz.
    func clear() {
        known = [:]
        try? FileManager.default.removeItem(at: directory)
    }
}

struct RemoteSideQuestions: ClaudeSideQuestioning {
    let send: @MainActor @Sendable (ClaudeSideQuestionRequest) async throws -> String
    func ask(_ request: ClaudeSideQuestionRequest) async throws -> String { try await send(request) }
}

/// Katalog ve gönderme tuşu hub'ın dosyalarındadır. Protokoller terminali değil hesabın
/// dizinini alır: uzak terminalde o alan terminalin kimliğini taşır (`RemoteHubChat.meta`).
struct RemoteCodexCatalog: CodexChatCataloging {
    let ask: @MainActor @Sendable (_ terminal: String?, RemoteChatRequest) async -> RemoteChatReply?

    func models(codexHome: String?) async -> [CodexModel] {
        guard case .models(let models) = await ask(codexHome, .codexModels) else { return [] }
        return models
    }

    func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill] {
        guard case .skills(let skills) = await ask(codexHome, .codexSkills) else { return [] }
        return skills
    }
}

struct RemoteSubmitKey: ClaudeSubmitKeyReading {
    let ask: @MainActor @Sendable (_ terminal: String?, RemoteChatRequest) async -> RemoteChatReply?

    func submitSequence(configDirectory: String?) async -> String {
        guard case .text(let key) = await ask(configDirectory, .submitKey) else { return ClaudeSubmitKey.enter }
        return key
    }
}

/// TUI'nin tepkisi ekrana ağ gecikmesi kadar geç düşer: adımlar arası paylar ölçülen
/// gidiş-dönüş süresi kadar uzar. Tuş tuş yazımın kısa araları olduğu gibi kalır.
final class RemotePacing: KeystrokeScheduling, @unchecked Sendable {
    static let limit: Duration = .seconds(1)
    private static let shortest: Duration = .milliseconds(100)
    private let lock = NSLock()
    private var latency: Duration = .milliseconds(100)

    func note(_ roundTrip: Duration) { lock.withLock { latency = min(roundTrip, Self.limit) } }

    func sleep(_ duration: Duration) async throws {
        let extra = lock.withLock { latency }
        try await Task.sleep(for: duration >= Self.shortest ? duration + extra : duration)
    }
}
