import Foundation
import LumiKit

/// Claude hesaplarının tek yetkili sahibi (karar 190).
///
/// Her yönetilen hesap kendi profil home'unda yaşar (`ClaudeProfileLocations`)
/// ve kimlik bilgisi o home'un kapsanmış Keychain kaydında / dosyasında KALIR.
/// Seçim yalnız yeni süreçlerin `CLAUDE_CONFIG_DIR`'ini belirler; kullanıcının
/// kendi `~/.claude` yüzeyine Lumi hiçbir şey yazmaz (tek istisna, karar 56
/// verisinin tek seferlik geçişindeki geri yükleme — `ClaudeLegacyMigration`).
///
/// **Bilinçli kapsam dışı:** proaktif OAuth token yenileme. Tek kullanımlık
/// refresh token'ı Lumi döndürmez; o hesapla çalışan CLI tazeler ve aynı
/// home'a yazar. Uzun süre kullanılmayan bir hesapta kullanım göstergesi, o
/// hesapla bir terminal açılana kadar hata verebilir.
public actor ClaudeAccountService: ClaudeAccountServicing {
    static let logger = LumiLog.logger("claudeAccounts")

    let config: any ConfigServicing
    let locations: ClaudeProfileLocations
    let credentials: ClaudeHomeCredentials
    let login: ClaudeLoginSession
    let setup: ClaudeProfileSetupRunner
    let migration: ClaudeLegacyMigration
    let runner: any EnvironmentProcessRunning
    let locator: any BinaryLocating
    let now: @Sendable () -> Date
    var pendingLogin: Task<ClaudeLoginSession.Result, Error>?
    /// Geçiş turu bitti mi (bitmeden kurulmamış hesap "kuruluyor" görünür).
    var hasPreparedAtLaunch = false
    /// Hesap id'si → kimlik bilgisi var mı (Keychain'i her listede yoklamamak için).
    var credentialCache: [String: Bool] = [:]
    /// Kurulumu süren hesaplar.
    var settingUp: Set<String> = []
    /// Kurulu CLI'ın hesap ayrımını desteklemediğini söyleyen metin (önbellek).
    var cliIssue: String??

    public init(
        config: any ConfigServicing,
        paths: LumiPaths,
        keychain: any KeychainAccessing = SecurityKeychain(),
        runner: any EnvironmentProcessRunning = SystemProcessRunner(),
        locator: any BinaryLocating = SystemBinaryLocator(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userHome: URL = FileManager.default.homeDirectoryForCurrentUser,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let locations = ClaudeProfileLocations(paths: paths, userHome: userHome, environment: environment)
        let user = ClaudeAuthLocations.keychainUser(environment: environment)
        let credentials = ClaudeHomeCredentials(keychain: keychain, user: user)
        let setup = ClaudeProfileSetupRunner(locations: locations)
        self.config = config
        self.locations = locations
        self.credentials = credentials
        self.login = ClaudeLoginSession(runner: runner, locator: locator, keychain: keychain, user: user)
        self.setup = setup
        self.migration = ClaudeLegacyMigration(
            store: ClaudeLegacyAuthStore(keychain: keychain, root: paths.claudeAccountsDir),
            surface: ClaudeLegacyAuthSurface(
                keychain: keychain,
                paths: ClaudeAuthLocations.runtime(homeDirectory: userHome.path, environment: environment),
                user: user
            ),
            credentials: credentials,
            locations: locations,
            setup: setup
        )
        self.runner = runner
        self.locator = locator
        self.now = now
    }

    // MARK: - Okuma

    public func accounts() async -> ClaudeAccountsSnapshot {
        let value = await config.config()
        let accounts = value.claudeAccounts.sorted { $0.createdAt < $1.createdAt }
        var statuses: [String: ClaudeAccountStatus] = [:]
        var directories: [String: String] = [:]
        for account in accounts {
            statuses[account.id] = await status(of: account.id)
            // Yalnız güvenilir home'lar terminale verilebilir.
            if locations.isTrusted(account.id) { directories[account.id] = locations.configDirectory(account.id) }
        }
        return ClaudeAccountsSnapshot(
            accounts: accounts,
            selection: value.claudeAccountSelection,
            systemDefaultEmail: systemDefaultEmail(),
            statuses: statuses,
            configDirectories: directories,
            cliIssue: cliIssue ?? nil
        )
    }

    /// Kullanıcının kendi login'i: CLI'ın gerçekten okuduğu durum dosyası
    /// (`~/.claude.json` ya da `<CLAUDE_CONFIG_DIR>/.claude.json`). Keychain'e dokunulmaz.
    func systemDefaultEmail() -> String? {
        let oauth = ClaudeProfileState.oauthAccount(in: locations.defaultStateFile).flatMap(ClaudeJSON.encode)
        return ClaudeIdentity.resolve(statusJSON: nil, oauthAccountJSON: oauth, credentialsJSON: nil).email
    }

    func status(of accountID: String) async -> ClaudeAccountStatus {
        if settingUp.contains(accountID) { return .settingUp }
        guard locations.isTrusted(accountID), locations.isPrepared(accountID) else {
            return hasPreparedAtLaunch ? .needsReauthentication : .settingUp
        }
        return await hasCredentials(accountID) ? .ready : .needsReauthentication
    }

    /// Okunamayan (kilitli) Keychain "var" sayılır: belirsizlikte kullanıcıyı
    /// yeniden doğrulamaya zorlamayız; CLI kendi hatasını verir.
    func hasCredentials(_ accountID: String) async -> Bool {
        if let cached = credentialCache[accountID] { return cached }
        guard let configDir = locations.configDirectory(accountID) else { return false }
        let result = await credentials.read(configDir: configDir)
        let value: Bool = switch result {
        case let .found(json): ClaudeIdentity.isValidCredentials(json)
        case .missing: false
        case .failed: true
        }
        credentialCache[accountID] = value
        return value
    }

    // MARK: - Seçim

    public func select(_ selection: ClaudeAccountSelection) async throws -> ClaudeAccountsSnapshot {
        if case let .account(id) = selection {
            let snapshot = await accounts()
            guard let account = snapshot.accounts.first(where: { $0.id == id }) else {
                throw LumiError.claudeAccountFailed(operation: "switch", detail: "account no longer exists")
            }
            if let issue = await currentCLIIssue() {
                throw LumiError.claudeAccountFailed(operation: "switch", detail: issue)
            }
            switch snapshot.status(of: id) {
            case .ready: break
            case .settingUp:
                throw LumiError.claudeAccountFailed(operation: "switch", detail: "\(account.email) is still being set up")
            case .needsReauthentication:
                throw LumiError.claudeAccountFailed(
                    operation: "switch", detail: "\(account.email) needs to sign in again — use Re-authenticate"
                )
            }
        }
        try await config.updateConfig { $0.claudeAccountSelection = selection }
        return await accounts()
    }

    /// Seçili hesabın home'u — hesap "hazır" olmasa da (kimlik bilgisi düşmüş):
    /// o terminalde Claude oturum açmayı ister ve açılan oturum yine o hesabın
    /// dizinine yazılır. System default'a sessizce düşmek, şirket hesabı
    /// seçiliyken kişisel hesapla çalışmak olurdu. Yalnız güvenilmeyen
    /// (symlink'li, varsayılan home'la çakışan) home verilmez.
    public func selectedConfigDirectory() async -> String? {
        let value = await config.config()
        guard let id = value.claudeAccountSelection.accountID,
              value.claudeAccounts.contains(where: { $0.id == id }),
              locations.isTrusted(id) else { return nil }
        return locations.configDirectory(id)
    }

    public func resolvedResumeConfigDirectory(_ persisted: String?) async -> String? {
        guard let persisted else { return await selectedConfigDirectory() }
        if persisted == ClaudeConfigDirectoryEnvironment.systemDefaultOverride { return nil }
        let ids = await config.config().claudeAccounts.map(\.id)
        // Konuşma doğduğu hesapta kalır (hazır olmasa da — aynı gerekçe).
        if let id = locations.accountID(forConfigDirectory: persisted, among: ids), locations.isTrusted(id),
           let home = locations.home(id), ClaudeProfileFiles.isDirectory(home) {
            return locations.configDirectory(id)
        }
        return await selectedConfigDirectory()
    }

    // MARK: - Açılış + tazeleme

    public func prepareAtLaunch() async {
        let value = await config.config()
        let outcomes = await migration.run(accounts: value.claudeAccounts, selection: value.claudeAccountSelection)
        for (id, outcome) in outcomes where outcome != .migrated {
            Self.logger.log("migration \(String(id.prefix(8)), privacy: .public): \(String(describing: outcome), privacy: .public)")
        }
        credentialCache = [:]
        hasPreparedAtLaunch = true
        // CLI sürümü arka planda yoklanır — açılışı `claude --version` bekletmesin.
        Task { _ = await self.currentCLIIssue() }
    }

    public func refreshProfiles(accountIDs: [String]?) async {
        let configured = await config.config().claudeAccounts.map(\.id)
        let targets = accountIDs.map { ids in configured.filter(ids.contains) } ?? configured
        for id in targets where locations.isTrusted(id) && locations.isPrepared(id) {
            await runSetup(accountID: id)
        }
    }

    /// Kurulum/tazeleme; uyarılar ve hata loglanır (kurulum hatası hesabı
    /// silmez, terminal açılışını engellemez).
    @discardableResult
    func runSetup(accountID: String) async -> Bool {
        do {
            let report = try await setup.run(accountID: accountID)
            for warning in report.warnings {
                Self.logger.log("profile \(String(accountID.prefix(8)), privacy: .public): \(warning, privacy: .public)")
            }
            return true
        } catch {
            Self.logger.error("profile \(String(accountID.prefix(8)), privacy: .public) refused: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Kurulu CLI hesap ayrımını destekliyor mu (bir kez yoklanır; login sonrası tazelenir).
    func currentCLIIssue() async -> String? {
        if let cliIssue { return cliIssue }
        var issue: String?
        if let binary = await locator.locate(ClaudeLoginSession.binaryName),
           let version = await ClaudeCLIVersion.probe(
               binary: binary, runner: runner, environment: AgentChildEnvironment.cleaned()
           ), !version.supportsScopedCredentials {
            issue = ClaudeCLIVersion.unsupportedDetail(version)
        }
        cliIssue = .some(issue)
        return issue
    }
}
