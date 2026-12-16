import Foundation
import LumiKit

/// Bir hesabı KENDİ profil home'unda oturum açtırır (karar 190).
///
/// `CLAUDE_CONFIG_DIR=<home> claude auth login --claudeai` koşar; CLI kimlik
/// bilgisini o dizinin kapsanmış Keychain kaydına (ya da `<home>/
/// .credentials.json`'a) ve kimliği `<home>/.claude.json` ▸ `oauthAccount`'a
/// yazar. Lumi token TAŞIMAZ — yalnız kimliği okur ve sonucu doğrular.
///
/// Kullanıcının kendi oturumu (düz `Claude Code-credentials` servisi) login
/// öncesi okunur. Login sonrası o kayıt hesabın yeni kimlik bilgisiyle
/// AYNIYSA CLI login'i yanlış yere yazmıştır: kayıt eski hâline konur ve
/// hesap REDDEDİLİR. Kayıt başka bir değere döndüyse bu kullanıcının kendi
/// CLI'ının token tazelemesidir ve ona DOKUNULMAZ (tek kullanımlık refresh
/// token'ı geri almak kullanıcının oturumunu düşürürdü — karar 56'nın körlemesine
/// geri yüklemesinin zaafı).
struct ClaudeLoginSession: Sendable {
    /// Tarayıcıda oturum açma + onay için gereken süre (Orca: 180 sn).
    static let loginTimeout: TimeInterval = 180
    static let statusTimeout: TimeInterval = 20
    static let binaryName = "claude"

    /// Kullanıcı tarayıcıda oturumu REDDETTİĞİNDE CLI'ın bastığı desenler
    /// (Orca paritesi). Yakalanınca süreç hemen sonlandırılır.
    static func isDenial(_ output: String) -> Bool {
        let text = output.lowercased()
        if text.contains("access_denied") { return true }
        for verb in ["authorization", "authorization request", "sign-in", "sign in", "login"]
        where text.contains("\(verb) was denied") || text.contains("\(verb) denied") {
            return true
        }
        return false
    }

    struct Result: Sendable, Equatable {
        let identity: ClaudeIdentity
    }

    private let runner: any EnvironmentProcessRunning
    private let locator: any BinaryLocating
    private let keychain: any KeychainAccessing
    private let credentials: ClaudeHomeCredentials
    private let user: String

    init(
        runner: any EnvironmentProcessRunning,
        locator: any BinaryLocating,
        keychain: any KeychainAccessing,
        user: String = ClaudeAuthLocations.keychainUser()
    ) {
        self.runner = runner
        self.locator = locator
        self.keychain = keychain
        self.credentials = ClaudeHomeCredentials(keychain: keychain, user: user)
        self.user = user
    }

    /// - Parameter configDir: hesabın home'u — launch'ta verilecek dizeyle AYNI.
    func run(
        configDir: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Result {
        guard let binary = await locator.locate(Self.binaryName) else {
            throw LumiError.cliNotFound(binary: Self.binaryName)
        }
        let childEnvironment = ClaudeConfigDirectoryEnvironment.applying(
            configDir, to: AgentChildEnvironment.cleaned(environment)
        )
        if let version = await ClaudeCLIVersion.probe(binary: binary, runner: runner, environment: childEnvironment),
           !version.supportsScopedCredentials {
            throw LumiError.claudeAccountFailed(operation: "login", detail: ClaudeCLIVersion.unsupportedDetail(version))
        }
        let userLogin = try await readUserLogin()
        try await login(binary: binary, environment: childEnvironment)
        try await verifyIsolation(configDir: configDir, userLogin: userLogin)
        let status = await runner.run(
            binary, arguments: ["auth", "status", "--json"], environment: childEnvironment, timeout: Self.statusTimeout
        )
        return Result(identity: try identity(configDir: configDir, statusJSON: status?.exitCode == 0 ? status?.stdout : nil))
    }

    // MARK: - Adımlar

    /// Kullanıcının kendi kaydı OKUNAMIYORSA login'e girilmez: sonunda onu
    /// doğrulayamaz/geri koyamazdık.
    private func readUserLogin() async throws -> KeychainReadResult {
        let result = await keychain.password(service: ClaudeAuthLocations.legacyKeychainService, account: user)
        if case let .failed(detail) = result {
            throw LumiError.claudeAccountFailed(
                operation: "login",
                detail: "the macOS Keychain could not be read (\(detail)) — unlock it and try again"
            )
        }
        return result
    }

    private func login(binary: String, environment: [String: String]) async throws {
        let output = await runner.run(
            binary,
            arguments: ["auth", "login", "--claudeai"],
            environment: environment,
            options: ProcessLaunchOptions(
                keepsStandardInputOpen: true,
                shouldTerminateOnOutput: { Self.isDenial($0) },
                terminatesChildProcesses: true
            ),
            timeout: Self.loginTimeout
        )
        guard let output else {
            let detail = Task.isCancelled ? "sign-in was cancelled" : "sign-in timed out or was cancelled"
            throw LumiError.claudeAccountFailed(operation: "login", detail: detail)
        }
        guard output.exitCode == 0 else {
            let combined = output.stdout + output.stderr
            throw LumiError.claudeAccountFailed(
                operation: "login",
                detail: Self.isDenial(combined) ? "sign-in was denied" : Self.detail(of: output)
            )
        }
    }

    /// Kimlik bilgisi hesabın KENDİ kanallarına inmiş olmalı. Kullanıcının
    /// kaydı hesabın kimlik bilgisini taşıyorsa sızıntıdır: geri alınır.
    private func verifyIsolation(configDir: String, userLogin: KeychainReadResult) async throws {
        let saved = await credentials.read(configDir: configDir).value
        let current = await keychain.password(service: ClaudeAuthLocations.legacyKeychainService, account: user)
        if let saved, !current.isFailure, current.value == saved, current.value != userLogin.value {
            await restoreUserLogin(userLogin)
            throw LumiError.claudeAccountFailed(
                operation: "login",
                detail: "Claude Code saved this sign-in over your own login instead of the account folder; "
                    + "your login was put back. Update Claude Code and try again."
            )
        }
        guard ClaudeIdentity.isValidCredentials(saved) else {
            throw LumiError.claudeAccountFailed(
                operation: "login", detail: "sign-in finished but no credentials were saved for the account"
            )
        }
    }

    private func identity(configDir: String, statusJSON: String?) throws -> ClaudeIdentity {
        let stateFile = URL(fileURLWithPath: configDir).appendingPathComponent(ClaudeProfileLocations.stateFileName)
        let oauth = ClaudeProfileState.oauthAccount(in: stateFile).flatMap(ClaudeJSON.encode)
        let identity = ClaudeIdentity.resolve(statusJSON: statusJSON, oauthAccountJSON: oauth, credentialsJSON: nil)
        guard identity.email != nil else {
            throw LumiError.claudeAccountFailed(
                operation: "login", detail: "sign-in finished but the account email could not be read"
            )
        }
        return identity
    }

    /// Kullanıcının kaydını login öncesi hâline getirir (yalnız sızıntıda).
    private func restoreUserLogin(_ previous: KeychainReadResult) async {
        let service = ClaudeAuthLocations.legacyKeychainService
        if let value = previous.value {
            try? await keychain.setPassword(value, service: service, account: user)
        } else if case .missing = previous {
            try? await keychain.deletePassword(service: service, account: user)
        }
    }

    private static func detail(of output: ProcessOutput) -> String {
        let text = [output.stderr, output.stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "exit \(output.exitCode)"
        return String(text.suffix(300))
    }
}
