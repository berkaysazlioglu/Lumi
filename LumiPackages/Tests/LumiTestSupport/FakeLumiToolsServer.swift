import Foundation
import LumiKit

/// Soketsiz `LumiToolsServing` (karar 155): yürütücüyü saklar, sabit uç döner.
public final class FakeLumiToolsServer: LumiToolsServing, @unchecked Sendable {
    public static let endpoint = LumiToolsEndpoint(port: 4343, token: "fake-lumi-token")

    private let lock = NSLock()
    private var _handler: (any OrchestratorToolHandling)?

    public init() {}

    public var handler: (any OrchestratorToolHandling)? { lock.withLock { _handler } }

    public func start(handler: any OrchestratorToolHandling) async throws -> LumiToolsEndpoint {
        lock.withLock { _handler = handler }
        return Self.endpoint
    }

    public func stop() async {
        lock.withLock { _handler = nil }
    }
}
