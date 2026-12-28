import CryptoKit
import Foundation
import LumiKit
import LumiTestSupport
import Network
import Testing
@testable import LumiRemote

// Yerel ağdaki hub'lara adresle bağlanma (karar 216) — gerçek loopback soketleriyle.

private let hubPassword = "çok-gizli-şifre-42"

/// Hub tarafı: gerçek `RemoteService` + gerçek dinleyici, relay kanalı sahte.
@MainActor
private final class HubSide {
    let relay = FakeRelayConnection()
    let keychain: FakeKeychain
    let terminal = FakeTerminalServicing()
    let service: RemoteService
    let port: UInt16
    var address: DirectHubAddress { DirectHubAddress(host: "127.0.0.1", port: port) }

    init(name: String, port: UInt16? = nil, keychain: FakeKeychain = FakeKeychain(), withServer: Bool = false,
         directEnabled: Bool = true, password: String? = hubPassword) async throws {
        self.keychain = keychain
        self.port = try port ?? freePort()
        if let password { try await RemoteHubSecrets(keychain: keychain).setPassword(password) }
        let paths = LumiPaths(mode: .development, homeDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("lumi-direct-test-\(UUID().uuidString)"))
        try paths.ensureDirectoriesExist()
        let json: [String: Any] = [
            "enabled": false, "token": "tok", "hubId": "hub-\(name)", "hubName": name,
            "relayUrl": withServer ? "wss://test.invalid" : "", "serverToken": withServer ? "server-token" : "",
            "hubEnabled": withServer, "directEnabled": directEnabled, "directPort": Int(self.port),
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: paths.remoteFile)
        terminal.metas = [TerminalMeta(id: TerminalID(), name: "T", repoPath: "/repo/\(name)", createdAt: Date())]
        service = RemoteService(
            paths: paths, terminal: terminal, repos: FakeRepoService(),
            connection: FakeRelayConnection(), hubConnection: relay,
            hubSecrets: RemoteHubSecrets(keychain: keychain),
            chatSource: FakeChatTranscriptSource(events: []), config: FakeConfigService())
        await service.start()
        if directEnabled, password != nil { try await eventually { self.service.directStatus.isListening } }
    }

    var sessionId: String { terminal.metas[0].id.description }

    func stop() async {
        service.stop()
        try? await eventually { !self.service.running }
    }
}

/// Controller tarafı: gerçek `RemoteControllerService`; sunucu bağlantıları sahte.
@MainActor
private final class ControllerSide {
    let keychain = FakeKeychain()
    private(set) var relays: [FakeRelayConnection] = []
    private(set) var saved: [DirectHub] = []
    private(set) var service: RemoteControllerService!

    init(saved: [DirectHub] = []) {
        service = RemoteControllerService(keychain: keychain, network: SilentNetwork()) { [unowned self] in
            let relay = FakeRelayConnection()
            self.relays.append(relay)
            return relay
        }
        service.onDirectHubsChanged = { [unowned self] in self.saved = $0 }
        configure(server: nil)
        service.loadDirectHubs(saved)
    }

    func configure(server: String?) {
        service.configure(
            endpoint: server.flatMap { RelayEndpoint(url: $0, token: "server-token") },
            identity: RemoteControllerIdentity(controllerId: "me-install", name: "Laptop", ownHubId: "me-install"))
    }

    func connect(_ hub: HubSide, password: String? = hubPassword, remember: Bool = false) async throws -> String {
        let id = await service.addDirectHub(address: hub.address, name: "").id
        await service.connect(hubId: id, password: password, remember: remember)
        return id
    }

    func waitConnected(_ id: String) async throws {
        try await eventually { self.service.linkState(id) == .connected }
    }
}

private struct SilentNetwork: NetworkPathSignaling {
    func changes() -> AsyncStream<Void> { AsyncStream { _ in } }
}

@MainActor
@Suite(.serialized)
struct DirectHubEndToEndTests {
    @Test func addingLearnsTheHubAndTheRightPasswordConnectsWithoutAServer() async throws {
        let hub = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let added = await me.service.addDirectHub(address: hub.address, name: "")
        #expect(added.name == "Build Mac")
        #expect(added.isOnline)
        // İki Mac'te aynı parmak izi görünür.
        #expect(added.fingerprint != nil && added.fingerprint == hub.service.directStatus.fingerprint)

        await me.service.connect(hubId: added.id, password: hubPassword, remember: false)
        try await me.waitConnected(added.id)
        try await eventually { me.service.snapshot(added.id)?.sessions.map(\.id) == [hub.sessionId] }
        #expect(hub.service.hubControllers.map(\.name) == ["Laptop"])
        #expect(me.relays.isEmpty)

        me.service.sendInput(hubId: added.id, sessionId: hub.sessionId, data: Data("ls\n".utf8))
        try await eventually { !hub.terminal.writtenInput.isEmpty }

        me.service.disconnect(hubId: added.id)
        try await eventually { hub.service.hubControllers.isEmpty }
        await hub.stop()
    }

    @Test func wrongPasswordIsRejectedAndRepeatedFailuresLockTheAddress() async throws {
        let hub = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let id = try await me.connect(hub, password: "yanlış")
        try await eventually { me.service.linkState(id) == .rejected(reason: "wrong_password") }
        #expect(hub.service.hubControllers.isEmpty)
        for _ in 1..<HubAttemptLimiter.maxFailures {
            // Her deneme başka bir controllerId ile: kilit adrese bağlıdır.
            me.service.configure(endpoint: nil, identity: RemoteControllerIdentity(
                controllerId: "me-\(UUID().uuidString)", name: "Laptop", ownHubId: "x"))
            await me.service.connect(hubId: id, password: "yanlış", remember: false)
            try await eventually { me.service.linkState(id) == .rejected(reason: "wrong_password") }
        }
        await me.service.connect(hubId: id, password: hubPassword, remember: false)
        try await eventually { me.service.linkState(id) == .rejected(reason: "locked") }
        await hub.stop()
    }

    @Test func aHubWithAnotherKeyIsRefusedAndNeverSeesThePassword() async throws {
        let original = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let id = try await me.connect(original, remember: true)
        try await me.waitConnected(id)
        let pinned = me.service.hubs.first?.fingerprint
        #expect(pinned != nil)
        me.service.disconnect(hubId: id)
        await original.stop()

        // Aynı adreste başka kimlikli bir Mac; şifresi de aynı olsa bağlanılmaz.
        let impostor = try await HubSide(name: "Build Mac", port: original.port)
        await me.service.connect(hubId: id, password: nil, remember: false)
        try await eventually { me.service.linkState(id) == .rejected(reason: "key_changed") }
        #expect(impostor.service.hubControllers.isEmpty)
        // Hatırlanan şifre durur, sabitlenen anahtar değişmez.
        #expect(await me.service.hasRememberedPassword(hubId: id))
        #expect(me.service.hubs.first?.fingerprint == pinned)
        #expect(impostor.service.directStatus.fingerprint != pinned)
        await impostor.stop()
    }

    @Test func aPasswordGivenBeforeTheKeyIsKnownIsNotSent() async throws {
        let port = try freePort(), me = ControllerSide()
        // Hub kapalıyken eklenir: kimliği öğrenilemez.
        let added = await me.service.addDirectHub(address: DirectHubAddress(host: "127.0.0.1", port: port), name: "")
        #expect(!added.isOnline && added.fingerprint == nil)
        let hub = try await HubSide(name: "Build Mac", port: port)
        await me.service.connect(hubId: added.id, password: hubPassword, remember: false)
        try await eventually { me.service.linkState(added.id) == .rejected(reason: "confirm_key") }
        #expect(me.service.hubs.first?.fingerprint == hub.service.directStatus.fingerprint)
        await me.service.connect(hubId: added.id, password: hubPassword, remember: false)
        try await me.waitConnected(added.id)
        await hub.stop()
    }

    @Test func twoDirectHubsAndTheServerLiveAtOnceAndFailSeparately() async throws {
        let a = try await HubSide(name: "A"), b = try await HubSide(name: "B"), me = ControllerSide()
        me.configure(server: "wss://test.invalid")
        try await eventually { me.relays.count == 1 }
        await me.relays[0].waitForStart()
        await me.relays[0].injectInbound(type: "hubs", payload: ["hubs": [["hubId": "relayed", "name": "R", "online": true]]])
        try await eventually { me.service.hubs.map(\.id) == ["relayed"] }
        await me.service.connect(hubId: "relayed", password: "pw", remember: false)
        await me.relays[1].injectInbound(type: "welcome", payload: ["sessions": []])
        try await me.waitConnected("relayed")
        let idA = try await me.connect(a), idB = try await me.connect(b)
        try await me.waitConnected(idA)
        try await me.waitConnected(idB)
        #expect(me.service.linkState("relayed") == .connected)

        // Directory'nin yeni listesi adresle eklenenleri silmez.
        await me.relays[0].injectInbound(type: "hubs", payload: ["hubs": []])
        try await eventually { me.service.hubs.map(\.id) == [idA, idB] }

        await a.stop()
        try await eventually { me.service.linkState(idA) != .connected }
        #expect(me.service.linkState(idB) == .connected)
        #expect(me.service.linkState("relayed") == .connected)

        // Sunucu değişince yalnız sunucudan geçen bağlantı düşer.
        me.configure(server: "wss://other.invalid")
        try await eventually { me.service.linkState("relayed") == .disconnected }
        #expect(me.service.linkState(idB) == .connected)
        me.service.sendInput(hubId: idB, sessionId: b.sessionId, data: Data("x".utf8))
        try await eventually { !b.terminal.writtenInput.isEmpty }
        await b.stop()
    }

    @Test func aReturningHubIsReconnectedWithTheSamePassword() async throws {
        let first = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let id = try await me.connect(first)
        try await me.waitConnected(id)
        await first.stop()
        try await eventually { me.service.linkState(id) == .waitingForHub }
        let again = try await HubSide(name: "Build Mac", port: first.port, keychain: first.keychain)
        try await eventually(within: 10) { me.service.linkState(id) == .connected }
        await again.stop()
    }

    @Test func relayAndDirectControllersOfOneHubAreIndependent() async throws {
        let hub = try await HubSide(name: "Build Mac", withServer: true), me = ControllerSide()
        let id = try await me.connect(hub)
        try await me.waitConnected(id)
        await hub.relay.injectInbound(type: "attach_request", payload: [
            "requestId": "r1", "connectionId": "relay-conn", "controllerId": "ctrl-0001",
            "controllerName": "Office", "password": hubPassword,
        ])
        try await eventually { hub.service.hubControllers.count == 2 }

        // Komut cevabı yalnız soran kanala gider.
        let reading = try? await me.service.readTerminal(hubId: id, sessionId: hub.sessionId)
        #expect(reading != nil)
        #expect(await hub.relay.count(type: "command_result") == 0)

        // Sunucu kopar: yerel ağdaki kalır.
        await hub.relay.injectState(.disconnected)
        try await eventually { hub.service.hubControllers.map(\.name) == ["Laptop"] }
        #expect(me.service.linkState(id) == .connected)

        // Yerel kopar: sunucudaki kalır.
        await hub.relay.injectInbound(type: "attach_request", payload: [
            "requestId": "r2", "connectionId": "relay-conn-2", "controllerId": "ctrl-0001",
            "controllerName": "Office", "password": hubPassword,
        ])
        try await eventually { hub.service.hubControllers.count == 2 }
        me.service.disconnect(hubId: id)
        try await eventually { hub.service.hubControllers.map(\.name) == ["Office"] }
        await hub.stop()
    }

    @Test func megabyteFramesPassBothWaysAndThePasswordNeverAppearsOnTheWire() async throws {
        let hub = try await HubSide(name: "Build Mac")
        let tap = try await WireTap(target: hub.port), me = ControllerSide()
        let id = await me.service.addDirectHub(
            address: DirectHubAddress(host: "127.0.0.1", port: tap.port), name: "").id
        await me.service.connect(hubId: id, password: hubPassword, remember: false)
        try await me.waitConnected(id)
        let marker = "TERMINAL-CONTENT-MARKER"
        let big = Data((marker + String(repeating: "x", count: 1_000_000)).utf8)
        me.service.sendInput(hubId: id, sessionId: hub.sessionId, data: big)
        try await eventually { hub.terminal.writtenInput.values.contains(big) }

        hub.terminal.scrollback = (big, 80, 24)
        let output = me.service.terminalOutput(hubId: id, sessionId: hub.sessionId)
        var received: Data?
        for await chunk in output where chunk.isSnapshot {
            received = chunk.data
            break
        }
        #expect(received == big)

        let wire = tap.bytes
        #expect(wire.count > 2_000_000)
        for secret in [hubPassword, marker, Data(marker.utf8).base64EncodedString(), "attach", "Laptop", "Build Mac"] {
            #expect(wire.range(of: Data(secret.utf8)) == nil, "düz metin gitti: \(secret)")
        }
        tap.stop()
        await hub.stop()
    }

    @Test func listenerStaysClosedWhenOffOrWithoutAPassword() async throws {
        let off = try await HubSide(name: "Off", directEnabled: false)
        #expect(await DirectHubConnection.identify(off.address) == nil)
        let open = try await HubSide(name: "NoPassword", password: nil)
        #expect(!open.service.directStatus.isListening)
        #expect(await DirectHubConnection.identify(open.address) == nil)
        await off.stop()
        await open.stop()
    }

    @Test func aBusyPortIsReportedAndRecovers() async throws {
        let first = try await HubSide(name: "First")
        let second = try await HubSide(name: "Second", directEnabled: false)
        await second.service.setDirectSharing(enabled: true, port: first.port)
        try await eventually { second.service.directStatus.issue == .portInUse }
        await first.stop()
        try await eventually(within: 10) { second.service.directStatus.isListening }
        #expect(second.service.directStatus.issue == nil)
        await second.stop()
    }

    @Test func changingThePasswordDropsDirectControllers() async throws {
        let hub = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let id = try await me.connect(hub)
        try await me.waitConnected(id)
        try await hub.service.setHubPassword("yeni")
        try await eventually(within: 10) {
            if case .rejected = me.service.linkState(id) { return true }
            return false
        }
        await hub.stop()
    }

    @Test func savedHubsAreLoadedPersistedAndRemoved() async throws {
        let hub = try await HubSide(name: "Build Mac"), me = ControllerSide()
        let id = try await me.connect(hub, remember: true)
        try await me.waitConnected(id)
        me.service.renameDirectHub(id, name: "Ofis")
        let entry = try #require(me.saved.first)
        #expect(entry.customName == "Ofis" && entry.hubName == "Build Mac" && entry.pinnedKey != nil)
        #expect(me.service.linkState(id) == .connected)

        // Yeniden açılış: kayıttan gelen hub aynı kimlikle bağlanır.
        let restarted = ControllerSide(saved: me.saved)
        #expect(restarted.service.hubs.map(\.name) == ["Ofis"])
        await restarted.service.connect(hubId: id, password: hubPassword, remember: false)
        try await restarted.waitConnected(id)

        await me.service.removeDirectHub(id)
        #expect(me.saved.isEmpty && me.service.hubs.isEmpty)
        #expect(!(await me.service.hasRememberedPassword(hubId: id)))
        await hub.stop()
    }

    @Test func addressesOutsideTheLocalNetworkAreRefused() async throws {
        let listener = DirectHubListener(acceptsAddress: { _ in false })
        let port = try freePort()
        _ = await listener.inbound()
        await listener.start(endpoint: DirectHubListener.endpoint(port: port), hello: [
            "hubId": "h", "name": "H", "identityKey": Curve25519.Signing.PrivateKey().rawRepresentation,
        ])
        try await Task.sleep(for: .milliseconds(200))
        #expect(await DirectHubConnection.identify(DirectHubAddress(host: "127.0.0.1", port: port)) == nil)
        await listener.stop()
    }

    /// Konuşmayan bağlantılar bekleme yuvalarını süresiz tutmaz.
    @Test func silentConnectionsAreLimitedAndTimeOut() async throws {
        let listener = DirectHubListener(handshakeTimeout: .milliseconds(600))
        let port = try freePort()
        _ = await listener.inbound()
        await listener.start(endpoint: DirectHubListener.endpoint(port: port), hello: [
            "hubId": "h", "name": "H", "identityKey": Curve25519.Signing.PrivateKey().rawRepresentation,
        ])
        try await Task.sleep(for: .milliseconds(200))
        let address = DirectHubAddress(host: "127.0.0.1", port: port)
        let silent = (0..<DirectHubListener.maxPendingPerAddress).map { _ in
            NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: port), using: .tcp)
        }
        for connection in silent { connection.start(queue: .global()) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await DirectHubConnection.identify(address) == nil)
        try await Task.sleep(for: .milliseconds(900))
        #expect(await DirectHubConnection.identify(address)?.hubId == "h")
        for connection in silent { connection.cancel() }
        await listener.stop()
    }
}

struct DirectHubCryptoTests {
    @Test func bothSidesDeriveTheSameKeysPerDirection() throws {
        let (client, server) = try session()
        var c = client, s = server
        #expect(try s.opener.open(c.sealer.seal(Data("merhaba".utf8))) == Data("merhaba".utf8))
        #expect(try c.opener.open(s.sealer.seal(Data("selam".utf8))) == Data("selam".utf8))
    }

    @Test func tamperedReplayedAndReflectedFramesAreRejected() throws {
        let (client, server) = try session()
        var c = client, s = server
        let frame = try c.sealer.seal(Data("rm -rf".utf8))
        var tampered = frame
        tampered[tampered.startIndex] ^= 1
        #expect(throws: (any Error).self) { try s.opener.open(tampered) }
        _ = try s.opener.open(frame)
        #expect(throws: (any Error).self) { try s.opener.open(frame) }
        #expect(throws: (any Error).self) { try c.opener.open(frame) }
    }

    @Test func aForgedOrDifferentIdentityIsRejected() throws {
        let hub = Curve25519.Signing.PrivateKey(), ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let hello = DirectHubCrypto.clientHello(ephemeral)
        let (reply, _) = try DirectHubCrypto.accept(clientHello: hello, identity: hub)
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        #expect(throws: DirectHubCrypto.Failure.keyChanged) {
            try DirectHubCrypto.finish(clientHello: hello, ephemeral: ephemeral, reply: reply, pinnedKey: other)
        }
        // Araya giren kendi geçici anahtarını koyup hub'ın imzasını taşıyamaz.
        var forged = reply
        forged.replaceSubrange(0..<32, with: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        #expect(throws: DirectHubCrypto.Failure.badSignature) {
            try DirectHubCrypto.finish(clientHello: hello, ephemeral: ephemeral, reply: forged, pinnedKey: nil)
        }
        // Başka bir el sıkışmanın cevabı yeniden oynatılamaz.
        let fresh = Curve25519.KeyAgreement.PrivateKey()
        #expect(throws: DirectHubCrypto.Failure.badSignature) {
            try DirectHubCrypto.finish(
                clientHello: DirectHubCrypto.clientHello(fresh), ephemeral: fresh, reply: reply, pinnedKey: nil)
        }
    }

    private func session() throws -> (DirectHubCrypto.SessionKeys, DirectHubCrypto.SessionKeys) {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let hello = DirectHubCrypto.clientHello(ephemeral)
        let (reply, hubKeys) = try DirectHubCrypto.accept(clientHello: hello, identity: Curve25519.Signing.PrivateKey())
        return (try DirectHubCrypto.finish(clientHello: hello, ephemeral: ephemeral, reply: reply, pinnedKey: nil).keys, hubKeys)
    }
}

struct DirectHubConfigTests {
    @Test func fieldsRoundTripAndKeepUnknownKeys() async throws {
        let paths = LumiPaths(mode: .development, homeDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("lumi-direct-config-\(UUID().uuidString)"))
        try paths.ensureDirectoriesExist()
        let raw = #"{"token":"t","directHubs":[{"id":"a","address":"192.168.1.20","future":7},{"id":"bad","address":"no:pe:"},"x"]}"#
        try Data(raw.utf8).write(to: paths.remoteFile)
        let service = RemoteConfigService(paths: paths)
        var config = await service.load()
        #expect(!config.directEnabled && config.directPort == DirectHubAddress.defaultPort)
        #expect(config.directHubs == [DirectHub(id: "a", address: DirectHubAddress(host: "192.168.1.20"))])

        config.directEnabled = true
        config.directPort = 50_000
        config.directHubs[0].pinnedKey = "a2V5"
        config.directHubs.append(DirectHub(id: "b", address: DirectHubAddress(host: "fd00::1", port: 5), customName: "IPv6"))
        await service.save(config)
        #expect(await service.load() == config)
        let dict = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: paths.remoteFile)) as? [String: Any])
        #expect((dict["directHubs"] as? [[String: Any]])?.first?["future"] as? Int == 7)
    }
}

// MARK: - Yardımcılar

private extension FakeRelayConnection {
    func waitForStart() async {
        while startCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
    }
}

@MainActor
private func eventually(within seconds: Double = 5, _ condition: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        guard Date() < deadline else {
            Issue.record("koşul \(seconds) sn içinde sağlanmadı")
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// Sistemin verdiği boş bir port.
private func freePort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let status = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
        }
    }
    try #require(status == 0)
    return UInt16(bigEndian: address.sin_port)
}

/// Araya girip iki yöndeki bütün baytları kaydeden TCP vekili.
private final class WireTap: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener
    private let lock = NSLock()
    private var recorded = Data()
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "wire-tap")

    var bytes: Data { lock.withLock { recorded } }

    init(target: UInt16) async throws {
        port = try freePort()
        listener = try NWListener(using: .tcp, on: NWEndpoint.Port(integerLiteral: port))
        listener.newConnectionHandler = { [weak self] incoming in
            guard let self else { return }
            let outgoing = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: target), using: .tcp)
            self.lock.withLock { self.connections += [incoming, outgoing] }
            incoming.start(queue: self.queue)
            outgoing.start(queue: self.queue)
            self.pump(incoming, outgoing)
            self.pump(outgoing, incoming)
        }
        listener.start(queue: queue)
        try await Task.sleep(for: .milliseconds(200))
    }

    private func pump(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self, let data, !data.isEmpty else {
                to.cancel()
                return
            }
            self.lock.withLock { self.recorded += data }
            to.send(content: data, completion: .contentProcessed { _ in })
            if error == nil, !isComplete { self.pump(from, to) }
        }
    }

    func stop() {
        listener.cancel()
        for connection in lock.withLock({ connections }) { connection.cancel() }
    }
}
