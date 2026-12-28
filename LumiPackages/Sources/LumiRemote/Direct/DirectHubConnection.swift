import CryptoKit
import Foundation
import LumiKit
import Network

/// Hub'ın şifreli el sıkışmada kanıtladığı kimlik.
struct DirectHubIdentity: Sendable, Equatable {
    /// Ed25519 açık anahtarı (ham).
    let publicKey: Data
    let hubId: String
    let name: String
}

/// Controller'ın adresle eklenmiş bir hub'a bağlantısı (karar 216): tek deneme.
///
/// Şifre ancak hub sabitlenen anahtarını kanıtladıktan sonra, şifreli kanaldan gider.
/// Sabitlenmiş anahtar yoksa kimlik bildirilir ve şifre GÖNDERİLMEDEN `confirm_key` ile
/// kapanır. Kopunca `4004` yayınlar; yeniden denemenin zamanını servis seçer.
actor DirectHubConnection: RelayConnecting {
    static let confirmKeyReason = "confirm_key"
    static let keyChangedReason = "key_changed"
    static let ownHubReason = "own_hub"
    static let handshakeTimeout: Duration = .seconds(10)

    private let address: DirectHubAddress
    private let pinnedKey: @MainActor @Sendable () -> Data?
    private let onIdentity: @MainActor @Sendable (DirectHubIdentity) -> Void
    private var continuation: AsyncStream<RelayInbound>.Continuation?
    private var channel: DirectSecureChannel?
    private var task: Task<Void, Never>?

    init(
        address: DirectHubAddress,
        pinnedKey: @escaping @MainActor @Sendable () -> Data?,
        onIdentity: @escaping @MainActor @Sendable (DirectHubIdentity) -> Void
    ) {
        self.address = address
        self.pinnedKey = pinnedKey
        self.onIdentity = onIdentity
    }

    func inbound() -> AsyncStream<RelayInbound> {
        let (stream, continuation) = AsyncStream.makeStream(of: RelayInbound.self)
        self.continuation = continuation
        return stream
    }

    func start(endpoint: RelayEndpoint, hello: [String: Any]) {
        task?.cancel()
        channel?.socket.cancel()
        channel = nil
        guard let data = RemoteProtocol.envelope(type: "hello", payload: hello) else { return }
        let ownId = hello["controllerId"] as? String
        // Bu denemenin olayları kendi akışına gider: iptal edilen deneme yenisine yazamaz.
        let output = continuation
        output?.yield(.stateChanged(.connecting))
        task = Task { [weak self] in await self?.run(hello: data, ownId: ownId, output: output) }
    }

    func stop() {
        task?.cancel()
        task = nil
        channel?.socket.cancel()
        channel = nil
        continuation?.yield(.stateChanged(.disconnected))
    }

    func send(type: String, payload: [String: Any]) {
        channel?.send(type: type, payload: payload)
    }

    private func run(hello: Data, ownId: String?, output: AsyncStream<RelayInbound>.Continuation?) async {
        var code = 4004, reason = "hub_offline"
        do {
            let pin = await pinnedKey()
            let (channel, identity) = try await Self.handshake(address: address, pinnedKey: pin)
            defer { channel.socket.cancel() }
            guard !Task.isCancelled else { return }
            if identity.hubId == ownId {
                (code, reason) = (4003, Self.ownHubReason)
            } else {
                await onIdentity(identity)
                if pin == nil {
                    (code, reason) = (4003, Self.confirmKeyReason)
                } else {
                    guard !Task.isCancelled else { return }
                    self.channel = channel
                    channel.acceptLargeFrames()
                    channel.send(hello)
                    (code, reason) = try await receive(on: channel, output: output)
                }
            }
        } catch DirectHubCrypto.Failure.keyChanged {
            (code, reason) = (4003, Self.keyChangedReason)
        } catch {
            // Ulaşılamadı, koptu ya da bozuk çerçeve: hub çevrimdışı sayılır.
        }
        guard !Task.isCancelled else { return }
        channel = nil
        output?.yield(.stateChanged(.disconnected))
        output?.yield(.closed(code: code, reason: reason))
    }

    private func receive(
        on channel: DirectSecureChannel, output: AsyncStream<RelayInbound>.Continuation?
    ) async throws -> (Int, String) {
        while true {
            let data = try await channel.receive()
            guard !Task.isCancelled else { throw CancellationError() }
            guard let (type, payload) = RemoteProtocol.decode(data) else { continue }
            if type == "close" {
                return (payload["code"] as? Int ?? 4004, payload["reason"] as? String ?? "hub_offline")
            }
            if type == "welcome" { output?.yield(.stateChanged(.connected)) }
            output?.yield(.message(type: type, payload: payload))
        }
    }

    /// Şifre göndermeden hub'ın kim olduğunu öğrenir; ulaşılamıyorsa `nil`.
    static func identify(_ address: DirectHubAddress) async -> DirectHubIdentity? {
        guard let (channel, identity) = try? await handshake(address: address, pinnedKey: nil) else { return nil }
        channel.socket.cancel()
        return identity
    }

    private static func handshake(
        address: DirectHubAddress, pinnedKey: Data?
    ) async throws -> (DirectSecureChannel, DirectHubIdentity) {
        let socket = DirectSocket(NWConnection(
            host: NWEndpoint.Host(address.host), port: NWEndpoint.Port(integerLiteral: address.port),
            using: DirectSocket.parameters()))
        let deadline = Task {
            try? await Task.sleep(for: handshakeTimeout)
            if !Task.isCancelled { socket.cancel() }
        }
        defer { deadline.cancel() }
        do {
            try await socket.open(timeout: handshakeTimeout)
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let hello = DirectHubCrypto.clientHello(ephemeral)
            socket.send(hello)
            let reply = try await socket.receive(maxLength: 256)
            let (key, keys) = try DirectHubCrypto.finish(
                clientHello: hello, ephemeral: ephemeral, reply: reply, pinnedKey: pinnedKey)
            let channel = DirectSecureChannel(socket: socket, keys: keys)
            let data = try await channel.receive()
            guard let (type, payload) = RemoteProtocol.decode(data), type == "identity",
                  let hubId = payload["hubId"] as? String, let name = payload["name"] as? String else {
                throw DirectHubCrypto.Failure.malformed
            }
            return (channel, DirectHubIdentity(publicKey: key, hubId: hubId, name: String(name.prefix(64))))
        } catch {
            socket.cancel()
            throw error
        }
    }
}
