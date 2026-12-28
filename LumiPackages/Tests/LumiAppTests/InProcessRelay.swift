import Foundation
import LumiKit
import LumiRemote

/// Relay'in hub kanalının (`RelayServer/src/hubs.ts`) süreç içi eşi: aynı frame izin
/// listesi ve 1 MB sınırı, frame'ler JSON'dan geçer. Gecikme eklenebilir.
actor InProcessRelay {
    static let hubFrames: Set = [
        "sessions", "repos", "projects", "usage",
        "scrollback", "data", "chat", "chat_append", "chat_status", "prompt", "command_result",
    ]
    static let controllerFrames: Set = ["subscribe", "unsubscribe", "input", "prompt_respond", "chat_send", "command"]

    private var hub: InProcessRelayConnection?
    private var hubID = ""
    private var controllers: [String: InProcessRelayConnection] = [:]
    private var cached: [String: Any] = [:]
    private(set) var largestFrame = 0
    private(set) var droppedTypes: Set<String> = []
    /// Hub'a giden komut gövdeleri (sızıntı ve sıra denetimleri).
    private(set) var commands: [String] = []

    func hello(_ json: Data, from connection: InProcessRelayConnection) async {
        guard let hello = Self.object(json) else { return }
        if hello["role"] as? String == "hub" {
            hub = connection
            hubID = hello["hubId"] as? String ?? ""
            await connection.deliver("welcome", Self.json(["controllerCount": 0]))
        } else if let attach = hello["attach"] as? [String: Any] {
            let id = UUID().uuidString
            controllers[id] = connection
            await connection.setID(id)
            await hub?.deliver("attach_request", Self.json([
                "requestId": id, "connectionId": id, "controllerId": "controller-1", "controllerName": "Laptop",
                "password": attach["password"] as? String ?? "",
            ]))
        } else {
            await connection.deliver("hubs", Self.json(["hubs": [["hubId": hubID, "name": "Build Mac", "online": true]]]))
        }
    }

    func frame(_ type: String, _ json: Data, from connection: InProcessRelayConnection) async {
        largestFrame = max(largestFrame, json.count)
        guard json.count < 1_048_576, var payload = Self.object(json) else { return }
        if connection === hub {
            if type == "attach_result", let id = payload["requestId"] as? String {
                guard payload["ok"] as? Bool == true else { return }
                await controllers[id]?.deliver("welcome", Self.json(cached))
                return
            }
            guard Self.hubFrames.contains(type) else { droppedTypes.insert(type); return }
            if type == "sessions" || type == "projects" { cached.merge(payload) { $1 } }
            let targets = (payload["to"] as? String).map { controllers[$0].map { [$0] } ?? [] } ?? Array(controllers.values)
            for target in targets { await target.deliver(type, json) }
        } else if let id = await connection.id, Self.controllerFrames.contains(type) {
            if type == "command" { commands.append(String(decoding: json, as: UTF8.self)) }
            payload["from"] = id
            await hub?.deliver(type, Self.json(payload))
        }
    }

    /// Controller'ın soketi koptu: hub haber alır.
    func dropControllers() async {
        for (id, connection) in controllers {
            await connection.interrupt()
            await hub?.deliver("controller_left", Self.json(["from": id]))
        }
        controllers = [:]
    }

    static func json(_ object: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }
    static func object(_ data: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: data) as? [String: Any] }
}

actor InProcessRelayConnection: RelayConnecting {
    private let relay: InProcessRelay
    private let latency: Duration
    private var continuation: AsyncStream<RelayInbound>.Continuation?
    private var outbox: AsyncStream<(String, Data)>.Continuation?
    private var hello = Data()
    private(set) var id: String?

    init(relay: InProcessRelay, latency: Duration = .zero) {
        self.relay = relay
        self.latency = latency
    }

    func setID(_ id: String) { self.id = id }

    func inbound() -> AsyncStream<RelayInbound> {
        let (stream, continuation) = AsyncStream.makeStream(of: RelayInbound.self)
        self.continuation = continuation
        return stream
    }

    func start(endpoint: RelayEndpoint, hello: [String: Any]) {
        self.hello = InProcessRelay.json(hello)
        let (frames, outbox) = AsyncStream.makeStream(of: (String, Data).self)
        self.outbox = outbox
        Task {
            for await (type, json) in frames {
                if latency > .zero { try? await Task.sleep(for: latency) }
                await relay.frame(type, json, from: self)
            }
        }
        connect()
    }

    private func connect() {
        let hello = hello
        Task { await relay.hello(hello, from: self) }
    }

    func stop() {
        outbox?.finish()
        continuation?.yield(.stateChanged(.disconnected))
    }

    func send(type: String, payload: [String: Any]) { outbox?.yield((type, InProcessRelay.json(payload))) }

    func deliver(_ type: String, _ json: Data) {
        guard let payload = InProcessRelay.object(json) else { return }
        continuation?.yield(.message(type: type, payload: payload))
    }

    /// Kopar ve `RelayConnection` gibi aynı hello'yla yeniden bağlanır.
    func interrupt() {
        continuation?.yield(.stateChanged(.disconnected))
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            connect()
        }
    }
}
