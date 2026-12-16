import Foundation
import LumiKit
import LumiServices
import LumiState
import LumiTerminal
// Vurgulayıcının paleti/fontu tema token'larından gelir; composition root
// bunları servise enjekte eder (refactor 7.5) — servis LumiUI'ı görmez.
import LumiUI

/// Üretim servis grafiği (refactor 3.2): eski `AppContainer.init` gövdesi.
/// Somut servis tipleri YALNIZ burada görünür; `AppContainer` ve feature
/// assembly'leri `ServiceRegistry` protokolünü görür.
@MainActor
final class LiveServiceRegistry: ServiceRegistry {
    let paths: LumiPaths
    let config: any ConfigServicing
    let system: any SystemServicing
    let repo: any RepoServicing
    let workspaces: any WorkspaceServicing
    let worktrees: any WorktreeDiscovering
    let agentHistory: any AgentHistoryServicing
    let agentSessionTransfer: any AgentSessionTransferring
    let customModels: any CustomModelServicing
    let ollama: any OllamaServicing
    let deepSeekBalance: any DeepSeekBalanceServicing
    let taskProviders: any TaskProviderMaking = LiveTaskProviderFactory()
    let taskImages: any TaskImageLoading
    let taskCredentials: any TaskCredentialStoring = KeychainTaskCredentialStore()
    let remoteKeychain: any KeychainAccessing = SecurityKeychain()
    let lumiTools: any LumiToolsServing = LumiToolsServer()
    let sessionSharing: any SessionSharingMaking = LiveSessionSharingFactory()
    let sessionServerCredentials: any SessionServerCredentialStoring = KeychainSessionServerCredentialStore()
    let taskAgentTools: any TaskAgentToolServing
    let appReleases: any AppReleaseChecking
    let appUpdateInstaller: any AppUpdateInstalling
    let claudeAccounts: any ClaudeAccountServicing
    let codexAccounts: any CodexAccountServicing
    let claudeMods: any ClaudeModServicing
    let git: any GitServicing
    let plastic: any PlasticServicing
    let commitMessages: any CommitMessageGenerating
    let quickCommandGenerator: any QuickCommandGenerating
    let quickCommandScripts: any QuickCommandScriptWriting
    let quickCommandLauncher: any QuickCommandBackgroundLaunching
    let terminal: any TerminalServicing
    let viewProvider: any TerminalViewProviding
    /// Karar 144: terminal içi arama — canlı view'ların sahibi registry'dir.
    let terminalSearch: any TerminalSearching
    /// Karar 161: ⌃Tab değiştiricisinin ekran önizlemesi.
    let terminalScreens: any TerminalScreenReading
    let highlighter: any SyntaxHighlighting
    let markdownParser: any MarkdownParsing = SwiftMarkdownParser()
    let notifications: any NotificationServicing
    let sessionStarter: any SessionStarterServicing
    let activityMonitor: any ActivityMonitoring
    let processSampler: any ProcessSampling
    let sleepAssertion: any SleepAsserting
    let lidSleep: any LidSleepControlling
    let agentHooks: any AgentHookServing
    let agentHookInstaller: any AgentHookInstalling
    let chatSessions: any ChatSessionServicing
    let terminalTranscripts: any TerminalTranscriptReading
    let terminalChatSource: any TerminalChatTranscriptSourcing = TerminalChatTranscriptSource()
    let terminalChatImages: any TerminalChatImageServicing
    let promptLibrary: any PromptLibraryPersisting
    let promptSource: any PromptSourceReading
    let promptTagger: any PromptTagging
    let promptChats: any PromptChatManaging

    private let usageServices: [AgentProvider: any UsageServicing]
    /// P1 ölçüm harness'ı somut manager'a bağlıdır (debug-only araç, design/04).
    /// Protokole sızdırmak yerine referansı burada saklanır.
    private let terminalManager: TerminalSessionManager

    /// `mode` artık `#if DEBUG` ile burada seçilmez — `AppBootstrap` verir
    /// (refactor 3.2: paths seçimi test edilebilir bir parametre).
    init(
        mode: LumiPaths.Mode,
        notificationPresenter: any NotificationPresenting = LogNotificationPresenter()
    ) {
        paths = LumiPaths.app(mode: mode)
        let configService = ConfigService(paths: paths)
        config = configService
        // Refactor 3.9: trash/reveal path guard'ının "bilinen kökler" kaynağı
        // config'tir (projectsRoot + additionalPaths). Liste boşsa
        // `FileSystemOperations` ev dizinine düşer.
        let allowedRoots: @Sendable () async -> [String] = {
            let current = await configService.config()
            return [current.projectsRoot] + current.additionalPaths.map(\.path)
                + current.workspaces.map(\.path)
        }
        system = SystemService(
            checks: SystemService.defaultChecks(smokeTester: PTYSmokeTester()),
            pathFixer: PathEnvironmentFixer(),
            urlOpener: ExternalURLOpener(),
            fileOperations: FileSystemOperations(allowedRoots: allowedRoots),
            folderChooser: FolderChooser()
        )
        repo = RepoService()
        workspaces = WorkspaceService()
        worktrees = WorktreeDiscoveryService()
        git = GitService()
        plastic = PlasticService()
        // Karar 190: hesap servisi önce kurulur — Lumi'nin kendi `claude -p`
        // çağrıları seçili hesabın config dizininde koşar.
        let claudeAccountService = ClaudeAccountService(config: configService, paths: paths)
        claudeAccounts = claudeAccountService
        let claudeRunner = ClaudeAccountProcessRunner(
            configDirectory: { await claudeAccountService.selectedConfigDirectory() }
        )
        let claudeProfiles = ClaudeProfileLocations(paths: paths)
        commitMessages = ClaudeCommitMessageService(runner: claudeRunner)
        quickCommandGenerator = ClaudeQuickCommandService(runner: claudeRunner)
        quickCommandScripts = QuickCommandScriptService(directory: paths.quickCommandsDir)
        quickCommandLauncher = QuickCommandBackgroundLauncher()
        agentHistory = AgentHistoryService()
        agentSessionTransfer = AgentSessionTransferService()
        let models = CustomModelService()
        customModels = models
        ollama = OllamaService(supportDirectory: paths.configDir)
        // Anahtar tek kaynaktan (DeepSeek kaydının env dosyası) okunur — servis onu saklamaz.
        deepSeekBalance = DeepSeekBalanceService(models: models)
        taskImages = TaskImageCache(
            directory: paths.configDir.appendingPathComponent("tasks/images"),
            attachmentsRoot: paths.configDir.appendingPathComponent("tasks/attachments")
        )
        terminalChatImages = TerminalChatImageService.live(temporaryDirectory: paths.tempDir)
        taskAgentTools = TaskAgentMCPServer(directory: paths.configDir.appendingPathComponent("tasks/mcp"))
        appReleases = GitHubReleaseService()
        appUpdateInstaller = AppUpdateInstaller(root: paths.configDir.appendingPathComponent("updates"))
        let codexAccountService = CodexAccountService(config: configService, paths: paths)
        codexAccounts = codexAccountService
        claudeMods = ClaudeModService(directory: paths.claudeModsDir)
        highlighter = HighlightJSEngine(style: HighlightStyle(
            plainTextColor: Theme.NS.textPrimary,
            font: { LumiFonts.mono(size: $0) }
        ))
        notifications = NotificationService(presenter: notificationPresenter)
        // K38-A: her kullanım kaynağı 5 dk TTL cache dekoratörüyle sarılır
        // (design/05 §cache "≥5 dk TTL"). Otomatik döngü de manuel yenileme de
        // `UsageStore.refresh()`'ten geçip cache'i açıkça geçersizlediği için
        // 1 dk'lık aralık (karar 55) TTL'e takılmaz; TTL yalnız art arda gelen
        // KENDİLİĞİNDEN okumaları (ilk yükleme) sınırlar.
        usageServices = [
            // Karar 190: gösterge seçili hesabın home'unu okur; System default'ta
            // kullanıcının kendi ortamı. CLI yedeği de o hesapla koşar.
            .claude: Self.cached(ClaudeUsageService(
                runner: claudeRunner,
                configDirectory: {
                    await claudeAccountService.selectedConfigDirectory()
                        ?? claudeProfiles.userConfigDirectory
                }
            )),
            // Karar 55: Codex probe'u (süreç spawn'ı + RPC) asılabiliyordu;
            // 30 sn üst sınırı cache'in ALTINDA durur ki zaman aşımı
            // cache'lenmesin, bir sonraki yenileme yeniden denesin.
            .codex: Self.cached(TimeoutUsageService(wrapping: CodexUsageService(
                codexHome: { await codexAccountService.selectedHome() }
            ))),
        ]
        activityMonitor = SystemActivityMonitor()
        processSampler = PSProcessSampler()
        sleepAssertion = IOKitSleepAssertion()
        lidSleep = PMSetLidSleepControl()
        agentHooks = AgentHookServer()
        agentHookInstaller = AgentHookInstaller(paths: paths)
        sessionStarter = SessionStarterService(runner: claudeRunner)
        // Stream-json chat lane (Faz 2): child env'inden claude-oturum kimliği
        // temizlenir (AgentChildEnvironment) — nested-oturum transcript hatası.
        chatSessions = ChatSessionService(environment: AgentChildEnvironment.cleaned())
        terminalTranscripts = TranscriptChatSource()
        promptLibrary = PromptLibraryFile(directory: paths.promptsDir)
        // Aynı actor iki yüzü taşır: tarama önbellekleri ve sohbet silme tek yerde.
        let promptSourceService = ClaudePromptSourceService(profileHomes: { claudeProfiles.preparedHomesOnDisk() })
        promptSource = promptSourceService
        promptChats = promptSourceService
        promptTagger = ClaudePromptTagService(runner: claudeRunner)
        let manager = TerminalSessionManager()
        terminalManager = manager
        terminal = manager
        viewProvider = manager.viewRegistry
        terminalSearch = manager.viewRegistry
        terminalScreens = manager.viewRegistry
    }

    /// Kullanım göstergesi TTL'i — design/05 §cache.
    static let usageCacheTTL: Duration = .seconds(300)

    private static func cached(_ service: any UsageServicing) -> any UsageServicing {
        CachingUsageService(wrapping: service, ttl: usageCacheTTL)
    }

    func usage(for provider: AgentProvider) -> any UsageServicing {
        // Tablo `AgentProvider.allCases` ile doldurulur; eksik anahtar
        // programlama hatasıdır (yeni sağlayıcı eklenip servisi unutulmuş).
        guard let service = usageServices[provider] else {
            preconditionFailure("kullanım servisi tanımsız: \(provider.rawValue)")
        }
        return service
    }

    /// P1 harness'ı (`--p1`) somut manager'ı ister; debug ölçüm aracı olduğu
    /// için fabrikası registry'de durur.
    func makeP1Harness(store: TerminalListStore) -> P1Harness {
        P1Harness(manager: terminalManager, store: store)
    }
}
