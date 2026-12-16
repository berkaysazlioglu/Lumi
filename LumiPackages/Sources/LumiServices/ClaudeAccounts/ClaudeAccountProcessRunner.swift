import Foundation
import LumiKit

/// Lumi'nin kendi `claude -p` çağrılarını (commit mesajı, hızlı komut
/// yazımı, prompt etiketleme, kullanım yedeği) seçili hesabın config
/// dizininde koşturan `ProcessRunning` dekoratörü (karar 190).
///
/// Ortam her çağrıda yeniden hesaplanır: seçim değiştiyse bir sonraki çağrı
/// yeni hesapla koşar. `nil` dizin System default'tur (kullanıcının kendi
/// `CLAUDE_CONFIG_DIR`'i korunur). Claude-oturum değişkenleri ayıklanır
/// (`AgentChildEnvironment`).
public struct ClaudeAccountProcessRunner: ProcessRunning {
    private let runner: any EnvironmentProcessRunning
    private let rawRunner: any ProcessRunning
    private let configDirectory: @Sendable () async -> String?
    private let baseEnvironment: @Sendable () -> [String: String]

    public init(
        runner: any EnvironmentProcessRunning = SystemProcessRunner(),
        rawRunner: any ProcessRunning = SystemProcessRunner(),
        configDirectory: @escaping @Sendable () async -> String?,
        baseEnvironment: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.runner = runner
        self.rawRunner = rawRunner
        self.configDirectory = configDirectory
        self.baseEnvironment = baseEnvironment
    }

    public func run(
        _ executable: String,
        arguments: [String],
        currentDirectory: String?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async -> ProcessOutput? {
        let environment = ClaudeConfigDirectoryEnvironment.applying(
            await configDirectory(), to: AgentChildEnvironment.cleaned(baseEnvironment())
        )
        return await runner.run(
            executable, arguments: arguments, currentDirectory: currentDirectory,
            standardInput: standardInput, environment: environment, timeout: timeout
        )
    }

    /// İkili çıktı yolu hesap gerektirmez (claude çağrıları metin döndürür).
    public func runRaw(
        _ executable: String,
        arguments: [String],
        currentDirectory: String?,
        standardInput: Data?,
        timeout: TimeInterval
    ) async -> RawProcessOutput? {
        await rawRunner.runRaw(
            executable, arguments: arguments, currentDirectory: currentDirectory,
            standardInput: standardInput, timeout: timeout
        )
    }
}
