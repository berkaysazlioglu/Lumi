import CryptoKit
import Foundation
import LumiKit
import Network

/// Bu Mac'in yerel ağdaki hub dinleyicisi (karar 216). Relay sunucusunun hub kanalını
/// (`RelayServer/src/hubs.ts`) uygulama içinde konuşur: `RemoteService` ona ikinci bir
/// relay bağlantısı gibi davranır — `attach_request` alır, `attach_result` döner,
/// controller frame'leri `from` ile gelir, hedefli frame'ler `to` ile gider.
///
/// `hello`: `hubId`, `name` ve bu süreçten çıkmayan `identityKey` (Ed25519, ham bayt).
/// Port `endpoint.url`'dedir. Dinleyici açılamazsa `.closed(code:reason:)` yayınlayıp
/// geri çekilmeyle yeniden dener.
actor DirectHubListener: RelayConnecting {
    static let maxControllers = 20
    /// Şifresi doğrulanmamış bağlantılar: toplam ve adres başına.
    static let maxPending = 16
    static let maxPendingPerAddress = 4
    /// Bağlantı kimlikleri bu önekle başlar; servis cevabı doğru kanala yollar.
    static let connectionPrefix = "direct-"
    static let portInUseReason = "port_in_use"
    static let listenFailedCode = 4100
    private static let controllerFrames: Set<String> = [
        "subscribe", "unsubscribe", "input", "prompt_respond", "chat_send", "command",
    ]
    private static let streamFrames: Set<String> = [
        "scrollback", "data", "chat", "chat_append", "chat_status", "prompt", "command_result",
    ]

    private struct Peer {
        let channel: DirectSecureChannel
        let address: String
        var requestId: String?
        var isAccepted = false
        var isClosing = false
    }

    private let attachTimeout: Duration
    private let handshakeTimeout: Duration
    private let acceptsAddress: @Sendable ([UInt8]) -> Bool
    private var listener: NWListener?
    private var identity: Curve25519.Signing.PrivateKey?
    private var hubId = ""
    private var name = ""
    private var port: UInt16 = 0
    private var generation = 0
    private var backoff = ReconnectBackoff(baseSeconds: 2, capSeconds: 30)
    private var retryTask: Task<Void, Never>?
    private var continuation: AsyncStream<RelayInbound>.Continuation?
    private var peers: [String: Peer] = [:]
    /// Şifre kapısına ulaşmamış bağlantılar (kimlik → adres).
    private var arriving: [String: String] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    /// controllerId'yi istemci kendisi söyler; yanlış şifre bu yüzden adres başına da sayılır.
    private var limiter = HubAttemptLimiter()
    /// Sonradan bağlanan controller'ın `welcome`'ı için son yayınlar.
    private var sessions: Any?
    private var projects: [String: Any] = [:]

    init(
        attachTimeout: Duration = .seconds(10), handshakeTimeout: Duration = .seconds(8),
        acceptsAddress: @escaping @Sendable ([UInt8]) -> Bool = LocalNetworkAddress.isLocal
    ) {
        self.attachTimeout = attachTimeout
        self.handshakeTimeout = handshakeTimeout
        self.acceptsAddress = acceptsAddress
    }

    static func endpoint(port: UInt16) -> RelayEndpoint {
        var components = URLComponents()
        components.scheme = "lumi-direct"
        components.host = "0.0.0.0"
        components.port = Int(port)
        // Bileşenler sabittir; URL her zaman kurulur.
        return RelayEndpoint(url: components.url ?? URL(fileURLWithPath: "/"), token: "")
    }

    /// Dinlenen port (testlerde `0` istenir, sistem seçer).
    var boundPort: UInt16? { listener?.port?.rawValue }

    // MARK: - RelayConnecting

    func inbound() -> AsyncStream<RelayInbound> {
        let (stream, continuation) = AsyncStream.makeStream(of: RelayInbound.self)
        self.continuation = continuation
        return stream
    }

    func start(endpoint: RelayEndpoint, hello: [String: Any]) {
        guard let raw = hello["identityKey"] as? Data,
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { return }
        identity = key
        hubId = hello["hubId"] as? String ?? ""
        name = hello["name"] as? String ?? "Mac"
        port = endpoint.url.port.flatMap { UInt16(exactly: $0) } ?? DirectHubAddress.defaultPort
        backoff.reset()
        listen()
    }

    func stop() {
        generation += 1
        retryTask?.cancel()
        retryTask = nil
        listener?.cancel()
        listener = nil
        for id in Array(peers.keys) { close(id, code: 4004, reason: "hub_offline") }
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        arriving.removeAll()
        sessions = nil
        projects = [:]
        continuation?.yield(.stateChanged(.disconnected))
    }

    func send(type: String, payload: [String: Any]) {
        switch type {
        case "attach_result": return resolveAttach(payload)
        case "revoke_controllers":
            for id in Array(peers.keys) { close(id, code: 4003, reason: "revoked") }
            return
        case "hub_update":
            if let name = payload["name"] as? String { self.name = name }
            return
        case "sessions": sessions = payload["sessions"]
        case "projects": projects = payload
        default:
            guard Self.streamFrames.contains(type) else { return }
        }
        if let to = payload["to"] as? String {
            guard let peer = peers[to], peer.isAccepted else { return }
            peer.channel.send(type: type, payload: payload)
            return
        }
        guard let data = RemoteProtocol.envelope(type: type, payload: payload) else { return }
        for peer in peers.values where peer.isAccepted { peer.channel.send(data) }
    }

    // MARK: - Dinleme

    private func listen() {
        generation += 1
        let current = generation
        listener?.cancel()
        continuation?.yield(.stateChanged(.connecting))
        let made: NWListener
        do {
            let parameters = DirectSocket.parameters()
            parameters.allowLocalEndpointReuse = true
            made = try NWListener(using: parameters, on: port == 0 ? .any : NWEndpoint.Port(integerLiteral: port))
        } catch {
            return listenFailed(error)
        }
        listener = made
        made.stateUpdateHandler = { [weak self] state in
            Task { await self?.listenerChanged(state, generation: current) }
        }
        made.newConnectionHandler = { [weak self] connection in
            Task { await self?.arrived(connection, generation: current) }
        }
        made.start(queue: DispatchQueue(label: "com.lumi.direct-listener"))
    }

    private func listenerChanged(_ state: NWListener.State, generation: Int) {
        guard generation == self.generation else { return }
        switch state {
        case .ready:
            backoff.reset()
            continuation?.yield(.stateChanged(.connected))
            // Servis relay `welcome`'ında yaptığı gibi güncel anlık görüntüleri yayınlar.
            continuation?.yield(.message(type: "welcome", payload: [:]))
        case .failed(let error), .waiting(let error):
            listenFailed(error)
        default:
            break
        }
    }

    private func listenFailed(_ error: Error) {
        generation += 1
        listener?.cancel()
        listener = nil
        for id in Array(peers.keys) { close(id, code: 4004, reason: "hub_offline") }
        rlog("direct: dinleyici açılamadı: \(error)")
        continuation?.yield(.stateChanged(.disconnected))
        continuation?.yield(.closed(code: Self.listenFailedCode, reason: Self.reason(for: error)))
        let delay = backoff.nextDelay()
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.listen()
        }
    }

    private static func reason(for error: Error) -> String {
        if case .posix(.EADDRINUSE)? = error as? NWError { return portInUseReason }
        return error.localizedDescription
    }

    // MARK: - Gelen bağlantı

    private func arrived(_ connection: NWConnection, generation: Int) {
        let bytes = Self.address(of: connection.endpoint)
        let address = bytes.map { $0.map(String.init).joined(separator: ".") } ?? ""
        let waiting = arriving.values.filter { $0 == address }.count
        guard generation == self.generation, let identity, let bytes, acceptsAddress(bytes),
              arriving.count < Self.maxPending, waiting < Self.maxPendingPerAddress else {
            connection.cancel()
            return
        }
        let id = Self.connectionPrefix + UUID().uuidString.lowercased()
        arriving[id] = address
        let socket = DirectSocket(connection)
        tasks[id] = Task { [weak self, handshakeTimeout] in
            await self?.serve(id, socket: socket, address: address, identity: identity, timeout: handshakeTimeout)
            socket.cancel()
            await self?.departed(id)
        }
    }

    private func serve(
        _ id: String, socket: DirectSocket, address: String, identity: Curve25519.Signing.PrivateKey, timeout: Duration
    ) async {
        // Yarım açık / susan bağlantı bekleme yuvasını tutmasın.
        let deadline = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { socket.cancel() }
        }
        defer { deadline.cancel() }
        do {
            try await socket.open(timeout: timeout)
            let hello = try await socket.receive(maxLength: 256)
            let (reply, keys) = try DirectHubCrypto.accept(clientHello: hello, identity: identity)
            socket.send(reply)
            let channel = DirectSecureChannel(socket: socket, keys: keys)
            channel.send(type: "identity", payload: ["hubId": hubId, "name": name])
            let first = try await channel.receive()
            deadline.cancel()
            guard requestAttach(id, channel: channel, address: address, hello: first) else { return }
            while !Task.isCancelled {
                forward(try await channel.receive(), from: id)
            }
        } catch {
            // Kopma, bozuk çerçeve ya da süre aşımı: bağlantı kapanır, temizliği `departed` yapar.
        }
    }

    private func requestAttach(_ id: String, channel: DirectSecureChannel, address: String, hello: Data) -> Bool {
        guard arriving[id] != nil, let (type, payload) = RemoteProtocol.decode(hello), type == "hello",
              payload["role"] as? String == "controller",
              let controllerId = payload["controllerId"] as? String, (8...128).contains(controllerId.count),
              let password = (payload["attach"] as? [String: Any])?["password"] as? String else { return false }
        var peer = Peer(channel: channel, address: address)
        guard !limiter.isLocked(address, now: Date()) else {
            peers[id] = peer
            close(id, code: 4003, reason: "locked")
            return true
        }
        let requestId = UUID().uuidString
        peer.requestId = requestId
        peers[id] = peer
        let controllerName = String((payload["name"] as? String ?? "").prefix(64))
        continuation?.yield(.message(type: "attach_request", payload: [
            "requestId": requestId, "connectionId": id, "controllerId": controllerId,
            "controllerName": controllerName, "password": password,
        ]))
        Task { [attachTimeout] in
            try? await Task.sleep(for: attachTimeout)
            self.attachExpired(id)
        }
        return true
    }

    private func attachExpired(_ id: String) {
        guard let peer = peers[id], !peer.isAccepted else { return }
        close(id, code: 4005, reason: "attach_timeout")
    }

    private func resolveAttach(_ payload: [String: Any]) {
        guard let requestId = payload["requestId"] as? String,
              let (id, peer) = peers.first(where: { $0.value.requestId == requestId }), !peer.isClosing else { return }
        peers[id]?.requestId = nil
        guard payload["ok"] as? Bool == true else {
            let reason = payload["error"] as? String ?? "unauthorized"
            if reason == "wrong_password" { limiter.recordFailure(peer.address, now: Date()) }
            return close(id, code: 4003, reason: reason)
        }
        guard peers.values.filter(\.isAccepted).count < Self.maxControllers else {
            // Servis bağlantıyı listeye yazdı; ayrıldığını `departed` bildirir.
            return close(id, code: 4003, reason: "hub_full")
        }
        limiter.recordSuccess(peer.address)
        arriving[id] = nil
        peers[id]?.isAccepted = true
        peer.channel.acceptLargeFrames()
        peer.channel.send(type: "welcome", payload: [
            "sessions": sessions ?? [Any](), "projects": projects["projects"] ?? [Any](),
            "others": projects["others"] ?? [Any](), "addable": projects["addable"] ?? [Any](),
            "looseLocations": projects["looseLocations"] ?? [Any](), "display": projects["display"] ?? [String: Any](),
            "hub": ["hubId": hubId, "name": name], "connectionId": id,
        ])
    }

    private func forward(_ data: Data, from id: String) {
        guard let peer = peers[id], !peer.isClosing, let (type, payload) = RemoteProtocol.decode(data) else { return }
        if type == "ping" { return peer.channel.send(type: "pong", payload: [:]) }
        guard peer.isAccepted, Self.controllerFrames.contains(type) else { return }
        var forwarded = payload
        forwarded["from"] = id
        continuation?.yield(.message(type: type, payload: forwarded))
    }

    /// Neden karşı tarafa şifreli `close` zarfıyla söylenir, sonra soket kapanır.
    private func close(_ id: String, code: Int, reason: String) {
        guard let peer = peers[id], !peer.isClosing else { return }
        peers[id]?.isClosing = true
        peers[id]?.isAccepted = false
        peer.channel.send(type: "close", payload: ["code": code, "reason": reason])
        peer.channel.socket.finish()
        // Servis kanal kapanışında listeyi kendi boşaltır; tek kopuş ona burada bildirilir.
        continuation?.yield(.message(type: "controller_left", payload: ["from": id]))
    }

    private func departed(_ id: String) {
        tasks[id] = nil
        arriving[id] = nil
        guard let peer = peers.removeValue(forKey: id), !peer.isClosing else { return }
        continuation?.yield(.message(type: "controller_left", payload: ["from": id]))
    }

    private static func address(of endpoint: NWEndpoint) -> [UInt8]? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address): return [UInt8](address.rawValue)
        case .ipv6(let address):
            let bytes = [UInt8](address.rawValue)
            // IPv4-eşlemeli adres IPv4 sayılır: kilit iki yazımla aşılamaz.
            return address.asIPv4.map { [UInt8]($0.rawValue) } ?? bytes
        default: return nil
        }
    }
}
