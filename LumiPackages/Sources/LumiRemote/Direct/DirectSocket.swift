import Foundation
import Network

/// `NWConnection` üstünde uzunluk önekli çerçeveler (4 bayt, büyük uçlu). Şifreleme bilmez.
/// Gönderimler çağrı sırasıyla gider; karşı taraf okumazsa birikim sınırlıdır.
final class DirectSocket: @unchecked Sendable {
    enum Failure: Error, Equatable {
        case closed
        case frameTooLarge
        case timedOut
    }

    /// Okumayan karşı tarafa birikebilecek en çok bayt; aşılırsa bağlantı kesilir.
    static let maxOutstandingBytes = 32 * 1024 * 1024

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var outstanding = 0

    init(_ connection: NWConnection) {
        self.connection = connection
        queue = DispatchQueue(label: "com.lumi.direct-socket")
    }

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // Uyuyan ya da ağdan düşen Mac ~25 sn'de fark edilir.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // Yerel ağ trafiği sistem proxy'sine gitmez.
        parameters.preferNoProxies = true
        return parameters
    }

    /// Bağlantı kurulana kadar bekler. `.waiting` (rota yok / port kapalı) beklemez, düşer:
    /// yeniden denemenin zamanını çağıran bilir.
    func open(timeout: Duration) async throws {
        let once = ResumeOnce()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                once.arm(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once.resume(.success(()))
                    case .failed, .cancelled, .waiting: once.resume(.failure(Failure.closed))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout.timeInterval) {
                    once.resume(.failure(Failure.timedOut))
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// `maxLength` başlık geldikten SONRA okunur: bekleyen okuma eski sınırla kalmaz.
    func receive(maxLength: @autoclosure () -> Int) async throws -> Data {
        let header = try await read(4)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length <= maxLength() else { throw Failure.frameTooLarge }
        return length == 0 ? Data() : try await read(length)
    }

    private func read(_ count: Int) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    guard error == nil, let data, data.count == count else {
                        continuation.resume(throwing: Failure.closed)
                        return
                    }
                    continuation.resume(returning: data)
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// `false` = karşı taraf okumuyor; bağlantı kesildi.
    @discardableResult
    func send(_ frame: Data) -> Bool {
        let size = frame.count
        let isOverflowing = lock.withLock {
            outstanding += size
            return outstanding > Self.maxOutstandingBytes
        }
        guard !isOverflowing else {
            connection.cancel()
            return false
        }
        let header = withUnsafeBytes(of: UInt32(size).bigEndian) { Data($0) }
        connection.send(content: header + frame, completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { self.outstanding -= size }
        })
        return true
    }

    func cancel() { connection.cancel() }

    /// Önce gönderilenler gitsin, sonra kapansın. Karşı taraf okumuyorsa süre sınırı kapatır.
    func finish() {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [connection] _ in
            connection.cancel()
        })
        queue.asyncAfter(deadline: .now() + 2) { [connection] in connection.cancel() }
    }
}

/// Birden çok geri çağrıdan yalnız ilkinin continuation'ı sürdürmesi.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    func arm(_ continuation: CheckedContinuation<Void, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(_ result: Result<Void, Error>) {
        let taken = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        taken?.resume(with: result)
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

/// El sıkışması bitmiş kanal: zarflar mühürlenip gider. Mühürleme ve kuyruğa koyma tek
/// kilit altındadır — sayaç sırası hattaki sırayla aynı kalmalıdır.
final class DirectSecureChannel: @unchecked Sendable {
    /// Şifre doğrulanmadan önce ve sonra kabul edilen en büyük çerçeve.
    static let maxUnacceptedFrame = 8 * 1024
    static let maxFrame = 8 * 1024 * 1024

    let socket: DirectSocket
    private var frameLimit = maxUnacceptedFrame
    private let lock = NSLock()
    private var sealer: DirectHubCrypto.Sealer
    /// Yalnız tek okuma döngüsü kullanır.
    private var opener: DirectHubCrypto.Opener

    init(socket: DirectSocket, keys: DirectHubCrypto.SessionKeys) {
        self.socket = socket
        sealer = keys.sealer
        opener = keys.opener
    }

    func send(type: String, payload: [String: Any]) {
        guard let data = RemoteProtocol.envelope(type: type, payload: payload) else { return }
        send(data)
    }

    func send(_ envelope: Data) {
        lock.withLock {
            guard let sealed = try? sealer.seal(envelope) else { return socket.cancel() }
            socket.send(sealed)
        }
    }

    /// Karşı taraf doğrulandı: büyük çerçeveler kabul edilir.
    func acceptLargeFrames() {
        lock.withLock { frameLimit = Self.maxFrame }
    }

    func receive() async throws -> Data {
        let sealed = try await socket.receive(maxLength: lock.withLock { frameLimit } + DirectHubCrypto.overhead)
        return try opener.open(sealed)
    }
}
