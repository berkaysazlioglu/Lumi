import Foundation
import LumiKit

/// Remote chat'in composition root'tan gelen parçaları (karar 215).
@MainActor
public struct RemoteChatEnvironment {
    let service: any RemoteChatServicing
    let mirrors: any RemoteTerminalMirrorMaking
    let images: any TerminalChatImageServicing
    let toasts: ToastStore
    let cacheDirectory: URL

    public init(
        service: any RemoteChatServicing, mirrors: any RemoteTerminalMirrorMaking,
        images: any TerminalChatImageServicing, toasts: ToastStore, cacheDirectory: URL
    ) {
        self.service = service
        self.mirrors = mirrors
        self.images = images
        self.toasts = toasts
        self.cacheDirectory = cacheDirectory
    }
}

/// Bir hub'ın chat'leri (karar 215): yerel chat'in store'u ve görünümü, hub'daki
/// terminallerin üstünde. Transkript, hook ve dosyalar hub'dan istenir; ekran, hub'ın
/// ham terminal akışıyla beslenen görünmez bir aynadan okunur.
@MainActor
public final class RemoteHubChat {
    public let terminals: TerminalListStore
    public let chat: TerminalChatStore

    private static let readyTimeout = 50
    private static let readyPoll: Duration = .milliseconds(100)
    private static let retryDelay: Duration = .seconds(2)
    private static let uploadChunk = 450 * 1024
    private static let sideQuestionTimeout: Duration = .seconds(300)
    /// Hub yazımın hükmünü hemen bildirir (ekrana bakar, yazar ya da reddeder);
    /// bu sürede gelmeyen cevap beklenmez.
    private static let writeTimeout: Duration = .seconds(3)

    private let hubId: String
    private let link: Link
    private let service: RemoteHubTerminalService
    private let images: RemoteChatImages
    /// Şu an ekranda olan terminal; ötekiler yalnız kuyrukları doluyken canlı kalır.
    private var shown: TerminalID?

    /// Store'ların kapanışlarla paylaştığı, kendisi store tutmayan yarı.
    @MainActor
    private final class Link: TerminalScreenReading, RemoteWriteConfirming {
        let hubId: String
        let service: any RemoteChatServicing
        let pacing = RemotePacing()
        var mirrors: [TerminalID: (mirror: any RemoteTerminalMirroring, tasks: [Task<Void, Never>])] = [:]
        var ready: Set<TerminalID> = []
        var provider: (TerminalID) -> AgentProvider? = { _ in nil }
        /// Terminal başına yazım sırası; hükümler buradan sorulur.
        var writes: [TerminalID: RemoteWriteLane] = [:]
        /// Hub'ın yazım hükümleri bekleniyor mu. Biri süresinde gelmezse o akışın
        /// kalanı beklemez: yazımlar eskisi gibi cevapsız gider, sonuç ekrandan
        /// okunur. Tek bir yavaş cevap reddin haberini bütün oturumdan götürmesin
        /// diye sıradaki akış yeniden sorar (`isAgentInForeground`).
        var answersWrites = true

        init(hubId: String, service: any RemoteChatServicing) {
            self.hubId = hubId
            self.service = service
        }

        func request(_ id: TerminalID, _ request: RemoteChatRequest, timeout: Duration = .seconds(20)) async throws -> RemoteChatReply {
            try await service.chatRequest(hubId: hubId, sessionId: id.description, request, timeout: timeout)
        }

        func ask(_ raw: String?, _ request: RemoteChatRequest) async -> RemoteChatReply? {
            guard let id = raw.flatMap(UUID.init(uuidString:)) else { return nil }
            return try? await self.request(TerminalID(raw: id), request)
        }

        func screenLines(_ id: TerminalID) -> [String] { screen(id).lines }

        func screen(_ id: TerminalID) -> TerminalScreen {
            guard ready.contains(id), let mirror = mirrors[id]?.mirror else { return TerminalScreen(lines: []) }
            return mirror.screen
        }

        /// Yazımı sıraya koyar. Ayna hazır değilken (bağlantı koptu, ilk görüntü
        /// gelmedi) ekran görülmüyordur; hub da reddederdi — yazım yola çıkmaz.
        func write(_ id: TerminalID, _ text: String) throws {
            guard ready.contains(id), mirrors[id] != nil else { throw RemoteControllerError.notConnected }
            let seen = TerminalScreenGuard.read(screen(id), provider: provider(id))
            lane(for: id).write(.init(text: text, expecting: seen))
        }

        func settleWrites(to id: TerminalID) async -> RemoteWriteVerdict {
            await writes[id]?.settle() ?? .idle
        }

        private func lane(for id: TerminalID) -> RemoteWriteLane {
            if let lane = writes[id] { return lane }
            let lane = RemoteWriteLane { [weak self] write in
                await self?.send(write, to: id) ?? .refused(RemoteWriteVerdict.notConnected)
            }
            writes[id] = lane
            return lane
        }

        /// Hub `write` isteğine `command_result` ile cevap verir: tamam ya da
        /// `screen_changed`. Cevap vermeyen hub'da eski yola (cevapsız yazım) dönülür.
        ///
        /// "Hiçbir şey gitmedi" yalnız istek yola ÇIKMADAN biliniyorsa söylenir. İstek
        /// yoldayken kopan bağlantıda hub yazmış olabilir: ret sayılsaydı kullanıcı
        /// aynı mesajı ikinci kez gönderirdi.
        private func send(_ write: RemoteWriteLane.Write, to id: TerminalID) async -> RemoteWriteVerdict {
            // Sırada beklerken bağlantı koptu.
            guard ready.contains(id) else { return .refused(RemoteWriteVerdict.notConnected) }
            guard answersWrites else {
                do {
                    try service.chatWrite(hubId: hubId, sessionId: id.description, text: write.text, expecting: write.expecting)
                    return .unanswered
                } catch {
                    return .refused(RemoteWriteVerdict.notConnected)
                }
            }
            do {
                let request = RemoteChatRequest.write(text: write.text, expecting: write.expecting)
                _ = try await self.request(id, request, timeout: RemoteHubChat.writeTimeout)
                return .written
            } catch RemoteControllerError.timedOut {
                answersWrites = false
                return .unanswered
            } catch RemoteControllerError.failed(let reason) {
                return .refused(reason)
            } catch {
                return .unanswered
            }
        }

        func forgetWrites(to id: TerminalID) {
            writes.removeValue(forKey: id)?.cancel()
        }

        /// Ekran gelmeden yazım başlamaz; aynı istek gecikmeyi de ölçer. Her akış
        /// bununla başlar: hub süresinde cevap verebiliyorsa hükümleri yeniden beklenir.
        func isAgentInForeground(_ id: TerminalID, _ provider: AgentProvider) async -> Bool? {
            for _ in 0..<RemoteHubChat.readyTimeout where !ready.contains(id) {
                try? await Task.sleep(for: RemoteHubChat.readyPoll)
            }
            let start = ContinuousClock.now
            guard case .flag(let isRunning)? = try? await request(id, .isAgentInForeground(provider)) else { return nil }
            let roundTrip = ContinuousClock.now - start
            pacing.note(roundTrip)
            if roundTrip < RemoteHubChat.writeTimeout { answersWrites = true }
            return isRunning
        }
    }

    init(hubId: String, environment: RemoteChatEnvironment, preferences: TerminalChatPreferences, close: @escaping (TerminalID) -> Void) {
        self.hubId = hubId
        let link = Link(hubId: hubId, service: environment.service)
        self.link = link
        service = RemoteHubTerminalService(
            write: { try link.write($0, $1) },
            isAgentInForeground: { await link.isAgentInForeground($0, $1) },
            kill: close)
        let terminals = TerminalListStore(service: service, toasts: environment.toasts)
        self.terminals = terminals
        let images = RemoteChatImages(
            directory: environment.cacheDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true),
            local: environment.images
        ) { [weak terminals] image in
            guard let id = terminals?.terminals.first?.id,
                  case .image(let data?, let ext)? = try? await link.request(id, .image(image), timeout: .seconds(60)) else { return nil }
            return (data, ext)
        }
        self.images = images
        chat = TerminalChatStore(
            source: RemoteTranscriptSource { [weak terminals] reference, token in
                guard let id = terminals?.terminals.first(where: { $0.chatSessionID == reference.sessionID })?.id else {
                    return AsyncStream { $0.finish() }
                }
                return link.service.chatStream(hubId: hubId, sessionId: id.description) {
                    .follow(streamID: $0, sessionID: reference.sessionID, subagentID: reference.subagentID,
                            transcriptPath: reference.transcriptPath, resumeToken: token)
                }
            },
            terminals: terminals,
            images: images,
            scheduler: link.pacing,
            screens: link,
            sideQuestions: RemoteSideQuestions { [weak terminals] request in
                guard let id = terminals?.terminals.first(where: { $0.claudeSessionID == request.sessionID })?.id,
                      case .text(let answer) = try await link.request(id, .sideQuestion(request), timeout: Self.sideQuestionTimeout)
                else { throw RemoteControllerError.notConnected }
                return answer
            },
            files: TerminalChatFileIndex(isSearchable: { _ in true }, tree: { [weak terminals] path in
                guard let id = terminals?.terminals.first(where: { $0.repoPath == path })?.id,
                      case .files(let nodes)? = try? await link.request(id, .files) else { return [] }
                return nodes
            }),
            codexCatalog: RemoteCodexCatalog { await link.ask($0, $1) },
            submitKeys: RemoteSubmitKey { await link.ask($0, $1) },
            uploadAttachment: { id, path in try await Self.upload(path, to: id, link: link, images: images) }
        )
        chat.applyPreferences(preferences)
        link.provider = { [weak terminals] in terminals?.meta(for: $0)?.chatProvider }
        terminals.onEvent = { [weak self] event in
            self?.chat.terminalChanged(event)
            self?.releaseIdle()
        }
    }

    // MARK: - Hub'ın anlık görüntüsü

    /// Hub'ın listesini yerel terminal olaylarına çevirir; olaylar aynı turda işlenir.
    func sync(_ snapshot: RemoteHubSnapshot) {
        let alive = Set(snapshot.sessions.map(\.id))
        for meta in service.terminals where !alive.contains(meta.id.description) {
            service.terminals.removeAll { $0.id == meta.id }
            release(meta.id)
            link.forgetWrites(to: meta.id)
            // Hub'daki kapanış burada hata değildir.
            terminals.apply(.exited(meta.id, code: 0))
        }
        for session in snapshot.sessions {
            guard let raw = UUID(uuidString: session.id) else { continue }
            let id = TerminalID(raw: raw)
            guard let index = service.terminals.firstIndex(where: { $0.id == id }) else {
                guard let descriptor = session.chat else { continue }
                let meta = Self.meta(id, session, descriptor)
                service.terminals.append(meta)
                terminals.apply(.spawned(meta))
                chat.openAtBirth(meta)
                if session.awaitingDecision { terminals.apply(.awaitingDecisionChanged(id, true)) }
                continue
            }
            update(index, to: session)
        }
    }

    private func update(_ index: Int, to session: RemoteSessionInfo) {
        let old = service.terminals[index]
        let id = old.id
        var new = old
        new.status = TerminalStatus(rawValue: session.status) ?? .idle
        new.oscTitle = session.title
        new.provider = session.provider
        let provider = session.chat?.provider
        if provider != .codex { new.claudeSessionID = session.chat?.sessionID }
        new.isClaudeSessionAdopted = Self.isAdopted(session.chat)
        if provider == .codex { new.codexSessionID = session.chat?.sessionID ?? old.codexSessionID }
        service.terminals[index] = new
        if new.provider != old.provider { terminals.apply(.providerChanged(id, new.provider)) }
        if new.claudeSessionID != old.claudeSessionID { terminals.apply(.claudeSessionIDChanged(id, new.claudeSessionID)) }
        if let thread = new.codexSessionID, thread != old.codexSessionID { terminals.apply(.codexSessionIDChanged(id, thread)) }
        if let title = new.oscTitle, title != old.oscTitle { terminals.apply(.titleChanged(id, title)) }
        if session.awaitingDecision != terminals.isAwaitingDecision(id) {
            terminals.apply(.awaitingDecisionChanged(id, session.awaitingDecision))
        }
        if new.status != old.status { terminals.apply(.statusChanged(id, new.status)) }
    }

    /// Hub bunu ayrıca söylemez ama tanım yeter: kimlik, claude'u doğrudan açmayan bir
    /// terminalde yalnız hook'tan öğrenilir (karar 140); sarmalanmış launch (DeepSeek)
    /// hiç öğrenmez. Taşınmadığında model ve effort seçici çizilmiyordu.
    private static func isAdopted(_ chat: RemoteChatDescriptor?) -> Bool {
        guard let chat else { return false }
        return chat.provider == .claude && chat.sessionID != nil && !chat.launchedClaudeDirectly
    }

    /// `codexHome` / `claudeConfigDir` hub'ın dizinleridir ve buraya gelmez; yerlerinde
    /// terminalin kimliği durur (`RemoteCodexCatalog`, `RemoteSubmitKey`).
    private static func meta(_ id: TerminalID, _ session: RemoteSessionInfo, _ chat: RemoteChatDescriptor) -> TerminalMeta {
        TerminalMeta(
            id: id, name: chat.name, repoPath: chat.repoPath, createdAt: chat.createdAt, oscTitle: session.title,
            status: TerminalStatus(rawValue: session.status) ?? .idle,
            claudeSessionID: chat.provider == .claude ? chat.sessionID : nil,
            isClaudeSessionAdopted: isAdopted(chat),
            codexSessionID: chat.provider == .codex ? chat.sessionID : nil,
            codexHome: id.description, claudeConfigDir: id.description,
            launchedClaudeDirectly: chat.launchedClaudeDirectly, provider: session.provider)
    }

    // MARK: - Canlılık

    /// Remote route'unda bu terminal gösteriliyor; `nil` = hiçbiri.
    public func show(_ id: TerminalID?) {
        shown = id
        if let id {
            keepLive(id)
            if terminals.activeTerminalID != id { terminals.focus(id) }
        }
        releaseIdle()
    }

    /// Bu terminalin paneli gitti: yalnız HÂLÂ gösterilen oysa bırakılır. Aynı
    /// hub'da A'dan B'ye geçerken eski panelin `onDisappear`'ı yeni panelin
    /// `show(B)`'sinden SONRA koşabilir; koşulsuz bırakma B'nin aynasını ve hook
    /// akışını düşürüyor, B'nin chat'i ekransız ve izin kartsız kalıyordu.
    public func hide(_ id: TerminalID) {
        guard shown == id else { return }
        show(nil)
    }

    /// Bekleyen mesajı olan terminal ekranda olmasa da izlenir: sırası gelince gider.
    private func releaseIdle() {
        for id in link.mirrors.keys where id != shown {
            let composer = chat.composers[id]
            guard composer?.queue.isEmpty != false, composer?.isSending != true, composer?.isAnswering != true else { continue }
            release(id)
        }
    }

    private func keepLive(_ id: TerminalID) {
        guard link.mirrors[id] == nil, let output = mirrorOutput?(id) else { return }
        let mirror = makeMirror()
        let screen = Task { [weak link] in
            for await chunk in output {
                mirror.apply(chunk)
                if chunk.isSnapshot { link?.ready.insert(id) }
            }
        }
        let hooks = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let stream = self.link.service.chatStream(hubId: self.hubId, sessionId: id.description) { .watchHooks(streamID: $0) }
                for await push in stream { self.apply(push, to: id) }
                try? await Task.sleep(for: Self.retryDelay)
            }
        }
        link.mirrors[id] = (mirror, [screen, hooks])
    }

    private func apply(_ push: RemoteChatPush, to id: TerminalID) {
        switch push {
        case .hook(let event, let isReplay):
            chat.noteHook(event)
            // Geçmiş turun kesilmesi şimdiki kuyruğu durdurmasın.
            if !isReplay { chat.noteQueueHook(event) }
        case .interrupted:
            terminals.apply(.interruptInferred(id))
        case .transcript, .ended:
            break
        }
    }

    private func release(_ id: TerminalID) {
        guard let entry = link.mirrors.removeValue(forKey: id) else { return }
        for task in entry.tasks { task.cancel() }
        link.ready.remove(id)
        if link.writes[id]?.isIdle == true { link.forgetWrites(to: id) }
    }

    /// Aynanın fabrikası ve ham akışı `RemoteControllerStore`'dan gelir.
    var mirrorOutput: ((TerminalID) -> AsyncStream<RemoteTerminalChunk>)?
    var makeMirror: () -> any RemoteTerminalMirroring = { fatalError("RemoteControllerStore bağlar") }

    /// Bağlantı koptu: eski ekrana bakıp yazılmasın; yeni anlık görüntü gelince açılır.
    /// Yeni bağlantıda hub'ın yazım hükümleri yeniden beklenir.
    func linkLost() {
        link.ready = []
        link.answersWrites = true
    }

    func shutdown() {
        for id in link.mirrors.keys { release(id) }
        for id in link.writes.keys { link.forgetWrites(to: id) }
        for composer in chat.composers.values { composer.cancelTasks() }
        let images = images
        Task { await images.clear() }
    }

    // MARK: - Eylemler

    /// Konuşmanın kopyasıyla hub'da yeni terminal; kimliği döner.
    func fork(_ id: TerminalID) async throws -> String {
        guard case .text(let forked) = try await link.request(id, .fork) else { throw RemoteControllerError.failed("fork") }
        return forked
    }

    private static func upload(_ path: String, to id: TerminalID, link: Link, images: RemoteChatImages) async throws -> String {
        let file = URL(fileURLWithPath: path)
        let data = try await Task.detached { try Data(contentsOf: file, options: .mappedIfSafe) }.value
        let uploadID = UUID().uuidString
        var offset = 0
        while true {
            let end = min(data.count, offset + uploadChunk)
            let reply = try await link.request(id, .attach(
                uploadID: uploadID, name: file.lastPathComponent, chunk: Data(data[offset..<end]), isLast: end == data.count))
            offset = end
            guard offset == data.count else { continue }
            guard case .text(let remote) = reply else { throw RemoteControllerError.failed("attach") }
            await images.remember(file, for: remote)
            return remote
        }
    }
}
