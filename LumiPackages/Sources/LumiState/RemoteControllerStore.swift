import Foundation
import LumiKit

/// Uzak bir hub'daki terminalin adresi.
public struct RemoteSessionRef: Sendable, Equatable, Hashable {
    public let hubId: String
    public let sessionId: String

    public init(hubId: String, sessionId: String) {
        self.hubId = hubId
        self.sessionId = sessionId
    }
}

/// Uzak terminalin sağ taraftaki görünümü (karar 143 ek).
public enum RemoteSessionViewMode: Sendable, Hashable {
    /// Claude terminali için telefonla aynı chat hattı (boyuttan bağımsız).
    case chat
    /// Ham PTY aynası (TUI menüleri, trust ekranı, `/model` gibi durumlar için).
    case terminal
}

/// Remote route'unda gösterilen sayfa (karar 143).
public enum RemotePage: Sendable, Hashable {
    /// Telefon eşleştirmesi (Settings ▸ Remote ile aynı görünüm).
    case mobile
    /// Mac'ten Mac'e ağ + bu Mac'in hub olarak paylaşılması.
    case thisMac
    /// Seçili uzak terminal; seçim düşünce boş durum.
    case terminal
}

/// Mac'ten Mac'e remote'un controller tarafının UI köprüsü (docs/design/08):
/// hub listesi, bağlantı durumları, hub anlık görüntüleri ve Remote route'undaki seçim.
/// Birden çok hub aynı anda bağlı kalabilir; hangisinin ağacının açık olduğu yerleşim
/// durumudur (`LayoutStore+RemoteSidebar`).
@Observable @MainActor
public final class RemoteControllerStore {
    public private(set) var directoryState: RemoteConnectionState
    public private(set) var hubs: [RemoteHubInfo]
    /// Sunucunun directory'yi kalıcı reddi (karar 146).
    public private(set) var directoryIssue: RemoteServerIssue?
    public private(set) var links: [String: RemoteHubLinkState] = [:]
    public private(set) var snapshots: [String: RemoteHubSnapshot] = [:]
    /// Remote route'unun açık sayfası; route'tan çıkıp dönünce korunur.
    public var page: RemotePage = .thisMac
    /// Terminal sayfasında gösterilen terminal. Yalnız `select` seçer (sayfayı da o açar).
    public internal(set) var selectedSession: RemoteSessionRef?
    /// Kullanıcının terminal başına seçtiği görünüm; seçilmemişse Claude → chat.
    public private(set) var viewModes: [RemoteSessionRef: RemoteSessionViewMode] = [:]
    /// Son başarısız eylemin açıklaması; kullanıcıya toast olarak gösterilir (`report`).
    public private(set) var lastError: String?

    let service: any RemoteControllerServicing
    @ObservationIgnored private let toasts: ToastStore?
    private var consumeTask: Task<Void, Never>?
    @ObservationIgnored private var chatSessions: [RemoteSessionRef: RemoteChatSession] = [:]

    /// Hub başına tam chat (karar 215); eski hub'larda boş kalır.
    private var chatHubs: [String: RemoteHubChat] = [:]
    @ObservationIgnored private let chatEnvironment: RemoteChatEnvironment?
    @ObservationIgnored private var chatPreferences = TerminalChatPreferences()

    public init(
        service: any RemoteControllerServicing, chat: RemoteChatEnvironment? = nil, toasts: ToastStore? = nil
    ) {
        self.service = service
        self.toasts = toasts
        chatEnvironment = chat
        directoryState = service.directoryState
        hubs = service.hubs
    }

    public func start() {
        guard consumeTask == nil else { return }
        let stream = service.events()
        consumeTask = Task { [weak self] in
            for await event in stream { self?.apply(event) }
        }
    }

    public func stop() {
        consumeTask?.cancel()
        consumeTask = nil
        service.stop()
    }

    public func configure(endpoint: RelayEndpoint?, identity: RemoteControllerIdentity) {
        service.configure(endpoint: endpoint, identity: identity)
    }

    public func linkState(_ hubId: String) -> RemoteHubLinkState {
        links[hubId] ?? .disconnected
    }

    public func hub(_ hubId: String) -> RemoteHubInfo? {
        hubs.first { $0.id == hubId }
    }

    // MARK: - Eylemler

    /// `password` nil ise hatırlanan şifre denenir (yoksa durum `password_required` olur).
    public func connect(hubId: String, password: String?, remember: Bool) async {
        lastError = nil
        await service.connect(hubId: hubId, password: password, remember: remember)
    }

    public func disconnect(hubId: String) {
        if selectedSession?.hubId == hubId { selectedSession = nil }
        service.disconnect(hubId: hubId)
    }

    public func hasRememberedPassword(hubId: String) async -> Bool {
        await service.hasRememberedPassword(hubId: hubId)
    }

    /// Terminal sayfasını her çağrıda açar: zaten seçili terminale yeniden tıklamak da
    /// `This Mac` / `Mobile` sayfasından ona döner.
    public func select(_ ref: RemoteSessionRef) {
        selectedSession = ref
        page = .terminal
    }

    /// Yeni terminal açar ve (kimliği dönerse) onu seçer. Dönüş: seçilen terminal.
    @discardableResult
    public func startSession(
        hubId: String, checkoutPath: String, kind: RemoteSessionKind
    ) async -> RemoteSessionRef? {
        lastError = nil
        do {
            guard let sessionId = try await service.startSession(
                hubId: hubId, checkoutPath: checkoutPath, kind: kind, prompt: ""
            ) else { return nil }
            let ref = RemoteSessionRef(hubId: hubId, sessionId: sessionId)
            select(ref)
            return ref
        } catch {
            report(Self.describe(error), hubId: hubId)
            return nil
        }
    }

    /// ⌘T Remote route'unda: seçili uzak terminalin checkout'unda yeni Claude terminali.
    /// Seçim yoksa ya da terminal bir checkout'ta değilse (serbest terminal) `false`.
    @discardableResult
    public func startSessionBesideSelection() -> Bool {
        guard let ref = selectedSession, linkState(ref.hubId).isConnected,
              let path = snapshots[ref.hubId]?.checkoutPath(of: ref.sessionId) else { return false }
        Task { await startSession(hubId: ref.hubId, checkoutPath: path, kind: .claude(model: nil)) }
        return true
    }

    /// ⌘W Remote route'unda: seçili uzak terminali hub'da kapatır. Route açıkken kısayol
    /// her zaman burada tüketilir — görünmeyen yerel terminal kapanmasın.
    public func closeSelectedSession() {
        guard let ref = selectedSession, linkState(ref.hubId).isConnected else { return }
        Task { await closeSession(ref) }
    }

    public func closeSession(_ ref: RemoteSessionRef) async {
        lastError = nil
        do {
            try await service.closeSession(hubId: ref.hubId, sessionId: ref.sessionId)
            if selectedSession == ref { selectedSession = nil }
        } catch {
            report(Self.describe(error), hubId: ref.hubId)
        }
    }

    public func terminalOutput(_ ref: RemoteSessionRef) -> AsyncStream<RemoteTerminalChunk> {
        service.terminalOutput(hubId: ref.hubId, sessionId: ref.sessionId)
    }

    public func requestGrid(_ ref: RemoteSessionRef, grid: TerminalGrid) {
        service.requestGrid(hubId: ref.hubId, sessionId: ref.sessionId, grid: grid)
    }

    public func sendInput(_ ref: RemoteSessionRef, data: Data) {
        service.sendInput(hubId: ref.hubId, sessionId: ref.sessionId, data: data)
    }

    /// Yapıştırılan görsel: main dışında relay'e sığacak şekilde kodlanıp hub'a gider.
    public func pasteImage(_ ref: RemoteSessionRef, rawImage: Data) {
        lastError = nil
        Task {
            let image = await Task.detached { RemoteImageEncoder.encode(rawImage) }.value
            guard let image else {
                report("This image couldn't be sent to the hub.", hubId: ref.hubId)
                return
            }
            do {
                try await service.pasteImage(hubId: ref.hubId, sessionId: ref.sessionId, image: image)
            } catch RemoteControllerError.failed("unknown_action") {
                report("Update Lumi on the hub to paste images.", hubId: ref.hubId)
            } catch {
                report(Self.describe(error), hubId: ref.hubId)
            }
        }
    }

    public func viewMode(_ ref: RemoteSessionRef) -> RemoteSessionViewMode {
        if let full = fullChat(ref) { return full.hub.chat.isOpen(full.id) ? .chat : .terminal }
        if let chosen = viewModes[ref] { return chosen }
        // Claude terminali chat'te açılır (kullanıcı kararı 2026-11-09 — 11-06'daki ham
        // ayna varsayılanını geri aldı); diğerleri ham aynadır, chat'leri yoktur.
        return snapshots[ref.hubId]?.session(ref.sessionId)?.provider == .claude ? .chat : .terminal
    }

    public func setViewMode(_ mode: RemoteSessionViewMode, for ref: RemoteSessionRef) {
        if let full = fullChat(ref) {
            if full.hub.chat.isOpen(full.id) != (mode == .chat) { full.hub.chat.toggle(full.id) }
            return
        }
        viewModes[ref] = mode
    }

    /// Claude terminalinin chat durumu. Oturum başına bir tane tutulur: terminaller arasında
    /// gidip gelince liste kalır, yeniden açılışta yalnız eksikler istenir (karar 130).
    public func chatSession(_ ref: RemoteSessionRef) -> RemoteChatSession {
        if let existing = chatSessions[ref] { return existing }
        let session = RemoteChatSession(ref: ref, service: service)
        chatSessions[ref] = session
        return session
    }

    // MARK: - Tam chat (karar 215)

    /// Terminalin yerel chat'le aynı store'u; hub bunu sunmuyorsa `nil` (sade chat).
    public func fullChat(_ ref: RemoteSessionRef) -> (hub: RemoteHubChat, id: TerminalID)? {
        guard let hub = chatHubs[ref.hubId], let raw = UUID(uuidString: ref.sessionId) else { return nil }
        let id = TerminalID(raw: raw)
        return hub.terminals.meta(for: id) == nil ? nil : (hub, id)
    }

    /// Seçili terminalin tam chat'i — ⇧⌘J ve ⌘F'in Remote route'undaki hedefi.
    public var selectedFullChat: (hub: RemoteHubChat, id: TerminalID)? {
        guard let ref = selectedSession, linkState(ref.hubId).isConnected else { return nil }
        return fullChat(ref)
    }

    public func applyChatPreferences(_ preferences: TerminalChatPreferences) {
        chatPreferences = preferences
        for hub in chatHubs.values { hub.chat.applyPreferences(preferences) }
    }

    /// `Fork`: kopya hub'da yeni bir terminalde açılır ve seçilir.
    public func forkChat(_ ref: RemoteSessionRef) async {
        guard let full = fullChat(ref) else { return }
        lastError = nil
        do {
            let forked = try await full.hub.fork(full.id)
            select(RemoteSessionRef(hubId: ref.hubId, sessionId: forked))
        } catch {
            report(Self.describe(error), hubId: ref.hubId)
        }
    }

    private func syncChat(_ hubId: String, _ snapshot: RemoteHubSnapshot) {
        if chatHubs[hubId] == nil {
            guard let chatEnvironment, snapshot.sessions.contains(where: { $0.chat != nil }) else { return }
            let hub = RemoteHubChat(hubId: hubId, environment: chatEnvironment, preferences: chatPreferences) { [weak self] id in
                Task { await self?.closeSession(RemoteSessionRef(hubId: hubId, sessionId: id.description)) }
            }
            hub.mirrorOutput = { [weak self] id in
                self?.terminalOutput(RemoteSessionRef(hubId: hubId, sessionId: id.description)) ?? AsyncStream { $0.finish() }
            }
            hub.makeMirror = { chatEnvironment.mirrors.makeMirror() }
            chatHubs[hubId] = hub
        }
        chatHubs[hubId]?.sync(snapshot)
    }

    /// Hataların tek kanalı: eylem Projects panelinden de gelir, Remote route'u ekranda
    /// olmayabilir. Aynı toast ekrandayken tekrarı `ToastStore` eler.
    private func report(_ message: String, hubId: String) {
        lastError = message
        toasts?.show(.error, title: hub(hubId)?.name ?? "Remote", message: message)
    }

    // MARK: - Olaylar

    private func apply(_ event: RemoteControllerEvent) {
        switch event {
        case .directoryStateChanged(let state):
            directoryState = state
        case .directoryIssueChanged(let issue):
            directoryIssue = issue
        case .hubsChanged(let list):
            hubs = list
        case .linkChanged(let hubId, let state):
            links[hubId] = state
            if !state.isConnected { chatHubs[hubId]?.linkLost() }
            if state == .disconnected {
                chatHubs.removeValue(forKey: hubId)?.shutdown()
                snapshots[hubId] = nil
                dropChatSessions { $0.hubId == hubId }
            }
        case .snapshotChanged(let hubId, let snapshot):
            snapshots[hubId] = snapshot
            if links[hubId] == .connected {
                syncChat(hubId, snapshot)
                dropChatSessions { $0.hubId == hubId && snapshot.session($0.sessionId) == nil }
            }
            // Seçili terminal hub'da kapandıysa seçimi bırak.
            if let selected = selectedSession, selected.hubId == hubId,
               links[hubId] == .connected, snapshot.session(selected.sessionId) == nil {
                selectedSession = nil
            }
        }
    }

    private func dropChatSessions(where matches: (RemoteSessionRef) -> Bool) {
        for ref in chatSessions.keys where matches(ref) {
            chatSessions.removeValue(forKey: ref)?.stop()
        }
    }

    /// Hata → kullanıcıya gösterilen kısa metin (Lumi arayüzü İngilizcedir).
    public static func describe(_ error: Error) -> String {
        switch error as? RemoteControllerError {
        case .notConnected: return "Not connected to this hub."
        case .timedOut: return "The hub did not answer in time."
        case .failed(let detail): return "The hub refused: \(detail)"
        case .decisionPending:
            return "The agent asked for a decision before Enter was pressed. The text is in its input but was not sent."
        case nil: return "\(error)"
        }
    }

    /// Ret nedeni → kullanıcıya gösterilen kısa metin.
    public static func describeRejection(_ reason: String) -> String {
        switch reason {
        case "wrong_password": return "Wrong password."
        case "locked": return "Too many wrong passwords. Try again in a minute."
        case "password_required": return "Enter the hub's password."
        case "hub_not_ready": return "The hub has no password set."
        case "revoked": return "The hub disconnected all controllers."
        case "no_server": return "Connect to a server in This Mac first."
        case RemoteServerIssue.unauthorized.rawValue: return RemoteServerIssue.unauthorized.message
        case RemoteServerIssue.tokenRevoked.rawValue: return RemoteServerIssue.tokenRevoked.message
        case RemoteServerIssue.networkNotAllowed.rawValue: return RemoteServerIssue.networkNotAllowed.message
        default: return describeDirectRejection(reason) ?? "Connection refused (\(reason))."
        }
    }
}
