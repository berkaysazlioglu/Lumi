import Foundation
import LumiKit

/// Tanı günlüğü — telefon↔Mac boru hattının hangi sınırda koptuğunu göstermek
/// için. Kalıcı DiagLog'a her zaman yazar (boyut-tavanlı, ~/.lumi/logs/mac.log);
/// `LUMI_REMOTE_DEBUG` set ise ek olarak stderr'e de düşer. Davranışa etkisi yok.
let remoteDebugEnabled = ProcessInfo.processInfo.environment["LUMI_REMOTE_DEBUG"] != nil
func rlog(_ message: @autoclosure () -> String) {
    let text = message()
    DiagLog.shared.log("remote", text)
    if remoteDebugEnabled {
        FileHandle.standardError.write(Data("[LUMI-REMOTE] \(text)\n".utf8))
    }
}

/// LumiRemote orkestratörü (spec §4.2): config'i okur, relay bağlantısını
/// yönetir ve telefon komutlarını uygular. Servis→store sınırı: EventBroadcaster.
///
/// NOT: Terminal-piping internals (transcript watching, snapshot building) Task 5'te
/// tamamen yeniden yazılacak. Bu scaffold yalnız config/connection lifecycle'ı sağlar.
@MainActor
public final class RemoteService: RemoteServicing {
    public private(set) var state: RemoteConnectionState = .disconnected
    /// Hub kanalının durumu (docs/design/08).
    public private(set) var hubState: RemoteConnectionState = .disconnected
    /// Bu Mac hub iken ona bağlı controller'lar.
    public private(set) var hubControllers: [RemoteHubController] = []
    /// Keychain'de hub şifresi var mı (hub olarak paylaşmanın ön koşulu).
    public internal(set) var hasHubPassword = false
    public private(set) var currentConfig: RemoteConfig = .defaults
    /// Sunucunun kalıcı reddi (karar 146); kanal yeniden kurulunca ya da bağlanınca temizlenir.
    public private(set) var serverIssue: RemoteServerIssue?
    /// `serverIssue` geçici bir engelse (4006, karar 147) onu bildiren kanal; o kanal
    /// yeniden bağlanınca engel kalkar.
    private var blockedChannel: RemoteChannel?

    let configService: RemoteConfigService
    private let appConfig: any ConfigServicing
    private let terminal: any TerminalServicing
    private let repos: any RepoServicing
    private let connection: any RelayConnecting
    /// Mac'ten Mac'e kanalı (docs/design/08) — telefon kanalından ayrı ikinci relay bağlantısı.
    private let hubConnection: any RelayConnecting
    /// Yerel ağ dinleyicisi (karar 216) — aynı hub protokolünü sunucusuz konuşur.
    private let directConnection: any RelayConnecting
    private var directInboundTask: Task<Void, Never>?
    private var directActive = false
    public private(set) var directStatus = RemoteDirectStatus()
    /// Hub şifresi + `hubKey`; `nil` ise (Keychain enjekte edilmedi) hub kanalı hiç açılmaz.
    let hubSecrets: RemoteHubSecrets?
    private var hubInboundTask: Task<Void, Never>?
    private var mobileActive = false
    private(set) var hubActive = false
    /// Kim hangi terminali hangi modda izliyor — bir izleyicinin çıkışı diğerini kesmez.
    private var subscribers = RemoteSubscribers()
    var attemptLimiter = HubAttemptLimiter()
    private let commandHandler: RemoteCommandHandler
    private let broadcaster = EventBroadcaster<RemoteEvent>()
    private let chatSource: any ChatTranscriptSourcing
    /// Faz 2: Chat oturumu servisi (journal köprüsü için).
    private let chatSessions: any ChatSessionServicing
    /// Controller'daki tam chat (karar 215); yoksa controller sade chat'e düşer.
    private let chatHost: RemoteChatHost?
    private let chatImages: RemoteChatImages
    /// Session başına chat tail task'ı (mode=chat aboneliği).
    private var chatSubscriptions: [TerminalID: Task<Void, Never>] = [:]
    /// Chat köprüsü diff durumu — oturum başına son yayınlanan mesaj id'leri ve akış bilgisi.
    private var chatBridgeState: [String: ChatBridgeState] = [:]
    /// Chat oturumu → köprü task (TerminalID olmayan sessionId keyi).
    private var chatBridgeTasks: [String: Task<Void, Never>] = [:]
    /// Mode=chat subscribe olan terminal ID'leri (hook-tabanlı turn-status guard'ı için).
    private var chatModeTerminals: Set<TerminalID> = []

    /// Faz 2: hook olay akışı + session başına turn-status reducer'ları.
    /// FACTORY olmak zorunda: AsyncStream tek geçişlidir — init'te sabit stream
    /// saklanırsa stop()→start() döngüsünde ikinci start ölü stream dinler ve
    /// hook olayları (turn-status + prompt kartları) o process'te sonsuza dek
    /// kesilir (2026-09-17 cihaz teşhisi). Her start() taze stream alır
    /// (terminal.events() ile aynı desen).
    private let hookEvents: () -> AsyncStream<AgentHookEvent>
    let turnClock: @Sendable () -> Date
    private var turnReducers: [TerminalID: TurnStatusReducer] = [:]
    /// Faz 3: session başına etkileşimli prompt journal'ı.
    private var promptJournals: [TerminalID: PromptJournal] = [:]
    /// Faz 3.1: soru cevabı keystroke'larını 1000ms aralıkla yazan iptal-edilebilir task'lar.
    private let keystrokeScheduler: any KeystrokeScheduling
    /// Bileşen B2: dış oturumlar için transcript bul (Task 3).
    private let transcriptLocator: any TranscriptLocating
    /// Locator'ın harici oturum transcript'ini yeniden arama aralığı (10 deneme).
    private let locatorRetryDelay: Duration
    private var promptWriteTasks: [TerminalID: Task<Void, Never>] = [:]
    private var promptSeq = 0
    private var hookTask: Task<Void, Never>?
    private var configTask: Task<Void, Never>?

    private var inboundTask: Task<Void, Never>?
    private var terminalTask: Task<Void, Never>?
    private(set) var running = false
    private var epoch = 0

    /// Aktif abonelikler: session başına canlı-çıktı stream task'ı.
    private var subscriptions: [TerminalID: Task<Void, Never>] = [:]
    /// Session başına monoton `seq` sayacı (scrollback=0, ilk data=1, …).
    private var seqCounters: [TerminalID: Int] = [:]
    /// "Yazan kazanır" (karar 143 ek): ızgarasını terminale uygulatan controller bağlantısı.
    /// Ayrıldığında ya da aynayı kapattığında terminal yerel boyutuna döner.
    private var gridOwners: [TerminalID: String] = [:]
    /// Set edilen modellerin son-bilinen değeri (sessions meta'sı için).
    private var modelCache: [TerminalID: String] = [:]
    /// Karar 105: "karar bekliyor" (izin/soru promptu) olan terminaller — `sessions`'a yansır.
    private var awaitingDecision: Set<TerminalID> = []
    /// Son kota raporu (karar 128) — değişince yayınlanır; Mac relay'e yeniden
    /// bağlanınca (`welcome`) tekrar gider. Telefonun bağlanması relay cache'inden beslenir.
    private var lastUsage: RemoteUsageReport?
    /// Son yayının içeriği: `fetchedAt` her tazelemede değiştiği için raporun
    /// kendisi değil gönderilen payload karşılaştırılır.
    private var lastUsagePayload: Data?

    public init(
        paths: LumiPaths,
        terminal: any TerminalServicing,
        repos: any RepoServicing,
        connection: (any RelayConnecting)? = nil,
        hubConnection: (any RelayConnecting)? = nil,
        directConnection: (any RelayConnecting)? = nil,
        hubSecrets: RemoteHubSecrets? = nil,
        chatSource: any ChatTranscriptSourcing,
        trust: any ClaudeWorkspaceTrusting = NoopClaudeWorkspaceTrust(),
        hookEvents: @escaping () -> AsyncStream<AgentHookEvent> = { AsyncStream { _ in } },
        turnClock: @escaping @Sendable () -> Date = { Date() },
        keystrokeScheduler: any KeystrokeScheduling = LiveKeystrokeScheduler(),
        transcriptLocator: any TranscriptLocating = NoopTranscriptLocating(),
        locatorRetryDelay: Duration = .milliseconds(500),
        chatSessions: any ChatSessionServicing = NoopChatSessionService(),
        workspaces: any WorkspaceServicing = NoopWorkspaceServicing(),
        config: any ConfigServicing,
        chatHost: RemoteChatHost.Services? = nil,
        onBackgroundSpawn: @escaping @MainActor (TerminalID) -> Void = { _ in }
    ) {
        self.configService = RemoteConfigService(paths: paths)
        self.appConfig = config
        self.terminal = terminal
        self.repos = repos
        self.connection = connection ?? RelayConnection()
        self.hubConnection = hubConnection ?? RelayConnection()
        self.directConnection = directConnection ?? DirectHubListener()
        self.hubSecrets = hubSecrets
        self.commandHandler = RemoteCommandHandler(
            terminal: terminal, trust: trust, chatSessions: chatSessions,
            repos: repos, workspaces: workspaces, config: config, onBackgroundSpawn: onBackgroundSpawn)
        self.chatSource = chatSource
        self.hookEvents = hookEvents
        self.turnClock = turnClock
        self.keystrokeScheduler = keystrokeScheduler
        self.transcriptLocator = transcriptLocator
        self.locatorRetryDelay = locatorRetryDelay
        self.chatSessions = chatSessions
        self.chatImages = RemoteChatImages(
            terminal: terminal, chatSource: chatSource, locator: transcriptLocator,
            scheduler: keystrokeScheduler, screens: chatHost?.screens)
        self.chatHost = chatHost.map {
            RemoteChatHost(terminal: terminal, services: $0, onBackgroundSpawn: onBackgroundSpawn)
        }
    }

    public func events() -> AsyncStream<RemoteEvent> { broadcaster.stream() }

    public func start() async {
        let previous = currentConfig
        currentConfig = await configService.ensureToken()
        if currentConfig != previous { broadcaster.send(.configChanged(currentConfig)) }
        guard !running else { return }
        let hubHello = await hubHelloIfReady()
        let directHello = await directHelloIfReady()
        guard !running else { return }
        let endpoint = currentConfig.endpoint
        let mobileOn = currentConfig.enabled && endpoint != nil
        guard mobileOn || hubHello != nil || directHello != nil else { return }
        blockedChannel = nil
        setServerIssue(nil)
        running = true
        epoch &+= 1
        let myEpoch = epoch

        if mobileOn {
            let inboundStream = await connection.inbound()
            guard myEpoch == epoch else { return }
            inboundTask = Task { [weak self] in
                for await inbound in inboundStream {
                    await self?.handleInbound(inbound, channel: .mobile)
                }
            }
        }
        if hubHello != nil {
            let hubStream = await hubConnection.inbound()
            guard myEpoch == epoch else { return }
            hubInboundTask = Task { [weak self] in
                for await inbound in hubStream {
                    await self?.handleInbound(inbound, channel: .hub)
                }
            }
        }
        if directHello != nil {
            let directStream = await directConnection.inbound()
            guard myEpoch == epoch else { return }
            directInboundTask = Task { [weak self] in
                for await inbound in directStream {
                    await self?.handleInbound(inbound, channel: .direct)
                }
            }
        }
        let terminalStream = terminal.events()
        terminalTask = Task { [weak self] in
            for await event in terminalStream {
                await self?.handleTerminalEvent(event)
            }
        }
        let hookStream = hookEvents()
        hookTask = Task { [weak self] in
            rlog("hook stream dinleme BAŞLADI")
            for await event in hookStream {
                await self?.handleHookEvent(event)
            }
            rlog("hook stream dinleme BİTTİ (iptal/finish)")
        }
        let configStream = appConfig.events()
        configTask = Task { [weak self] in
            for await event in configStream {
                if case .configChanged(let old, let new) = event,
                   Self.projectsInputsChanged(old, new) {
                    await self?.sendProjects()
                }
            }
        }
        if mobileOn, let endpoint {
            mobileActive = true
            await connection.start(endpoint: endpoint, hello: ["role": "mac", "token": currentConfig.token])
            guard myEpoch == epoch else { return }
            setState(.connecting)
        }
        if let hubHello, let endpoint {
            hubActive = true
            nonisolated(unsafe) let hello = hubHello
            await hubConnection.start(endpoint: endpoint, hello: hello)
            guard myEpoch == epoch else { return }
            setHubState(.connecting)
        }
        if let directHello {
            directActive = true
            nonisolated(unsafe) let hello = directHello
            await directConnection.start(
                endpoint: DirectHubListener.endpoint(port: currentConfig.directPort), hello: hello)
        }
    }

    public func stop() {
        Task { await self.shutdown() }
    }

    /// Kota göstergelerinin yeni hâli (karar 128). Aynı rapor tekrar yayınlanmaz.
    public func publishUsage(_ report: RemoteUsageReport) async {
        let encoded = try? JSONSerialization.data(withJSONObject: report.payload(), options: .sortedKeys)
        guard encoded == nil || encoded != lastUsagePayload else { return }
        lastUsage = report
        lastUsagePayload = encoded
        await sendUsage()
    }

    private func sendUsage() async {
        guard running, let lastUsage else { return }
        await broadcast(type: "usage", payload: lastUsage.payload())
    }

    /// `projects` anlık görüntüsünü değiştiren config alanları: ağaç (favoriler,
    /// workspace'ler), görünüm (karar 120), serbest konum kökleri ve terminal fontu.
    static func projectsInputsChanged(_ old: AppConfig, _ new: AppConfig) -> Bool {
        old.sidebarProjectPaths != new.sidebarProjectPaths
            || old.workspaces != new.workspaces
            || old.projectAppearance != new.projectAppearance
            || old.projectsRoot != new.projectsRoot
            || old.additionalPaths != new.additionalPaths
            || old.terminalFontFamily != new.terminalFontFamily
    }

    private func shutdown() async {
        epoch &+= 1
        running = false
        inboundTask?.cancel(); inboundTask = nil
        terminalTask?.cancel(); terminalTask = nil
        for task in subscriptions.values { task.cancel() }
        subscriptions.removeAll()
        for id in gridOwners.keys { terminal.clearRemoteGrid(id) }
        gridOwners.removeAll()
        for task in chatSubscriptions.values { task.cancel() }
        chatSubscriptions.removeAll()
        for task in chatBridgeTasks.values { task.cancel() }
        chatBridgeTasks.removeAll()
        chatBridgeState.removeAll()
        chatModeTerminals.removeAll()
        hookTask?.cancel(); hookTask = nil
        configTask?.cancel(); configTask = nil
        turnReducers.removeAll()
        promptJournals.removeAll()
        for t in promptWriteTasks.values { t.cancel() }
        promptWriteTasks.removeAll()
        seqCounters.removeAll()
        awaitingDecision.removeAll()
        subscribers.removeAll()
        chatHost?.stop()
        hubInboundTask?.cancel(); hubInboundTask = nil
        directInboundTask?.cancel(); directInboundTask = nil
        let wasMobile = mobileActive, wasHub = hubActive, wasDirect = directActive
        mobileActive = false
        hubActive = false
        directActive = false
        if wasMobile { await connection.stop() }
        if wasHub { await hubConnection.stop() }
        if wasDirect { await directConnection.stop() }
        setDirectStatus(RemoteDirectStatus())
        setState(.disconnected)
        setHubState(.disconnected)
        setHubControllers([])
    }

    public func updateConfig(_ mutate: @Sendable (inout RemoteConfig) -> Void) async {
        let (old, config) = await configService.update(mutate)
        currentConfig = config
        guard old != config else { return }
        broadcaster.send(.configChanged(config))
        // Yalnız hub adı değiştiyse bağlantılar kopmaz — relay'e bildirilir (docs/design/08).
        // Adresle eklenen hub'lar controller tarafınındır; bu Mac'in kanallarını etkilemez.
        var renamedOnly = old
        renamedOnly.directHubs = config.directHubs
        if renamedOnly == config { return }
        renamedOnly.hubName = config.hubName
        let channels = activeControllerChannels
        if renamedOnly == config, !channels.isEmpty {
            for channel in channels {
                await send(type: "hub_update", payload: ["name": effectiveHubName], on: channel)
            }
            return
        }
        await restart()
    }

    /// Kanalları güncel config ve Keychain'e göre yeniden kurar.
    func restart() async {
        if running { await shutdown() }
        await start()
    }

    public func regenerateToken() async {
        await updateConfig { $0.token = generateToken() }
    }

    // MARK: - Inbound

    private func handleInbound(_ inbound: RelayInbound, channel: RemoteChannel) async {
        switch inbound {
        case .stateChanged(let newState):
            if newState == .connected, blockedChannel == channel {
                blockedChannel = nil
                setServerIssue(nil)
            }
            switch channel {
            case .mobile:
                setState(newState)
            case .hub:
                setHubState(newState)
                // Relay hub soketi düşünce controller'larını da kapatır; izleyicileri bırak.
                if newState == .disconnected { dropHubControllers(on: .hub) }
            case .direct:
                directStateChanged(newState)
                if newState == .disconnected { dropHubControllers(on: .direct) }
            }
        case .closed(let code, let reason):
            rlog("inbound[\(channel)] kanal kapandı code=\(code)")
            if channel == .direct { directListenFailed(reason: reason) }
        case .rejected(let issue):
            rlog("inbound[\(channel)] sunucu reddetti: \(issue.rawValue)")
            blockedChannel = nil
            setServerIssue(issue)
        case .blocked(let issue):
            rlog("inbound[\(channel)] sunucu bu ağı reddetti, yeniden denenecek: \(issue.rawValue)")
            guard serverIssue?.isPermanent != true else { return }
            blockedChannel = channel
            setServerIssue(issue)
        case .message(let type, let payload):
            let from = payload["from"] as? String
            rlog("inbound[\(channel)] message type=\(type) action=\(payload["action"] as? String ?? "-") session=\(payload["sessionId"] as? String ?? "-")")
            switch type {
            case "welcome":
                if channel.carriesControllers { dropHubControllers(on: channel) }
                await sendSessions()
                await sendRepos()
                await sendProjects()
                await sendUsage()
                // Yeni açılan dinleyicinin izleyicisi yoktur; öbür kanalların akışı bozulmaz.
                if channel != .direct { await resyncChatSubscriptions() }
            case "attach_request" where channel.carriesControllers:
                await handleAttachRequest(payload, on: channel)
            case "controller_left" where channel.carriesControllers:
                if let from { dropHubControllers(where: { $0 == from }) }
            case "subscribe":
                let mode: RemoteSubscribers.Mode = RemoteProtocol.decodeSubscribeMode(payload) == "chat" ? .chat : .terminal
                let subscriber = channel == .mobile ? RemoteSubscribers.phone : RemoteSubscribers.hubSubscriber(from, mode: mode)
                await handleSubscribe(payload, subscriber: subscriber)
            case "unsubscribe":
                handleUnsubscribe(payload, subscribers: Self.unsubscribers(payload, from: from, channel: channel))
            case "input":
                handleInput(payload, from: channel.carriesControllers ? from : nil)
            case "prompt_respond":
                handlePromptRespond(payload)
            case "chat_send":
                await handleChatSend(payload)
            case "command" where payload["action"] as? String == RemoteChatHost.action:
                // Yalnız hub kanalı (karar 215): telefon bu isteği gönderemez.
                guard channel != .mobile, let from, let chatHost else {
                    await reply(type: "command_result", payload: CommandResult.failure(
                        payload["commandId"] as? String, "unknown_action").payload, to: from, on: channel)
                    return
                }
                await chatHost.handle(payload, from: from) { [weak self] frame in
                    await self?.reply(type: "command_result", payload: frame.payload, to: from, on: channel)
                }
            case "command" where RemoteChatImages.Action(rawValue: payload["action"] as? String ?? "") != nil:
                await handleChatImages(payload, from: from, on: channel)
            case "command":
                let result = await commandHandler.handle(payload)
                let createdChatSession = result.sessionId != nil
                cacheModelIfSet(payload, ok: result.ok)
                await reply(type: "command_result", payload: result.payload, to: from, on: channel)
                // Chat oturumu yaratıldı → güncel listeyi yayınla ki telefon oturumu
                // kind:"chat" ile görsün (final review #1).
                if createdChatSession { await sendSessions() }
            default:
                break
            }
        }
    }

    /// Görsel okuması mesaj akışını bekletmez; yükleme ve gönderim sırayla işlenir.
    private func handleChatImages(_ payload: [String: Any], from: String?, on channel: RemoteChannel) async {
        guard let action = RemoteChatImages.Action(rawValue: payload["action"] as? String ?? "") else { return }
        guard action == .readImage else {
            let result = await chatImages.handle(action, payload)
            await reply(type: "command_result", payload: result.payload, to: from, on: channel)
            return
        }
        let request = ["commandId", "sessionId", "imageId"].reduce(into: [String: String]()) { $0[$1] = payload[$1] as? String }
        Task { [weak self] in
            guard let self else { return }
            let result = await self.chatImages.handle(action, request)
            await self.reply(type: "command_result", payload: result.payload, to: from, on: channel)
        }
    }

    // MARK: - Terminal olayları → sessions yeniden yayını

    private func handleTerminalEvent(_ event: TerminalEvent) async {
        switch event {
        case .spawned, .exited, .statusChanged:
            if case let .exited(id, _) = event {
                chatHost?.terminalExited(id)
                subscribers.remove(id)
                chatModeTerminals.remove(id)
                cancelSubscription(id)
                cancelChatSubscription(id)
                modelCache[id] = nil
                turnReducers[id] = nil
                promptJournals[id] = nil
                promptWriteTasks[id]?.cancel(); promptWriteTasks[id] = nil
                awaitingDecision.remove(id)
                gridOwners[id] = nil
            }
            await sendSessions()
            await sendProjects()
        case .interruptInferred(let id):
            // Karar 104: düz non-working status DEĞİL — art arda Stop→UserPromptSubmit
            // yarışında yeni turn'ü düşürürdü; yalnız gerçek kesme çıkarımı kapatır.
            chatHost?.noteInterrupt(id)
            await settleInterruptIfNeeded(id: id)
        case .claudeSessionIDChanged(let id, let sessionID):
            // Karar 140: `nil` = claude çıktı; izlenen transcript zaten bitti.
            if let sessionID { await retargetChat(id: id, sessionID: sessionID) }
            // Karar 215: controller'daki tam chat yeni konuşmanın kimliğini buradan öğrenir.
            await sendSessions()
        case .codexSessionIDChanged, .providerChanged:
            await sendSessions()
        case .awaitingDecisionChanged(let id, let awaiting):
            // Karar 105: telefon "karar bekliyor"u "bitti"den ayırır.
            let changed = awaiting ? awaitingDecision.insert(id).inserted : awaitingDecision.remove(id) != nil
            if changed { await sendSessions() }
        case .titleChanged, .bell, .claudeLaunchArgumentsChanged, .claudeAccountChanged,
             .writeFailed, .stalled,
             .viewFocused, .linkActivated:
            break
        }
    }

    /// Karar 94: `/clear` terminalde yeni bir konuşma (yeni transcript) açtı.
    /// Telefon bu terminalin chat'ini izliyorsa eski dosyanın tail'i kesilir,
    /// boş `chat` snapshot'ı telefondaki eski sohbeti siler ve köprü yeni
    /// kimliğin transcript'ine yeniden kurulur (dosya henüz yoksa boş bekler).
    private func retargetChat(id: TerminalID, sessionID: String) async {
        guard chatModeTerminals.contains(id), chatSubscriptions[id] != nil,
              let meta = terminal.terminals.first(where: { $0.id == id }) else { return }
        let raw = id.description
        rlog("chat retarget: /clear sonrası yeni oturum sid=\(sessionID.prefix(8)) terminal=\(raw.prefix(8))")
        cancelChatSubscription(id)
        await broadcast(type: "chat",
            payload: RemoteProtocol.chatPayload(sessionId: raw, messages: []))
        startTranscriptBridge(id: id, raw: raw, meta: meta)
    }

    /// Transcript-tail köprüsünü (yeniden) kurar. İlk olay tam snapshot'tır;
    /// `afterId` verilmişse yalnız o kimlikten sonrası gider (karar 130 Faz 4).
    private func startTranscriptBridge(id: TerminalID, raw: String, meta: TerminalMeta, afterId: String? = nil) {
        chatSubscriptions[id] = Task { [weak self] in
            await self?.awaitTranscript(id: id, raw: raw, meta: meta, afterId: afterId)
        }
    }

    /// Karar 130: Mac relay'e yeniden bağlandı (`welcome`). Kopukken gönderilen
    /// chat frame'leri kayboldu ve telefon bunu bilemez — abone olunan Claude
    /// terminallerinin köprüsü baştan kurulur (taze snapshot) ve durum yeniden yayınlanır.
    private func resyncChatSubscriptions() async {
        for id in chatModeTerminals where chatSubscriptions[id] != nil {
            guard let meta = terminal.terminals.first(where: { $0.id == id }) else { continue }
            rlog("chat resync: relay yeniden bağlandı sid=\(id.description.prefix(8))")
            cancelChatSubscription(id)
            await emitTurnStatus(id: id, status: turnReducers[id]?.status ?? .idle)
            for item in (promptJournals[id]?.items ?? []) where item.state == .pending {
                await emitPrompt(id: id, prompt: item)
            }
            startTranscriptBridge(id: id, raw: id.description, meta: meta)
        }
    }

    // MARK: - Sessions

    /// Mevcut terminal listesinden hafif `SessionMeta` üretir ve `sessions` yollar.
    /// NOT: Liste cols/rows'u ucuz-otoriter değil; sabit 80×24 gönderilir.
    /// Telefon emülatörünü `subscribe` sonrası gelen `scrollback` (otoriter
    /// cols/rows) ile boyutlandırır.
    private func sendSessions() async {
        let repoNames = await repoNameLookup()
        var metas: [SessionMeta] = terminal.terminals.map { meta in
            let repoName = repoNames[meta.repoPath] ?? (meta.repoPath as NSString).lastPathComponent
            return SessionMeta(
                id: meta.id.description,
                repoName: repoName,
                status: meta.status.rawValue,
                title: meta.oscTitle,
                model: modelCache[meta.id],
                cols: 80,
                rows: 24,
                // Karar 79: Claude provider'lı terminal → telefonda chat view (kind:"chat").
                // Bash/Codex/shell terminal'lar nil kalır (terminal view).
                kind: meta.provider == .claude ? "chat" : nil,
                provider: meta.provider?.rawValue,
                lastActivityAt: meta.lastActivityAt.timeIntervalSince1970 * 1000,
                awaitingDecision: awaitingDecision.contains(meta.id),
                chat: chatHost == nil ? nil : meta.chatProvider.map { RemoteChatDescriptor(meta: meta, provider: $0) }
            )
        }
        // Stream-json chat oturumları (Faz 2): kind:"chat" ile listeye eklenir —
        // telefon listede ayırt eder VE submitText'i chat_send'e yönlendirir
        // (final review #1: kind prod'da yalnız buradan set edilir).
        for chat in await chatSessions.list() {
            let repoName = repoNames[chat.repoPath] ?? (chat.repoPath as NSString).lastPathComponent
            // v1 kasıtlı: chat oturumları transcript-tail; aktivite zaman damgası ve
            // provider bilinmiyor → provider/lastActivityAt nil bırakılır, telefonda
            // boş göreli-zaman etiketi görünür.
            metas.append(SessionMeta(
                id: chat.id, repoName: repoName, status: "idle",
                title: nil, model: nil, cols: 80, rows: 24, kind: "chat"
            ))
        }
        await broadcast(type: "sessions", payload: RemoteProtocol.sessionsPayload(metas))
    }

    private func repoNameLookup() async -> [String: String] {
        var map: [String: String] = [:]
        for repo in await repos.repos() { map[repo.path] = repo.name }
        return map
    }

    /// Telefonun "yeni oturum" seçicisi için repo listesini yollar. Relay bunu room'da
    /// cache'ler → sonradan bağlanan telefon welcome ile alır; bağlı telefonlara yayınlar.
    private func sendRepos() async {
        let list = await repos.repos().map { ["name": $0.name, "path": $0.path] }
        await broadcast(type: "repos", payload: RemoteProtocol.reposPayload(list))
    }

    /// Favorites tree (karar 48–51 parite): favorited projeler → checkout'lar
    /// (original + yönetilen workspace'ler) → checkout path'ine göre gruplandırılmış ajan id'leri.
    /// v1: original checkout'un gerçek branch'i atlanır (nil) — git store'unu
    /// RemoteService'e çekmemek için; workspace checkout'ları kendi branch'lerini taşır.
    /// Ajanlar en yeni aktiviteye göre azalan sırada sıralanır.
    private func sendProjects() async {
        let cfg = await appConfig.config()
        let allRepos = await repos.repos()
        let managedPaths = Set(cfg.workspaces.map(\.path))
        // Karar 91: ağaç Lumi araçlarının `list_projects`'iyle ortak tek kaynaktan.
        let snapshot = ProjectTree.snapshot(
            favoritePaths: cfg.sidebarProjectPaths,
            repos: allRepos,
            workspaces: cfg.workspaces,
            terminals: terminal.terminals
        )
        // Döngü (map değil): `[String: Any]` Sendable değildir ve closure'dan
        // dönen değer bölge analizinde aktör sınırını geçemiyor.
        var projects: [[String: Any]] = []
        for project in snapshot.projects {
            var checkouts: [[String: Any]] = []
            for checkout in project.checkouts {
                var dict: [String: Any] = [
                    "kind": checkout.kind.rawValue, "title": checkout.title,
                    "scm": checkout.scm, "path": checkout.path,
                    "agentIds": checkout.terminalIDs.map(\.description),
                ]
                if let branch = checkout.branch { dict["branch"] = branch }
                checkouts.append(dict)
            }
            var node: [String: Any] = ["name": project.name, "path": project.path, "checkouts": checkouts]
            if let appearance = RemoteProtocol.appearancePayload(cfg.appearance(ofProject: project.path)) {
                node["appearance"] = appearance
            }
            projects.append(node)
        }
        // Karar 108/114: Projects ▸ Other — serbest terminaller dizinlerine göre.
        var others: [[String: Any]] = []
        for group in snapshot.others {
            others.append([
                "path": group.path, "label": group.label,
                "agentIds": ProjectTree.byRecentActivity(group.terminals).map(\.description),
            ])
        }

        let favorited = Set(cfg.sidebarProjectPaths)
        let addable = allRepos
            .filter { !favorited.contains($0.path) && !managedPaths.contains($0.path) }
            .map { ["name": $0.name, "path": $0.path] }

        // Telefonun serbest terminal konumları: home + kökler (karar 108; son
        // kullanılanlar ui-state'tedir, uzak yüzeye taşınmaz).
        let looseLocations = LooseTerminalLocations.candidates(
            projectsRoot: cfg.projectsRoot, additionalPaths: cfg.additionalPaths, recent: []
        ).map { ["path": $0.path, "label": $0.label] }

        await broadcast(type: "projects", payload: RemoteProtocol.projectsPayload(
            projects: projects, others: others, addable: addable,
            looseLocations: looseLocations, terminalFontFamily: cfg.terminalFontFamily))
    }

    // MARK: - Subscribe / Unsubscribe

    private func handleSubscribe(_ payload: [String: Any], subscriber: String) async {
        guard let raw = RemoteProtocol.decodeSubscribe(payload) else { return }

        if RemoteProtocol.decodeSubscribeMode(payload) == "chat" {
            // Chat modu: raw, bir ChatSessionMeta.id olabilir (UUID string) veya terminal UUID.
            // Önce chat oturumu olup olmadığını kontrol et.
            if let stream = await chatSessions.snapshots(id: raw) {
                // Chat oturumu → journal köprüsü kur; PTY feed kurma.
                // Aynı oturuma yeniden abone olununca (MobileChatView .task(id:)
                // view yeniden görününce yeniden ateşler) eski köprü task'ini İPTAL
                // et — yoksa iki task aynı diff state'i yazıp mesajları çiftler
                // (final review #2).
                chatBridgeTasks[raw]?.cancel()
                chatBridgeState[raw] = nil   // diff sıfırla
                let task = Task { [weak self] in
                    for await snap in stream {
                        guard !Task.isCancelled else { break }
                        await self?.emitChatDiff(sessionId: raw, snap: snap)
                    }
                }
                // raw = chat oturum ID'si; chatSubscriptions için dummy terminal key kullanma,
                // bunun yerine chatBridgeTasks dict'te (sessionId string → Task) tut.
                // Ancak mevcut cancelChatSubscription TerminalID tabanlı — chat oturumları
                // için chatBridgeTasks ayrı tutulur.
                chatBridgeTasks[raw] = task
                rlog("chat subscribe: chat oturumu köprüsü kuruldu sid=\(raw.prefix(8))")
                return
            }
            // Terminal ID olarak dene
            guard let id = terminalID(from: raw) else { return }
            // Başka bir izleyici aynı terminali ayna olarak izliyorsa onun akışı sürer (docs/design/08).
            if subscribers.subscribe(id, subscriber: subscriber, mode: .chat).contains(.terminal) {
                cancelSubscription(id)
            }
            cancelChatSubscription(id)
            // Karar 79: Claude terminali → transcript-tail köprüsü kur (Faz 2 geri alındı).
            // Non-claude terminal → eski mirror-only davranış korunur (boş chat + idle).
            // Hook-tabanlı turn-status bu terminal için her iki durumda da aktif.
            chatModeTerminals.insert(id)
            let meta = terminal.terminals.first(where: { $0.id == id })
            let isClaude = meta?.provider == .claude
            rlog("chat subscribe: terminal sid=\(raw.prefix(8)) provider=\(meta?.provider?.rawValue ?? "nil")")
            // Karar 130: Claude terminalinde boş yer tutucu YOK — telefon eldeki sohbeti
            // transcript snapshot'ı gelene kadar gösterir (yeniden abonelikte silinmez).
            if !isClaude {
                await broadcast(type: "chat",
                    payload: RemoteProtocol.chatPayload(sessionId: raw, messages: []))
            }
            // Karar 130: önce koşulsuz idle gitmez; gerçek durum her zaman TEK frame'de gider
            // (telefon offline iken biten turn "working"de kalmasın, titreme olmasın).
            await emitTurnStatus(id: id, status: turnReducers[id]?.status ?? .idle)
            for item in (promptJournals[id]?.items ?? []) where item.state == .pending {
                await emitPrompt(id: id, prompt: item)
            }
            // Karar 79: Claude provider terminali için transcript köprüsü başlat.
            // Non-claude terminaller (bash/codex/shell) mirror-only kalır.
            if let meta, isClaude {
                let afterId = RemoteProtocol.decodeSubscribeAfterId(payload)
                rlog("chat subscribe: claude terminali — transcript köprüsü başlatılıyor sid=\(raw.prefix(8)) afterId=\(afterId?.prefix(8) ?? "-")")
                startTranscriptBridge(id: id, raw: raw, meta: meta, afterId: afterId)
            }
            return
        }

        // terminal mode (mevcut davranış). Yeni izleyici taze scrollback alır — diğer
        // izleyiciler de aynı snapshot'la emülatörünü baştan kurar (zararsız).
        guard let id = terminalID(from: raw) else { return }
        if subscribers.subscribe(id, subscriber: subscriber, mode: .terminal).contains(.chat) {
            cancelChatSubscription(id)
        }
        cancelSubscription(id)
        await startFeedEmission(id: id, raw: raw)
    }

    /// PTY feed emisyonu (scrollback seq=0 + canlı data). Terminal modunun gövdesi;
    /// chat modu da çağırır — canlı terminal şeridi chat ekranında bu feed'den çizilir
    /// (spec 2026-09-17). Feed chat İÇERİĞİ değildir; telefon ayrı şeritte gösterir.
    private func startFeedEmission(id: TerminalID, raw: String) async {
        seqCounters[id] = 0

        // Controller'lar ekranı renk/imleç/modlarıyla kuran VT durumunu alır (karar 143 ek):
        // snapshot ile canlı baytlar hub emülatörüyle aynı adımda üretilir (arada kayıp yok)
        // ve hub terminali boyut değiştirince yeni boyutta snapshot gelir. Akış await'ten
        // önce açılır — gönderim sürerken gelen baytlar akışta bekler.
        let mirror = !activeControllerChannels.isEmpty && !subscribers.hubConnections(watching: id, mode: .terminal).isEmpty
            ? terminal.subscribeScreenMirror(id) : nil

        // (a) telefon: düz scrollback (seq=0, otoriter cols/rows) + canlı `data` (değişmez).
        var phoneOutput: AsyncStream<Data>?
        if mobileActive, subscribers.isPhoneWatching(id) {
            phoneOutput = terminal.subscribeOutput(id)
            let (data, cols, rows) = terminal.serializeScrollback(id)
            nonisolated(unsafe) let payload = RemoteProtocol.scrollbackPayload(
                sessionId: raw, seq: 0, cols: cols, rows: rows, data: data)
            await connection.send(type: "scrollback", payload: payload)
        }

        // (b) canlı akışlar. subscribeOutput terminal exit'inde BİTMEZ; iptal .exited
        // event'inde (handleTerminalEvent) / unsubscribe / stop'ta explicit yapılır.
        let task = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                if let phoneOutput {
                    group.addTask { [weak self] in
                        for await batch in phoneOutput {
                            guard !Task.isCancelled else { break }
                            await self?.emitPhoneData(id: id, sessionId: raw, batch: batch)
                        }
                    }
                }
                if let mirror {
                    group.addTask { [weak self] in
                        for await event in mirror {
                            guard !Task.isCancelled else { break }
                            await self?.emitMirror(id: id, sessionId: raw, event: event)
                        }
                    }
                }
            }
        }
        subscriptions[id] = task
    }

    /// Transcript olaylarını telefona köprüler; ilk snapshot `afterId` ile farka indirgenir.
    private func bridgeTranscript(sessionID: String, raw: String, meta: TerminalMeta, afterId: String?) async {
        var isFirst = true
        for await event in chatSource.stream(sessionID: sessionID, repoPath: meta.repoPath) {
            guard !Task.isCancelled else { break }
            if isFirst, case .snapshot(let messages) = event, let afterId {
                isFirst = false
                await emitInitialChat(sessionId: raw, messages: messages, afterId: afterId)
                continue
            }
            isFirst = false
            await emitChat(sessionId: raw, event: event)
        }
    }

    /// Karar 130 (Faz 4): telefon güncelse boş, gerideyse yalnız eksik mesajlar
    /// `chat_append{afterId}` olarak gider; kimlik bulunamazsa tam snapshot.
    private func emitInitialChat(sessionId: String, messages: [ChatMessage], afterId: String) async {
        switch ChatDeltaSync.plan(messages: messages, afterId: afterId) {
        case .snapshot:
            rlog("chat sync: tam snapshot sid=\(sessionId.prefix(8)) (afterId bulunamadı/büyük)")
            await sendChatSnapshot(sessionId: sessionId, messages: messages)
        case .delta(let delta):
            rlog("chat sync: fark sid=\(sessionId.prefix(8)) +\(delta.count)")
            await broadcast(type: "chat_append",
                payload: RemoteProtocol.chatAppendPayload(
                    sessionId: sessionId, messages: delta.map { ChatFrameBudget.clamp($0) }, afterId: afterId))
        }
    }

    private func emitChat(sessionId: String, event: ChatMirrorEvent) async {
        switch event {
        case .snapshot(let messages):
            rlog("chat snapshot gönderiliyor: sid=\(sessionId.prefix(8)) count=\(messages.count)")
            await sendChatSnapshot(sessionId: sessionId, messages: messages)
        case .append(let messages):
            await sendChatAppend(sessionId: sessionId, messages: messages)
        }
    }

    /// Karar 130: snapshot relay frame bütçesine oturtulur (en yeni mesajlar).
    private func sendChatSnapshot(sessionId: String, messages: [ChatMessage]) async {
        let fit = ChatFrameBudget.fitSnapshot(messages)
        if fit.hasEarlier {
            rlog("chat snapshot kırpıldı: sid=\(sessionId.prefix(8)) \(messages.count)→\(fit.messages.count)")
        }
        await broadcast(type: "chat",
            payload: RemoteProtocol.chatPayload(sessionId: sessionId, messages: fit.messages,
                                                hasEarlier: fit.hasEarlier))
    }

    /// Karar 130: append bütçe altı parçalarla gider.
    private func sendChatAppend(sessionId: String, messages: [ChatMessage]) async {
        for chunk in ChatFrameBudget.chunkAppend(messages) {
            await broadcast(type: "chat_append",
                payload: RemoteProtocol.chatAppendPayload(sessionId: sessionId, messages: chunk))
        }
    }

    private func cancelChatSubscription(_ id: TerminalID) {
        chatSubscriptions[id]?.cancel()
        chatSubscriptions[id] = nil
    }

    // MARK: - Chat oturumu journal köprüsü (Faz 2)

    /// Her journal snapshot'ını diff'leyerek chat/chat_append/chat_status frame'lerine çevirir.
    /// İlk yayında (boş olsa bile) tüm mesajlar → `chat` snapshot; sonraki snapshot'larda
    /// yalnız yeni mesajlar → `chat_append`; streamingText/turnActive değişince → `chat_status`.
    private func emitChatDiff(sessionId: String, snap: ChatJournalState) async {
        let isFirstEmit = chatBridgeState[sessionId] == nil
        var prev = chatBridgeState[sessionId] ?? ChatBridgeState()

        // Mesaj diff: YENİ (id) veya İÇERİĞİ DEĞİŞMİŞ mesajlar. chat_append telefonda
        // id'ye göre upsert eder → değişmiş mesaj yeniden gönderilince yerinde güncellenir.
        let changed = snap.messages.filter { prev.sentMessages[$0.id] != $0 }
        if isFirstEmit {
            // İlk yayın: her koşulda tam snapshot (boş mesaj listesiyle dahi telefonu uyandırır)
            rlog("chat-bridge: initial snapshot sid=\(sessionId.prefix(8)) count=\(snap.messages.count)")
            await sendChatSnapshot(sessionId: sessionId, messages: snap.messages)
        } else if !changed.isEmpty {
            if prev.sentMessages.isEmpty {
                // İlk mesajlar (ilk emit'ten sonra geldiyse): tam snapshot
                rlog("chat-bridge: snapshot sid=\(sessionId.prefix(8)) count=\(snap.messages.count)")
                await sendChatSnapshot(sessionId: sessionId, messages: snap.messages)
            } else {
                // Yeni + güncellenmiş mesajlar: append (upsert)
                rlog("chat-bridge: append sid=\(sessionId.prefix(8)) +\(changed.count)")
                await sendChatAppend(sessionId: sessionId, messages: changed)
            }
        }
        prev.sentMessages = Dictionary(snap.messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        // streamingText / turnActive değişimi → chat_status
        let streamChanged = snap.streamingText != prev.lastStreaming
        let workingChanged = snap.turnActive != prev.lastWorking
        if streamChanged || workingChanged {
            let status = ChatTurnStatus(
                working: snap.turnActive,
                startedAtMs: nil,
                tool: nil,
                streamingText: snap.streamingText
            )
            rlog("chat-bridge: status sid=\(sessionId.prefix(8)) working=\(snap.turnActive) streaming=\(snap.streamingText?.prefix(20) ?? "-")")
            await broadcast(type: "chat_status",
                payload: RemoteProtocol.chatStatusPayload(sessionId: sessionId, status: status))
            prev.lastStreaming = snap.streamingText
            prev.lastWorking = snap.turnActive
        }

        chatBridgeState[sessionId] = prev
    }

    /// `chat_send` frame'i: telefon → chat oturumuna metin gönderir.
    /// Karar 79: stream-json oturumu yoksa terminal PTY'sine yaz (macOS-başlatılan Claude terminali).
    private func handleChatSend(_ payload: [String: Any]) async {
        guard let (sessionId, text) = RemoteProtocol.decodeChatSend(payload) else { return }
        rlog("chat_send: sid=\(sessionId.prefix(8)) text=\(text.prefix(40))")
        let isStreamJsonChat = await chatSessions.list().contains { $0.id == sessionId }
        if isStreamJsonChat {
            await chatSessions.send(id: sessionId, text: text)
        } else if let id = terminalID(from: sessionId) {
            // macOS-başlatılan Claude terminali chat olarak görülüyor → PTY'ye yaz.
            // Birleşik `text\r` TEK yazımda gitmemeli: Claude TUI'si paste ingest bitmeden
            // CR'ı Enter olarak yutuyor, submit tetiklenmiyor — metin composer'a yapışıyor,
            // submit bir sonraki mesaja sarkıyor. Telefon terminal yolu paritesi: önce metin,
            // settle, sonra AYRI CR (orca runtime-terminal-writer / AppModel.submitText).
            if !text.isEmpty {
                try? terminal.write(id: id, text: text)
                try? await keystrokeScheduler.sleep(.milliseconds(500))
            }
            try? terminal.write(id: id, text: "\r")
        }
    }

    /// Dış/taze oturum: transcript belirene kadar sınırlı poll (10 × 500ms).
    /// Bulanursa chatSource.stream üzerinden emitChat akışına geçer.
    private func awaitTranscript(id: TerminalID, raw: String, meta: TerminalMeta, afterId: String?) async {
        // Lumi-spawned claude oturumu: transcript id BİLİNİR (`--session-id` ile spawn
        // anında enjekte edilir → `meta.claudeSessionID`). O transcript'i doğrudan tail
        // et. Karar 80 regresyonu: locator'ın max-by-modified sezgisi taze telefon
        // chat'inde repodaki ESKİ bir oturumu seçip bayat geçmiş gösteriyordu. Dosya
        // henüz yoksa `chatSource.stream` boş snapshot yayıp bekler (telefon boş chat
        // görür, eski değil) ve claude dosyayı yazınca append eder.
        if let known = meta.claudeSessionID {
            rlog("chat subscribe: bilinen claudeSessionID kullanılıyor sid=\(known.prefix(8)) repo=\(meta.repoPath)")
            await bridgeTranscript(sessionID: known, raw: raw, meta: meta, afterId: afterId)
            return
        }
        // Harici oturum (Rider/manuel — claudeSessionID taşımaz): locator ile en yeni
        // transcript'e bağlan (max-by-modified tek mevcut ipucu).
        for _ in 0..<10 {
            if Task.isCancelled { return }
            if let resolved = transcriptLocator.locate(repoPath: meta.repoPath) {
                rlog("chat subscribe: locator transcript buldu sid=\(resolved.prefix(8)) repo=\(meta.repoPath)")
                await bridgeTranscript(sessionID: resolved, raw: raw, meta: meta, afterId: afterId)
                return
            }
            try? await Task.sleep(for: locatorRetryDelay)
        }
        // Karar 130: telefon "Syncing…"te asılı kalmasın — boş snapshot gerçeği söyler.
        guard !Task.isCancelled else { return }
        rlog("chat subscribe: transcript bulunamadı, boş chat gönderiliyor repo=\(meta.repoPath)")
        await broadcast(type: "chat",
            payload: RemoteProtocol.chatPayload(sessionId: raw, messages: []))
    }

    // MARK: - Turn status (Faz 2)

    /// Karar 104: Claude Esc/Ctrl+C kesmesinde Stop hook'u göndermez; terminal
    /// kesmeyi çıkarınca ayrık `TerminalEvent.interruptInferred` sinyali gelir
    /// ve turn burada kapanır. Canlı status kapısı derinlemesine savunmadır —
    /// hook ve terminal akışları ayrı stream'ler olduğundan yeni turn başlamışken
    /// gelen bayat sinyal yok sayılır. Reducer/journal abone olunmasa da ilerler
    /// (sonraki subscribe snapshot'ı doğru olsun).
    private func settleInterruptIfNeeded(id: TerminalID) async {
        guard terminal.terminals.first(where: { $0.id == id })?.status != .working else { return }
        let status = turnReducers[id]?.interrupt()
        let cancelled = promptJournals[id]?.cancelAllPending() ?? []
        guard chatModeTerminals.contains(id) else { return }
        if let status {
            rlog("turn: inferred interrupt sid=\(id.description.prefix(8)) → idle")
            await emitTurnStatus(id: id, status: status)
        }
        for item in cancelled { await emitPrompt(id: id, prompt: item) }
    }

    private func handleHookEvent(_ event: AgentHookEvent) async {
        chatHost?.note(event)
        let id = event.terminalID
        let reducer = turnReducers[id] ?? {
            let r = TurnStatusReducer(now: turnClock)
            turnReducers[id] = r
            return r
        }()
        // Reducer + journal abone olunmasa da ilerler (subscribe snapshot doğruluğu).
        let status = reducer.reduce(event)
        let journal = promptJournals[id] ?? {
            // weak: journal self'e ait; strong olsa self→dict→journal→closure→self döngüsü olur.
            let j = PromptJournal(seq: { [weak self] in
                guard let self else { return 0 }
                self.promptSeq += 1
                return self.promptSeq
            })
            promptJournals[id] = j
            return j
        }()
        let changedPrompts = journal.reduce(event)
        // TANI (Faz 3.1 kart hatası): her hook olayının prompt yoluna etkisi.
        rlog("hook: kind=\(event.kind) tool=\(event.toolName ?? "-") isLead=\(event.isLead) hasInput=\(event.toolInput != nil) sub=\(chatModeTerminals.contains(id)) changedPrompts=\(changedPrompts.count)")
        guard chatModeTerminals.contains(id) else { return }
        if let status { await emitTurnStatus(id: id, status: status) }
        for item in changedPrompts {
            rlog("prompt emit: kind=\(item.kind) state=\(item.state) itemId=\(item.itemId.prefix(12)) opts=\(item.options.count)")
            await emitPrompt(id: id, prompt: item)
        }
    }

    private func emitTurnStatus(id: TerminalID, status: ChatTurnStatus) async {
        await broadcast(
            type: "chat_status",
            payload: RemoteProtocol.chatStatusPayload(sessionId: id.description, status: status)
        )
    }

    private func emitPrompt(id: TerminalID, prompt: ChatPrompt) async {
        await broadcast(
            type: "prompt",
            payload: RemoteProtocol.promptPayload(sessionId: id.description, prompt: prompt)
        )
    }

    /// Telefon cevabını PTY'ye ulaştırır. `selections` varsa Faz 3.1 soru yolu (paced);
    /// yoksa Faz 3 approval (ve legacy tek-soru) optionId → tek keystroke.
    private func handlePromptRespond(_ payload: [String: Any]) {
        if payload["selections"] != nil { handleQuestionRespond(payload); return }
        guard let r = RemoteProtocol.decodePromptRespond(payload),
              let id = terminalID(from: r.sessionId),
              let journal = promptJournals[id],
              let item = journal.items.first(where: { $0.itemId == r.itemId }),
              item.state == .pending, item.revision == r.expectedRevision,
              let keys = keystroke(for: item, optionId: r.optionId) else { return }
        terminal.writeInput(keys, to: id)
        if let resolved = journal.resolve(itemId: r.itemId, optionId: r.optionId) {
            Task { await emitPrompt(id: id, prompt: resolved) }
        }
    }

    /// Faz 3.1: soru cevabı (selections) → buildAskAnswerKeys → key group'ları 1000ms aralıkla PTY.
    private func handleQuestionRespond(_ payload: [String: Any]) {
        guard let r = RemoteProtocol.decodePromptRespondSelections(payload),
              let id = terminalID(from: r.sessionId),
              let journal = promptJournals[id],
              let item = journal.items.first(where: { $0.itemId == r.itemId }),
              item.state == .pending, item.revision == r.expectedRevision,
              item.kind == .question else { return }
        // Codex provider wiring ertelendi (spec): Claude buildAskAnswerKeys.
        let groups = buildAskAnswerKeys(questions: askInputs(from: item), selections: r.selections)
        guard !groups.isEmpty else { return }
        writeKeyGroups(id: id, groups: groups)
        if let resolved = journal.resolve(itemId: r.itemId, optionId: "submitted") {
            Task { await emitPrompt(id: id, prompt: resolved) }
        }
    }

    /// ChatPrompt'tan buildAskAnswerKeys girdisi: gruplu → questions; tek-soru → flat title/options.
    private func askInputs(from item: ChatPrompt) -> [AskQuestionInput] {
        if !item.questions.isEmpty {
            return item.questions.map {
                AskQuestionInput(question: $0.question, header: $0.header,
                                 multiSelect: $0.multiSelect, optionLabels: $0.options.map(\.label))
            }
        }
        return [AskQuestionInput(question: item.title, header: nil,
                                 multiSelect: item.multiSelect, optionLabels: item.options.map(\.label))]
    }

    /// orca pacing: her grubu 1000ms aralıkla, iptal-edilebilir yazar (@MainActor).
    private func writeKeyGroups(id: TerminalID, groups: [KeyGroup]) {
        promptWriteTasks[id]?.cancel()
        let scheduler = keystrokeScheduler
        promptWriteTasks[id] = Task { [weak self] in
            for (i, group) in groups.enumerated() {
                if Task.isCancelled { return }   // her gruptan önce (ilk grup dahil) iptal kontrolü
                if i > 0 { try? await scheduler.sleep(.milliseconds(1000)) }
                if Task.isCancelled { return }
                self?.writeGroup(group, to: id)
            }
            // Bitmiş task'ı dict'ten temizlemeyiz: yeni cevap replace, .exited/shutdown cancel eder.
            // (Kendini temizlemek daha yeni bir task'ın handle'ını silme riskini doğurur — review T5.)
        }
    }

    private func writeGroup(_ group: KeyGroup, to id: TerminalID) {
        let data: Data
        switch group {
        case .raw(let s): data = Data(s.utf8)
        case .text(let s): data = Data(("\u{1b}[200~" + s + "\u{1b}[201~").utf8)  // bracketed paste
        }
        terminal.writeInput(data, to: id)
    }

    /// orca keystroke haritası (kesin): allow=byte 0x31 ('1'), deny=0x1b (ESC),
    /// question index i (0-tabanlı) → byte 0x31+i ('1'…'9'). Trailing Enter yok.
    private func keystroke(for item: ChatPrompt, optionId: String) -> Data? {
        switch item.kind {
        case .approval:
            if optionId == "allow" { return Data([0x31]) }
            if optionId == "deny" { return Data([0x1b]) }
            return nil
        case .question:
            guard let i = item.options.firstIndex(where: { $0.id == optionId }), i < 9 else { return nil }
            return Data([UInt8(0x31 + i)])
        }
    }

    private func emitPhoneData(id: TerminalID, sessionId: String, batch: Data) async {
        guard subscriptions[id] != nil, mobileActive, subscribers.isPhoneWatching(id) else { return }
        nonisolated(unsafe) let payload = RemoteProtocol.dataPayload(sessionId: sessionId, seq: nextSeq(id), data: batch)
        await connection.send(type: "data", payload: payload)
    }

    /// Controller aynası: snapshot `scrollback` (seq=0) olarak, baytlar `data` olarak gider.
    private func emitMirror(id: TerminalID, sessionId: String, event: TerminalMirrorEvent) async {
        guard subscriptions[id] != nil else { return }
        switch event {
        case .snapshot(let data, let cols, let rows):
            await sendToWatchers(id, mode: .terminal, type: "scrollback",
                payload: RemoteProtocol.scrollbackPayload(sessionId: sessionId, seq: 0, cols: cols, rows: rows, data: data))
        case .output(let batch):
            await sendToWatchers(id, mode: .terminal, type: "data",
                payload: RemoteProtocol.dataPayload(sessionId: sessionId, seq: nextSeq(id), data: batch))
        }
    }

    private func nextSeq(_ id: TerminalID) -> Int {
        let seq = (seqCounters[id] ?? 0) + 1
        seqCounters[id] = seq
        return seq
    }

    /// Telefon tek izleyicidir. Hub'da additive `mode` yalnız o modu bırakır; yoksa
    /// controller'ın iki modu da bırakılır.
    static func unsubscribers(_ payload: [String: Any], from: String?, channel: RemoteChannel) -> [String] {
        guard channel.carriesControllers else { return [RemoteSubscribers.phone] }
        switch payload["mode"] as? String {
        case "chat": return [RemoteSubscribers.hubSubscriber(from, mode: .chat)]
        case "terminal": return [RemoteSubscribers.hubSubscriber(from, mode: .terminal)]
        default: return [RemoteSubscribers.hubSubscriber(from, mode: .terminal), RemoteSubscribers.hubSubscriber(from, mode: .chat)]
        }
    }

    private func handleUnsubscribe(_ payload: [String: Any], subscribers keys: [String]) {
        guard let raw = RemoteProtocol.decodeSubscribe(payload) else { return }
        // Chat oturumu bridge task'ını iptal et
        chatBridgeTasks[raw]?.cancel()
        chatBridgeTasks[raw] = nil
        chatBridgeState[raw] = nil
        // Terminal aboneliğini yalnız son izleyici çıkınca iptal et
        if let id = terminalID(from: raw) {
            var orphaned: Set<RemoteSubscribers.Mode> = []
            for key in keys { orphaned.formUnion(subscribers.unsubscribe(id, subscriber: key)) }
            // Bir anahtarın bıraktığı mod diğer anahtarın hâlâ izlediği mod olabilir.
            closeOrphanedStreams(id, modes: orphaned.filter { !subscribers.has(id, mode: $0) })
        }
        releaseOwnerlessGrids()
    }

    /// Izgara sahibi artık o terminalin aynasını izlemiyorsa terminal yerel boyutuna döner.
    private func releaseOwnerlessGrids() {
        for (id, owner) in gridOwners where !subscribers.hubConnections(watching: id, mode: .terminal).contains(owner) {
            gridOwners[id] = nil
            terminal.clearRemoteGrid(id)
        }
    }

    /// İzleyicisi kalmayan modların akışlarını kapatır.
    private func closeOrphanedStreams(_ id: TerminalID, modes: Set<RemoteSubscribers.Mode>) {
        if modes.contains(.chat) {
            chatModeTerminals.remove(id)
            cancelChatSubscription(id)
        }
        if modes.contains(.terminal) { cancelSubscription(id) }
    }

    private func cancelSubscription(_ id: TerminalID) {
        subscriptions[id]?.cancel()
        subscriptions[id] = nil
        seqCounters[id] = nil
    }

    // MARK: - Input

    /// Controller'ın `input`'u additive `cols`/`rows` taşıyabilir ("yazan kazanır", karar 143
    /// ek): ızgara baytlardan ÖNCE uygulanır; boş `data` yalnız ızgara isteğidir.
    private func handleInput(_ payload: [String: Any], from: String?) {
        guard let (raw, data) = RemoteProtocol.decodeInput(payload),
              let id = terminalID(from: raw) else { return }
        if let from, let grid = RemoteProtocol.decodeInputGrid(payload) {
            gridOwners[id] = from
            terminal.setRemoteGrid(id, grid: grid)
        }
        if !data.isEmpty { terminal.writeInput(data, to: id) }
    }

    // MARK: - Yardımcılar

    /// sessionId string'i (meta.id.description = UUID) → TerminalID.
    /// Parse edilemeyen id güvenle yok sayılır.
    private func terminalID(from raw: String) -> TerminalID? {
        guard let uuid = UUID(uuidString: raw) else { return nil }
        return TerminalID(raw: uuid)
    }

    /// set_model komutu başarılıysa modeli cache'le (sessions meta'sı için).
    private func cacheModelIfSet(_ payload: [String: Any], ok: Bool) {
        guard ok,
              payload["action"] as? String == "set_model",
              let model = payload["model"] as? String,
              let raw = payload["sessionId"] as? String,
              let id = terminalID(from: raw) else { return }
        modelCache[id] = model
    }

    /// Test hook'u — verilen session'ın aktif canlı-çıktı task'ı var mı.
    func hasActiveSubscription(_ id: TerminalID) -> Bool {
        subscriptions[id] != nil
    }

    /// Test hook'u — verilen session'ın aktif chat tail task'ı var mı.
    func hasActiveChatSubscription(_ id: TerminalID) -> Bool {
        chatSubscriptions[id] != nil
    }

    // MARK: - Yardımcılar

    private func setState(_ newState: RemoteConnectionState) {
        guard state != newState else { return }
        state = newState
        broadcaster.send(.stateChanged(newState))
    }

    private func setServerIssue(_ issue: RemoteServerIssue?) {
        guard serverIssue != issue else { return }
        serverIssue = issue
        broadcaster.send(.serverIssueChanged(issue))
    }

    func setHubState(_ newState: RemoteConnectionState) {
        guard hubState != newState else { return }
        hubState = newState
        broadcaster.send(.hubStateChanged(newState))
    }

    func setHubControllers(_ controllers: [RemoteHubController]) {
        guard hubControllers != controllers else { return }
        hubControllers = controllers
        broadcaster.send(.hubControllersChanged(controllers))
    }

    /// Ayrılan controller'ları listeden ve izleyicilerden düşürür; sahipsiz kalan akışları kapatır.
    func dropHubControllers(where matches: (String) -> Bool) {
        setHubControllers(hubControllers.filter { !matches($0.id) })
        chatHost?.drop(where: matches)
        let orphaned = subscribers.removeSubscribers { key in
            RemoteSubscribers.hubConnection(of: key).map(matches) ?? false
        }
        for (id, modes) in orphaned { closeOrphanedStreams(id, modes: modes) }
        releaseOwnerlessGrids()
    }

    /// Yalnız kapanan kanalın controller'ları düşer; öbür kanaldakiler çalışmayı sürdürür.
    private func dropHubControllers(on channel: RemoteChannel) {
        dropHubControllers(where: { RemoteChannel.owning($0) == channel })
    }

    func setDirectStatus(_ status: RemoteDirectStatus) {
        guard directStatus != status else { return }
        directStatus = status
        broadcaster.send(.directStatusChanged(status))
    }

    /// Controller taşıyan açık kanallar.
    var activeControllerChannels: [RemoteChannel] {
        (hubActive ? [.hub] : []) + (directActive ? [.direct] : [])
    }

    /// Yayın: açık her kanala (telefon + hub'a bağlı controller'lar) gider.
    ///
    /// `[String: Any]` Sendable değildir; payload gönderildikten sonra hiçbir yerde
    /// değiştirilmediği (her çağrı taze bir sözlük kurar) için iki actor'e aynı kopya gider.
    private func broadcast(type: String, payload: [String: Any]) async {
        nonisolated(unsafe) let frame = payload
        if mobileActive { await connection.send(type: type, payload: frame) }
        switch Self.hubAudience(type) {
        case .everyone:
            if hubActive { await hubConnection.send(type: type, payload: frame) }
            if directActive { await directConnection.send(type: type, payload: frame) }
        case .chatWatchers:
            // Mesaj içeriği yalnız o terminalin chat'ini açmış controller'lara; diğerleri
            // durumu `sessions`'tan görür (relay maliyeti, karar 143 ek).
            guard let raw = payload["sessionId"] as? String, let id = terminalID(from: raw) else { return }
            await sendToWatchers(id, mode: .chat, type: type, payload: payload)
        case .nobody:
            return
        }
    }

    enum HubAudience: Equatable { case everyone, chatWatchers, nobody }

    /// Hub kanalında frame'in alıcısı. Controller'lar `usage`/`repos`'u kullanmaz.
    static func hubAudience(_ type: String) -> HubAudience {
        switch type {
        case "chat", "chat_append", "chat_status", "prompt": .chatWatchers
        case "usage", "repos": .nobody
        default: .everyone
        }
    }

    /// Frame'i terminali `mode`'da izleyen her controller'a hedefli (`to`) gönderir.
    private func sendToWatchers(_ id: TerminalID, mode: RemoteSubscribers.Mode, type: String, payload: [String: Any]) async {
        for connection in subscribers.hubConnections(watching: id, mode: mode) {
            var targeted = payload
            if !connection.isEmpty { targeted["to"] = connection }
            nonisolated(unsafe) let frame = targeted
            await send(type: type, payload: frame, on: .owning(connection))
        }
    }

    /// Cevap: yalnız isteğin geldiği kanala; hub kanalında yalnız isteyen controller'a (`to`).
    private func reply(type: String, payload: [String: Any], to from: String?, on channel: RemoteChannel) async {
        var targeted = payload
        if channel.carriesControllers, let from { targeted["to"] = from }
        await send(type: type, payload: targeted, on: channel)
    }

    /// Kanal kapalıysa frame düşer.
    func send(type: String, payload: [String: Any], on channel: RemoteChannel) async {
        nonisolated(unsafe) let frame = payload
        switch channel {
        case .mobile: if mobileActive { await connection.send(type: type, payload: frame) }
        case .hub: if hubActive { await hubConnection.send(type: type, payload: frame) }
        case .direct: if directActive { await directConnection.send(type: type, payload: frame) }
        }
    }

    /// Test hook'u — verilen chat sessionId'si için aktif köprü task'ı var mı.
    func hasActiveChatBridgeTask(_ sessionId: String) -> Bool {
        chatBridgeTasks[sessionId] != nil
    }
}

// MARK: - Chat köprüsü yardımcı tipler

/// Oturum başına diff hesaplamak için tutulan son-bilinen durum.
private struct ChatBridgeState {
    /// id → en son gönderilen mesaj (içerik dahil). Yalnız `Set<String>` id tutmak
    /// içerik GÜNCELLEMELERİNİ düşürüyordu: partial assistant snapshot'ları aynı id ile
    /// büyür; ilk (kısa) sürüm gidip güncellemeler gitmiyordu → canlıda bayat mesaj,
    /// reopen (tam snapshot) düzeltiyordu. Mesajı tutup eşitlikle diff'liyoruz.
    var sentMessages: [String: ChatMessage] = [:]
    var lastStreaming: String? = nil
    var lastWorking: Bool = false
}
