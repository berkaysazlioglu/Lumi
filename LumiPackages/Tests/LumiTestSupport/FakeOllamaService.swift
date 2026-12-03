import Foundation
import LumiKit

/// Bellekte yaşayan Ollama — gerçek `localhost:11434`'e dokunmaz (karar 178).
public actor FakeOllamaService: OllamaServicing {
    public var currentStatus: OllamaStatus
    public private(set) var installed: [OllamaInstalledModel]
    public private(set) var loaded: [OllamaLoadedModel]
    /// İndirmede sırayla yayınlanacak ilerlemeler; `pullFailure` varsa sonda fırlatılır.
    public var pullSteps: [OllamaPullProgress] = [
        OllamaPullProgress(status: "pulling manifest"),
        OllamaPullProgress(status: "success", completedBytes: 10, totalBytes: 10),
    ]
    public var pullFailure: Error?
    /// `true` iken pull iptal edilene kadar asılı kalır.
    public var pullHangs = false
    public var failure: Error?
    public private(set) var startCount = 0
    public private(set) var pulled: [String] = []
    public private(set) var deleted: [String] = []
    public private(set) var unloaded: [String] = []
    public private(set) var statusCount = 0

    public init(
        status: OllamaStatus = .stopped(isInstalled: true),
        installed: [OllamaInstalledModel] = [],
        loaded: [OllamaLoadedModel] = []
    ) {
        currentStatus = status
        self.installed = installed
        self.loaded = loaded
    }

    public func setStatus(_ value: OllamaStatus) { currentStatus = value }
    public func setFailure(_ value: Error?) { failure = value }
    public func setPullFailure(_ value: Error?) { pullFailure = value }
    public func setPullHangs(_ value: Bool) { pullHangs = value }
    public func setLoaded(_ value: [OllamaLoadedModel]) { loaded = value }

    public func status() async -> OllamaStatus {
        statusCount += 1
        return currentStatus
    }

    public func installedModels() async -> [OllamaInstalledModel] {
        currentStatus.isRunning ? installed : []
    }

    public func loadedModels() async -> [OllamaLoadedModel] {
        currentStatus.isRunning ? loaded : []
    }

    public nonisolated func pull(_ model: String) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let (steps, failure, hangs) = await self.beginPull(model)
                for step in steps { continuation.yield(step) }
                if hangs {
                    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                    continuation.finish(throwing: CancellationError())
                    return
                }
                if let failure {
                    continuation.finish(throwing: failure)
                } else {
                    await self.finishPull(model, size: steps.last?.totalBytes ?? 0)
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func delete(_ model: String) async throws {
        if let failure { throw failure }
        deleted.append(model)
        installed.removeAll { $0.name == model }
    }

    public func unload(_ model: String) async throws {
        if let failure { throw failure }
        unloaded.append(model)
        loaded.removeAll { $0.name == model }
    }

    public func start() async throws {
        startCount += 1
        if let failure { throw failure }
        currentStatus = .running(version: "0.40.0")
    }

    private func beginPull(_ model: String) -> ([OllamaPullProgress], Error?, Bool) {
        pulled.append(model)
        return (pullSteps, pullFailure, pullHangs)
    }

    private func finishPull(_ model: String, size: Int64) {
        installed.append(OllamaInstalledModel(name: model, sizeBytes: size))
    }
}
