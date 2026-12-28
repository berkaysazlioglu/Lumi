import Foundation
import LumiKit

/// Tam chat'in hub tarafı (karar 215): controller'ın `chat_rpc` isteklerini bu Mac'in
/// kendi chat servisleriyle cevaplar. Yalnız kimliği doğrulanmış hub kanalından
/// çağrılır; telefon kanalı bu isteği göremez.
@MainActor
public final class RemoteChatHost {
    public struct Services {
        let screens: any TerminalScreenReading
        let transcripts: any TerminalChatTranscriptSourcing
        let images: any TerminalChatImageServicing
        let sideQuestions: (any ClaudeSideQuestioning)?
        let codexCatalog: (any CodexChatCataloging)?
        let submitKeys: (any ClaudeSubmitKeyReading)?
        /// Checkout'un dosya ağacı; serbest terminalin dizini için boş (karar 108).
        let files: @MainActor (String) async -> [FileTreeNode]

        public init(
            screens: any TerminalScreenReading, transcripts: any TerminalChatTranscriptSourcing,
            images: any TerminalChatImageServicing, sideQuestions: (any ClaudeSideQuestioning)? = nil,
            codexCatalog: (any CodexChatCataloging)? = nil, submitKeys: (any ClaudeSubmitKeyReading)? = nil,
            files: @escaping @MainActor (String) async -> [FileTreeNode] = { _ in [] }
        ) {
            self.screens = screens
            self.transcripts = transcripts
            self.images = images
            self.sideQuestions = sideQuestions
            self.codexCatalog = codexCatalog
            self.submitKeys = submitKeys
            self.files = files
        }
    }

    /// Bir controller bağlantısına `command_result` gövdesi yollar.
    typealias Send = @MainActor @Sendable (RemoteChatFrame) async -> Void

    nonisolated static let action = "chat_rpc"
    nonisolated static let streamPrefix = "chat:"
    /// Süren turun yeni izleyiciye tekrarlanan olayları.
    static let replayLimit = 64
    static let cursorLimit = 256

    private let terminal: any TerminalServicing
    private let services: Services
    private let uploads: RemoteChatUploads
    private var streams: [String: (connection: String, terminal: TerminalID, task: Task<Void, Never>)] = [:]
    private var hookWatchers: [String: (terminal: TerminalID, queue: AsyncStream<RemoteChatPush>.Continuation)] = [:]
    private var recentHooks: [TerminalID: [AgentHookEvent]] = [:]
    /// Controller'ın geri verebileceği kalınan yerler: Codex'inki çözücü durumu
    /// taşır ve tele girmez. Unutulan yer sohbeti baştan okutur, kayıp olmaz.
    private var cursors: [UInt64: (reference: TerminalChatTranscriptReference, cursor: TerminalChatTranscriptCursor)] = [:]
    private var cursorOrder: [UInt64] = []
    /// Controller'ın açtırdığı dal terminali hub'ın başındaki kullanıcının seçimini almaz.
    private let onBackgroundSpawn: @MainActor (TerminalID) -> Void

    init(
        terminal: any TerminalServicing, services: Services, uploads: RemoteChatUploads = RemoteChatUploads(),
        onBackgroundSpawn: @escaping @MainActor (TerminalID) -> Void = { _ in }
    ) {
        self.terminal = terminal
        self.services = services
        self.uploads = uploads
        self.onBackgroundSpawn = onBackgroundSpawn
    }

    // MARK: - İstekler

    /// Yazım ve iptal sırayla burada biter; uzun sürebilen işler frame döngüsünü
    /// tutmasın diye kendi görevinde koşar.
    func handle(_ payload: [String: Any], from connection: String, send: @escaping Send) async {
        guard let commandID = payload["commandId"] as? String else { return }
        guard let body = (payload["body"] as? String)?.data(using: .utf8),
              let request = try? JSONDecoder().decode(RemoteChatRequest.self, from: body) else {
            await send(.failure(commandID, RemoteChatError.badRequest))
            return
        }
        guard let meta = meta(payload["sessionId"] as? String) else {
            await send(.failure(commandID, RemoteChatError.sessionNotFound))
            return
        }
        switch request {
        case .write(let text, let expecting):
            await send(write(text, expecting: expecting, to: meta, commandID: commandID))
        case .unfollow(let streamID):
            endStream(Self.key(connection, streamID))
        case .follow(let streamID, let sessionID, let subagentID, let path, let token):
            guard let reference = meta.chatTranscript, reference.sessionID == sessionID else {
                await push(.ended, on: streamID, send)
                return
            }
            let known = subagentID.map(reference.subagent) ?? reference.with(transcriptPath: path)
            follow(known, resumeToken: token, meta.id, streamID, connection, send)
        case .watchHooks(let streamID):
            watchHooks(meta.id, streamID, connection, send)
        case .attach(let uploadID, let name, let chunk, let isLast):
            do {
                let path = try uploads.append(chunk, name: name, uploadID: uploadID, isLast: isLast)
                await respond(path.map { .text($0) } ?? .done, to: commandID, send)
            } catch {
                await send(.failure(commandID, (error as? RemoteChatUploads.Failure)?.code ?? RemoteChatError.failed))
            }
        default:
            Task {
                do {
                    await self.respond(try await self.answer(request, meta), to: commandID, send)
                } catch {
                    await send(.failure(commandID, error.localizedDescription))
                }
            }
        }
    }

    private func answer(_ request: RemoteChatRequest, _ meta: TerminalMeta) async throws -> RemoteChatReply {
        switch request {
        case .isAgentInForeground(let provider):
            return .flag(await terminal.isAgentInForeground(meta.id, provider: provider))
        case .submitKey:
            return .text(await services.submitKeys?.submitSequence(configDirectory: meta.claudeConfigDir) ?? ClaudeSubmitKey.enter)
        case .codexModels:
            return .models(await services.codexCatalog?.models(codexHome: meta.codexHome) ?? [])
        case .codexSkills:
            return .skills(await services.codexCatalog?.skills(codexHome: meta.codexHome, repoPath: meta.repoPath) ?? [])
        case .files:
            return .files(await services.files(meta.repoPath))
        case .sideQuestion(let asked):
            guard let sideQuestions = services.sideQuestions, let sessionID = meta.claudeSessionID else {
                throw RemoteControllerError.failed(RemoteChatError.failed)
            }
            // Oturum, dizin ve hesap controller'ın sözüne değil bu terminale bakılarak seçilir.
            return .text(try await sideQuestions.ask(ClaudeSideQuestionRequest(
                sessionID: sessionID, workingDirectory: meta.repoPath, configDirectory: meta.claudeConfigDir,
                modelID: asked.modelID, effort: asked.effort, previous: asked.previous, question: asked.question)))
        case .image(let image):
            return await self.image(image)
        case .fork:
            return try fork(meta)
        case .follow, .watchHooks, .unfollow, .write, .attach:
            return .done
        }
    }

    private func write(_ text: String, expecting: TerminalScreenGuard, to meta: TerminalMeta, commandID: String) -> RemoteChatFrame {
        let current = TerminalScreenGuard.read(services.screens.screen(meta.id), provider: meta.chatProvider)
        guard current == expecting else {
            rlog("chat write reddedildi: ekran değişti sid=\(meta.id.description.prefix(8))")
            return .failure(commandID, RemoteChatError.screenChanged)
        }
        do {
            try terminal.write(id: meta.id, text: text)
            return RemoteChatFrame(commandID: commandID)
        } catch {
            return .failure(commandID, "\(error)")
        }
    }

    private func image(_ image: TerminalChatImage) async -> RemoteChatReply {
        // Yalnız görsel uzantılı özgün dosyalar okunur; yoksa transkriptteki kopya.
        let safe = image.with(candidatePaths: image.candidatePaths.filter(TerminalChatToolSummary.isImagePath))
        guard let file = await services.images.file(for: safe) else { return .image(nil, ext: "") }
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file) else { return .image(nil, ext: "") }
            guard data.count > RemoteImageEncoder.byteBudget else { return .image(data, ext: file.pathExtension) }
            let fitted = RemoteImageEncoder.encode(data, budget: Self.imageBudget, maxLongEdge: Self.imageLongEdge)
            return .image(fitted?.data, ext: fitted?.ext ?? "")
        }.value
    }

    private nonisolated static let imageBudget = 2 * 1024 * 1024
    private nonisolated static let imageLongEdge = 2400

    private func fork(_ meta: TerminalMeta) throws -> RemoteChatReply {
        guard let provider = meta.chatProvider, let sessionID = meta.chatSessionID,
              let command = TerminalChatForkCommand.command(
                  provider: provider, sessionID: sessionID, arguments: meta.claudeLaunchArguments ?? []
              ) else { throw RemoteControllerError.failed(RemoteChatError.failed) }
        let forked = try terminal.spawn(
            repoPath: meta.repoPath, task: nil, command: command, environment: TerminalChatForkCommand.environment(for: meta))
        onBackgroundSpawn(forked.id)
        return .text(forked.id.description)
    }

    // MARK: - Akışlar

    private func follow(
        _ reference: TerminalChatTranscriptReference, resumeToken: UInt64?, _ terminal: TerminalID,
        _ streamID: String, _ connection: String, _ send: @escaping Send
    ) {
        let known = resumeToken.flatMap { cursors[$0] }.flatMap { $0.reference == reference ? $0.cursor : nil }
        let updates = services.transcripts.updates(reference, resumingAt: known)
        start(streamID, connection, terminal) { [weak self] in
            for await update in updates {
                guard let self, !Task.isCancelled else { return }
                let token = self.remember(update.cursor, of: reference)
                switch update.event {
                case .snapshot(let records):
                    await self.push(.transcript(records, isSnapshot: true, resumeToken: token), on: streamID, send)
                case .append(let records):
                    await self.push(.transcript(records, isSnapshot: false, resumeToken: token), on: streamID, send)
                }
            }
            guard !Task.isCancelled else { return }
            await self?.push(.ended, on: streamID, send)
        }
    }

    private func watchHooks(_ terminal: TerminalID, _ streamID: String, _ connection: String, _ send: @escaping Send) {
        let key = Self.key(connection, streamID)
        let (queue, continuation) = AsyncStream.makeStream(of: RemoteChatPush.self)
        for event in recentHooks[terminal] ?? [] { continuation.yield(.hook(event, isReplay: true)) }
        start(streamID, connection, terminal) { [weak self] in
            for await item in queue {
                guard !Task.isCancelled else { return }
                await self?.push(item, on: streamID, send)
            }
        }
        hookWatchers[key] = (terminal, continuation)
    }

    private func start(
        _ streamID: String, _ connection: String, _ terminal: TerminalID, _ body: @escaping @MainActor () async -> Void
    ) {
        let key = Self.key(connection, streamID)
        endStream(key)
        streams[key] = (connection, terminal, Task { await body() })
    }

    private func endStream(_ key: String) {
        streams.removeValue(forKey: key)?.task.cancel()
        hookWatchers.removeValue(forKey: key)?.queue.finish()
    }

    /// Controller ayrıldı.
    func drop(where matches: (String) -> Bool) {
        for (key, stream) in streams where matches(stream.connection) { endStream(key) }
    }

    func stop() {
        for key in streams.keys { endStream(key) }
        recentHooks = [:]
        cursors = [:]
        cursorOrder = []
    }

    func terminalExited(_ id: TerminalID) {
        for (key, stream) in streams where stream.terminal == id { endStream(key) }
        recentHooks[id] = nil
    }

    var streamCount: Int { streams.count }

    // MARK: - Hook'lar

    /// Bekleyen izin / soru kartı, terminal açıldıktan sonra bağlanan controller'da da
    /// görünsün: son turun olayları tutulur.
    func note(_ event: AgentHookEvent) {
        let id = event.terminalID
        if event.isLead, [.userPromptSubmit, .sessionStart, .sessionEnd].contains(event.kind) { recentHooks[id] = [] }
        recentHooks[id] = ((recentHooks[id] ?? []) + [event]).suffix(Self.replayLimit)
        for watcher in hookWatchers.values where watcher.terminal == id {
            watcher.queue.yield(.hook(event, isReplay: false))
        }
    }

    /// Claude'da Esc hiçbir hook doğurmaz; controller'ın kuyruğu turun kesildiğini buradan öğrenir.
    func noteInterrupt(_ id: TerminalID) {
        for watcher in hookWatchers.values where watcher.terminal == id { watcher.queue.yield(.interrupted) }
    }

    // MARK: - Yardımcılar

    private func meta(_ raw: String?) -> TerminalMeta? {
        raw.flatMap(UUID.init(uuidString:)).flatMap { id in terminal.terminals.first { $0.id.raw == id } }
    }

    private func remember(_ cursor: TerminalChatTranscriptCursor?, of reference: TerminalChatTranscriptReference) -> UInt64 {
        // 0: kaynak kalınan yer bildirmedi.
        guard let cursor else { return 0 }
        let token = UInt64.random(in: 1...(1 << 52))
        cursors[token] = (reference, cursor)
        cursorOrder.append(token)
        if cursorOrder.count > Self.cursorLimit { cursors[cursorOrder.removeFirst()] = nil }
        return token
    }

    private func push(_ push: RemoteChatPush, on streamID: String, _ send: Send) async {
        await sendParts(push, commandID: Self.streamPrefix + streamID, send)
    }

    private func respond(_ reply: RemoteChatReply, to commandID: String, _ send: Send) async {
        await sendParts(reply, commandID: commandID, send)
    }

    /// Büyük bir sohbetin JSON'u ve sıkıştırması main'i tutmaz.
    private func sendParts<Body: Encodable & Sendable>(_ body: Body, commandID: String, _ send: Send) async {
        let parts = await Task.detached(priority: .userInitiated) { try? RemoteChatFrames.parts(body) }.value
        guard let parts else {
            await send(.failure(commandID, RemoteChatError.failed))
            return
        }
        for part in parts where !Task.isCancelled {
            await send(RemoteChatFrame(commandID: commandID, data: part))
        }
    }

    private static func key(_ connection: String, _ streamID: String) -> String { connection + "|" + streamID }
}

/// Hedefli `command_result`'ın gövdesi.
struct RemoteChatFrame: Sendable {
    let commandID: String
    var error: String?
    var data: [String: String]?

    static func failure(_ commandID: String, _ error: String) -> Self {
        RemoteChatFrame(commandID: commandID, error: error)
    }

    var payload: [String: Any] {
        var payload: [String: Any] = ["commandId": commandID, "ok": error == nil]
        if let error { payload["error"] = error }
        if let data { payload["data"] = data }
        return payload
    }
}

/// Controller'ın mesaja eklediği dosyalar: ajan onları bu Mac'in diskinden okur.
@MainActor
final class RemoteChatUploads {
    enum Failure: Error {
        case tooLarge, badName, unknownUpload

        var code: String { self == .tooLarge ? RemoteChatError.tooLarge : RemoteChatError.badRequest }
    }

    static let byteLimit = 25 * 1024 * 1024
    static let retention: TimeInterval = 24 * 60 * 60

    private let directory: URL
    private var pending: [String: (file: URL, size: Int)] = [:]

    init(directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-remote-files", isDirectory: true)) {
        self.directory = directory
    }

    /// Son parçada dosyanın yolu döner.
    func append(_ chunk: Data, name: String, uploadID: String, isLast: Bool) throws -> String? {
        let manager = FileManager.default
        let entry: (file: URL, size: Int)
        if let known = pending[uploadID] {
            entry = known
        } else {
            let safe = (name as NSString).lastPathComponent
            guard !safe.isEmpty, !safe.hasPrefix("."), safe != "/", safe.utf8.count <= 200 else { throw Failure.badName }
            prune()
            let folder = directory.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            entry = (folder.appendingPathComponent(safe), 0)
            try Data().write(to: entry.file)
        }
        guard entry.size + chunk.count <= Self.byteLimit else {
            pending[uploadID] = nil
            try? manager.removeItem(at: entry.file.deletingLastPathComponent())
            throw Failure.tooLarge
        }
        let handle = try FileHandle(forWritingTo: entry.file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: chunk)
        pending[uploadID] = isLast ? nil : (entry.file, entry.size + chunk.count)
        return isLast ? entry.file.path : nil
    }

    private func prune(now: Date = Date()) {
        let manager = FileManager.default
        for folder in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(modified) > Self.retention else { continue }
            try? manager.removeItem(at: folder)
        }
    }
}
