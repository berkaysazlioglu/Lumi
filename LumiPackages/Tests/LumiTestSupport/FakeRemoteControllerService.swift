import Foundation
import LumiKit

/// `RemoteControllerServicing` fake'i: çağrıları kaydeder, olayları test sürer.
///
/// `emit(_:)` fake'in kendi durumunu da günceller; `linkState` / `snapshot` okuyan ile olay
/// dinleyen aynı şeyi görür. Eylemler kendiliğinden olay üretmez — bağlanmanın sonucu,
/// yeni terminalin listeye düşmesi vb. testin yaydığı olaydır.
@MainActor
public final class FakeRemoteControllerService: RemoteControllerServicing {
    public struct ConnectCall: Equatable {
        public let hubId: String
        public let password: String?
        public let remember: Bool

        public init(hubId: String, password: String?, remember: Bool) {
            self.hubId = hubId
            self.password = password
            self.remember = remember
        }
    }

    public struct StartCall: Equatable {
        public let hubId: String
        public let checkoutPath: String
        public let kind: RemoteSessionKind
        public let prompt: String

        public init(hubId: String, checkoutPath: String, kind: RemoteSessionKind, prompt: String = "") {
            self.hubId = hubId
            self.checkoutPath = checkoutPath
            self.kind = kind
            self.prompt = prompt
        }
    }

    public struct SessionCall: Equatable {
        public let hubId: String
        public let sessionId: String

        public init(hubId: String, sessionId: String) {
            self.hubId = hubId
            self.sessionId = sessionId
        }
    }

    public struct AddHubCall: Equatable {
        public let address: DirectHubAddress
        public let name: String

        public init(address: DirectHubAddress, name: String) {
            self.address = address
            self.name = name
        }
    }

    public struct RenameHubCall: Equatable {
        public let hubId: String
        public let name: String

        public init(hubId: String, name: String) {
            self.hubId = hubId
            self.name = name
        }
    }

    // MARK: - Ayarlanabilir durum

    public private(set) var directoryState: RemoteConnectionState = .disconnected
    public private(set) var directoryIssue: RemoteServerIssue?
    public var hubs: [RemoteHubInfo]
    public var links: [String: RemoteHubLinkState] = [:]
    public var snapshots: [String: RemoteHubSnapshot] = [:]
    /// Şifresi hatırlanan hub'ların kimlikleri.
    public var rememberedHubs: Set<String> = []
    /// `startSession`'ın döndüğü kimlik; `nil` = hub kimlik bildirmedi.
    public var nextSessionId: String? = "new-session"
    public var startError: Error?
    public var closeError: Error?

    // MARK: - Kaydedilen çağrılar

    public private(set) var connects: [ConnectCall] = []
    public private(set) var disconnects: [String] = []
    public private(set) var starts: [StartCall] = []
    public private(set) var closes: [SessionCall] = []
    public private(set) var addedHubs: [AddHubCall] = []
    public private(set) var removedHubs: [String] = []
    public private(set) var renamedHubs: [RenameHubCall] = []
    public private(set) var inputs: [Data] = []
    public private(set) var chatSubscriptions: [String?] = []
    public private(set) var chatSent: [String] = []
    public private(set) var answers: [(itemId: String, revision: Int, answer: RemotePromptAnswer)] = []

    public var reading: RemoteTerminalReading = .screen("")
    public var screen = ""
    private let broadcaster = EventBroadcaster<RemoteControllerEvent>()
    private var chatContinuation: AsyncStream<RemoteChatEvent>.Continuation?

    public init(hubs: [RemoteHubInfo] = []) {
        self.hubs = hubs
    }

    // MARK: - Olaylar

    public func emit(_ event: RemoteControllerEvent) {
        switch event {
        case .directoryStateChanged(let state): directoryState = state
        case .directoryIssueChanged(let issue): directoryIssue = issue
        case .hubsChanged(let list): hubs = list
        case .linkChanged(let hubId, let state): links[hubId] = state
        case .snapshotChanged(let hubId, let snapshot): snapshots[hubId] = snapshot
        }
        broadcaster.send(event)
    }

    /// Bağlı hub: bağlantı durumu ve anlık görüntü birlikte.
    public func emitConnected(_ hubId: String, _ snapshot: RemoteHubSnapshot) {
        emit(.linkChanged(hubId: hubId, .connected))
        emit(.snapshotChanged(hubId: hubId, snapshot))
    }

    public func emitChat(_ event: RemoteChatEvent) { chatContinuation?.yield(event) }

    public func events() -> AsyncStream<RemoteControllerEvent> { broadcaster.stream() }

    // MARK: - Hub'lar

    public func linkState(_ hubId: String) -> RemoteHubLinkState { links[hubId] ?? .disconnected }
    public func snapshot(_ hubId: String) -> RemoteHubSnapshot? { snapshots[hubId] }
    public func configure(endpoint: RelayEndpoint?, identity: RemoteControllerIdentity) {}
    public func stop() {}

    public func connect(hubId: String, password: String?, remember: Bool) async {
        connects.append(ConnectCall(hubId: hubId, password: password, remember: remember))
    }

    public func disconnect(hubId: String) { disconnects.append(hubId) }
    public func hasRememberedPassword(hubId: String) async -> Bool { rememberedHubs.contains(hubId) }

    public func addDirectHub(address: DirectHubAddress, name: String) async -> RemoteHubInfo {
        addedHubs.append(AddHubCall(address: address, name: name))
        return RemoteHubInfo(id: "lan-\(addedHubs.count)", name: name.isEmpty ? address.description : name,
                             isOnline: true, address: address.description)
    }

    public func removeDirectHub(_ hubId: String) async { removedHubs.append(hubId) }

    public func renameDirectHub(_ hubId: String, name: String) {
        renamedHubs.append(RenameHubCall(hubId: hubId, name: name))
    }

    // MARK: - Terminaller

    public func startSession(
        hubId: String, checkoutPath: String, kind: RemoteSessionKind, prompt: String
    ) async throws -> String? {
        starts.append(StartCall(hubId: hubId, checkoutPath: checkoutPath, kind: kind, prompt: prompt))
        if let startError { throw startError }
        return nextSessionId
    }

    public func closeSession(hubId: String, sessionId: String) async throws {
        closes.append(SessionCall(hubId: hubId, sessionId: sessionId))
        if let closeError { throw closeError }
    }

    public func terminalOutput(hubId: String, sessionId: String) -> AsyncStream<RemoteTerminalChunk> {
        AsyncStream { $0.finish() }
    }

    public func sendInput(hubId: String, sessionId: String, data: Data) { inputs.append(data) }
    public func sendText(hubId: String, sessionId: String, text: String, submit: Bool) async throws {}
    public func readTerminal(hubId: String, sessionId: String) async throws -> RemoteTerminalReading { reading }
    public func readScreen(hubId: String, sessionId: String) async throws -> String { screen }

    // MARK: - Chat (karar 143 ek)

    public func chatEvents(hubId: String, sessionId: String, afterId: String?) -> AsyncStream<RemoteChatEvent> {
        chatSubscriptions.append(afterId)
        let (stream, continuation) = AsyncStream.makeStream(of: RemoteChatEvent.self)
        chatContinuation = continuation
        return stream
    }

    public func sendChat(hubId: String, sessionId: String, text: String) { chatSent.append(text) }

    public func respondPrompt(
        hubId: String, sessionId: String, itemId: String, revision: Int, answer: RemotePromptAnswer
    ) {
        answers.append((itemId, revision, answer))
    }
}
