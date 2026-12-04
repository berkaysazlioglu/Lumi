import Foundation
import LumiKit

/// Yerel Ollama sunucusunun HTTP API'si (karar 178) — `localhost:11434`.
///
/// Lumi sunucuyu kendiliğinden başlatmaz; `start()` yalnız kullanıcı
/// eyleminden (Start Ollama, Ollama kaydıyla terminal açma) gelir ve bulunan
/// kurulumu açar: `Ollama.app`'i `open -a` ile, yalnız CLI varsa `ollama serve`'ü
/// arka planda (karar 184). Bekleme `Task.sleep` ile ve sınırlıdır (karar 86:
/// cooperative pool'da bloklayıcı bekleme yok).
public actor OllamaService: OllamaServicing {
    static let requestTimeout: TimeInterval = 3
    static let startTimeout: Duration = .seconds(20)
    static let startPollInterval: Duration = .milliseconds(500)
    static let launchTimeout: TimeInterval = 10
    /// Pull satırları arası sessizlik sınırı (büyük katmanın hash'i dahil).
    static let pullIdleTimeout: TimeInterval = 600

    private let baseURL: URL
    private let transport: any HTTPTransporting
    private let session: URLSession
    private let runner: any ProcessRunning
    private let locator: OllamaInstallationLocator
    private let installer: OllamaAppInstaller
    /// CLI kurulumunda `ollama serve`'ün çıktısı.
    private let serveLogPath: String

    /// `supportDirectory` (`~/.lumi`): kurulum sahnesi `ollama-install/`,
    /// `ollama serve` günlüğü `logs/ollama-serve.log`.
    public init(
        supportDirectory: URL,
        baseURL: URL = OllamaResponseParser.defaultBaseURL,
        transport: any HTTPTransporting = URLSessionTransport(),
        session: URLSession = .shared,
        runner: any ProcessRunning = SystemProcessRunner(),
        binaryLocator: any BinaryLocating = SystemBinaryLocator()
    ) {
        self.init(
            baseURL: baseURL, transport: transport, session: session, runner: runner,
            locator: OllamaInstallationLocator(binaryLocator: binaryLocator),
            installer: OllamaAppInstaller(
                transport: transport, runner: runner,
                stagingRoot: supportDirectory.appendingPathComponent("ollama-install")
            ),
            serveLogPath: supportDirectory.appendingPathComponent("logs/ollama-serve.log").path
        )
    }

    init(
        baseURL: URL = OllamaResponseParser.defaultBaseURL,
        transport: any HTTPTransporting,
        session: URLSession = .shared,
        runner: any ProcessRunning,
        locator: OllamaInstallationLocator,
        installer: OllamaAppInstaller,
        serveLogPath: String
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.session = session
        self.runner = runner
        self.locator = locator
        self.installer = installer
        self.serveLogPath = serveLogPath
    }

    // MARK: - Okuma

    public func status() async -> OllamaStatus {
        if let response = try? await get("api/version"), response.status == 200,
           let version = OllamaResponseParser.version(response.body) {
            return .running(version: version)
        }
        return .stopped(installation: await locator.locate())
    }

    public func installedModels() async -> [OllamaInstalledModel] {
        guard let response = try? await get("api/tags"), response.status == 200 else { return [] }
        return OllamaResponseParser.installedModels(response.body) ?? []
    }

    public func loadedModels() async -> [OllamaLoadedModel] {
        guard let response = try? await get("api/ps"), response.status == 200 else { return [] }
        return OllamaResponseParser.loadedModels(response.body) ?? []
    }

    // MARK: - Yazma

    public nonisolated func pull(_ model: String) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        let request = Self.jsonRequest(
            baseURL.appendingPathComponent("api/pull"), method: "POST",
            body: ["model": model, "stream": true], timeout: Self.pullIdleTimeout
        )
        let session = session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.streamPull(request, session: session, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.mapped(error, operation: "download \(model)"))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func delete(_ model: String) async throws {
        let response = try await send(
            Self.jsonRequest(baseURL.appendingPathComponent("api/delete"), method: "DELETE", body: ["model": model]),
            operation: "remove \(model)"
        )
        try Self.check(response, operation: "remove \(model)")
    }

    public func unload(_ model: String) async throws {
        let request = Self.jsonRequest(
            baseURL.appendingPathComponent("api/generate"), method: "POST",
            body: ["model": model, "keep_alive": 0, "stream": false]
        )
        let response = try await send(request, operation: "unload \(model)")
        try Self.check(response, operation: "unload \(model)")
    }

    public func start() async throws {
        guard case .stopped(let installation) = await status() else { return }
        guard let installation else {
            throw LumiError.ollamaFailed(operation: "start Ollama", detail: "Ollama is not installed")
        }
        let output = await launch(installation)
        guard output?.exitCode == 0 else {
            throw LumiError.ollamaFailed(operation: "start Ollama", detail: output?.stderr ?? "the launch timed out")
        }
        let deadline = ContinuousClock.now + Self.startTimeout
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: Self.startPollInterval)
            if case .running = await status() { return }
        }
        throw LumiError.ollamaFailed(operation: "start Ollama", detail: "the server did not answer within 20 s")
    }

    /// Uygulama `open -a` ile açılır; CLI'da `ollama serve` `nohup` ile Lumi'den
    /// bağımsız koşar (Lumi kapanınca da sürer — uygulamanın davranışıyla aynı).
    private func launch(_ installation: OllamaInstallation) async -> ProcessOutput? {
        switch installation.kind {
        case .app:
            return await runner.run("/usr/bin/open", arguments: ["-a", installation.path], timeout: Self.launchTimeout)
        case .cli:
            let script = #"mkdir -p "$(dirname "$1")" && nohup "$0" serve </dev/null >>"$1" 2>&1 &"#
            return await runner.run(
                "/bin/sh", arguments: ["-c", script, installation.path, serveLogPath], timeout: Self.launchTimeout
            )
        }
    }

    public nonisolated func install() -> AsyncThrowingStream<OllamaInstallProgress, Error> {
        let installer = installer
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    _ = try await installer.install { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.mapped(error, operation: "install Ollama"))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - İstek

    private func get(_ path: String) async throws -> HTTPResponse {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.timeoutInterval = Self.requestTimeout
        return try await transport.send(request)
    }

    private func send(_ request: URLRequest, operation: String) async throws -> HTTPResponse {
        do {
            return try await transport.send(request)
        } catch {
            throw Self.mapped(error, operation: operation)
        }
    }

    private static func streamPull(
        _ request: URLRequest,
        session: URLSession,
        into continuation: AsyncThrowingStream<OllamaPullProgress, Error>.Continuation
    ) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw LumiError.ollamaFailed(operation: "download", detail: "HTTP \(http.statusCode)")
        }
        var accumulator = OllamaResponseParser.PullAccumulator()
        for try await line in bytes.lines {
            switch accumulator.consume(line) {
            case .progress(let progress): continuation.yield(progress)
            case .failure(let message): throw LumiError.ollamaFailed(operation: "download", detail: message)
            case .ignored: continue
            }
        }
        guard accumulator.isSuccess else {
            throw LumiError.ollamaFailed(operation: "download", detail: "the download ended before it finished")
        }
    }

    private static func jsonRequest(
        _ url: URL, method: String, body: [String: Any], timeout: TimeInterval = requestTimeout * 10
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func check(_ response: HTTPResponse, operation: String) throws {
        guard response.status != 200 else { return }
        let message = (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any])?["error"] as? String
        throw LumiError.ollamaFailed(operation: operation, detail: message ?? "HTTP \(response.status)")
    }

    private static func mapped(_ error: Error, operation: String) -> Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return CancellationError() }
        if let lumi = error as? LumiError { return lumi }
        if (error as? URLError)?.code == .cannotConnectToHost {
            return LumiError.ollamaFailed(operation: operation, detail: "Ollama is not running")
        }
        return LumiError.ollamaFailed(operation: operation, detail: error.localizedDescription)
    }
}
