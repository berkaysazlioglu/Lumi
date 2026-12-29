#if DEBUG
import AppKit
import Foundation
import LumiKit
import LumiState
import SwiftUI

/// `#Preview` altyapısı (Faz 7.7).
///
/// **Neden burada?** `Tests/LumiTestSupport`'taki fake'ler bir test hedefidir;
/// ürün hedefi ona bağlanamaz (bağlansaydı test ikameleri release binary'sine
/// sızardı). Bu yüzden preview'ların ihtiyacı olan LumiKit protokollerinin
/// **en küçük** implementasyonları burada, `#if DEBUG` arkasında durur:
/// hiçbir davranış taşımazlar, yalnız derlenebilir bir bağlam kurarlar.
///
/// Kullanım:
/// ```swift
/// #Preview { SomeView().environment(\.shell, ShellContext.preview()) }
/// ```
public extension ShellContext {
    /// Tamamen sahte servislerle kurulmuş, tek repo'lu bir kabuk bağlamı.
    /// Gerçek vurgulayıcı / ayrıştırıcı LumiServices'tedir; onları gören hedef
    /// (render denetimi) dışarıdan verir.
    @MainActor
    static func preview(
        repoPath: String = "/Users/preview/Projects/lumi",
        highlighter: (any SyntaxHighlighting)? = nil,
        markdownParser: (any MarkdownParsing)? = nil
    ) -> ShellContext {
        let config = PreviewConfigService()
        let terminal = PreviewTerminalService()
        let viewProvider = PreviewTerminalViewProvider()
        let git = PreviewGitService()
        let shared = SharedStores.make(config: config, terminal: terminal, viewProvider: viewProvider)
        let repos = RepoStore(service: PreviewRepoService())
        let context = ShellContext(
            navigation: shared.navigation,
            layout: shared.layout,
            dialogs: shared.dialogs,
            terminals: shared.terminals,
            repos: repos,
            workspaces: ProjectWorkspaceStore(service: PreviewWorkspaceService(), config: config, repos: repos, toasts: shared.toasts),
            quickCommands: QuickCommandStore(config: config, generator: PreviewQuickCommandGenerator(),
                scripts: PreviewQuickCommandScripts(), launcher: PreviewQuickCommandLauncher(), toasts: shared.toasts),
            favoriteFiles: FavoriteFileStore(config: config, toasts: shared.toasts),
            git: GitStore(git: git, toasts: shared.toasts),
            commitAssistant: CommitMessageAssistant(generator: PreviewCommitMessageGenerator(), toasts: shared.toasts),
            agentHistory: AgentHistoryStore(
                service: PreviewAgentHistoryService(), transfer: PreviewAgentSessionTransfer(), toasts: shared.toasts
            ),
            fileViewer: FileViewerStore(git: git, toasts: shared.toasts),
            settings: shared.settings,
            remote: RemoteStore(service: PreviewRemoteService()),
            remoteController: RemoteControllerStore(service: PreviewRemoteControllerService()),
            sessionSchedule: SessionScheduleStore(starter: PreviewSessionStarterService()),
            looseTerminals: LooseTerminalStore(config: config, toasts: shared.toasts),
            toasts: shared.toasts,
            onboarding: OnboardingStore(
                system: PreviewSystemService(),
                settings: shared.settings,
                toasts: shared.toasts,
                onComplete: {}
            ),
            usage: [:],
            customModels: CustomModelStore(
                service: PreviewCustomModelService(), ollama: PreviewOllamaService(), toasts: shared.toasts
            ),
            deepSeekBalance: .preview,
            claudeAccounts: ClaudeAccountStore(
                service: PreviewClaudeAccountService(), toasts: shared.toasts
            ),
            codexAccounts: CodexAccountStore(
                service: PreviewCodexAccountService(), toasts: shared.toasts
            ),
            terminalLinks: TerminalLinkActionStore(
                terminals: shared.terminals, repos: repos,
                workspaces: ProjectWorkspaceStore(
                    service: PreviewWorkspaceService(), config: config, repos: repos, toasts: shared.toasts
                )
            ),
            computerAwake: ComputerAwakeStore(
                terminals: shared.terminals, settings: shared.settings, assertion: PreviewSleepAssertion(),
                lidSleep: PreviewLidSleepControl()
            ),
            resourceUsage: ResourceUsageStore(
                terminals: shared.terminals, terminalService: terminal, sampler: PreviewProcessSampler()
            ),
            appUpdate: .preview,
            viewProvider: viewProvider,
            highlighter: highlighter ?? PreviewHighlighter(),
            markdownParser: markdownParser ?? PreviewMarkdownParser(),
            actions: ShellActions(
                chooseFolder: { repoPath },
                reveal: { _, _ in },
                trash: { _, _ in }
            )
        )
        context.navigation.openTab(repoPath)
        return context
    }
}

/// Settings sekmelerinin ortak preview kabı — panel genişliği ve zemini
/// gerçek modaldakiyle aynı olsun diye.
struct SettingsTabPreview: View {
    private let tab: SettingsTab

    init(_ tab: SettingsTab) { self.tab = tab }

    var body: some View {
        ScrollView {
            tab.content
                .padding(.horizontal, Theme.Spacing.xxxl)
                .padding(.vertical, Theme.Spacing.xxl)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 520, height: 560)
        .background(Theme.bgSurface)
        .environment(\.shell, ShellContext.preview())
    }
}

// MARK: - Minimal in-module fake'ler

private actor PreviewWorkspaceService: WorkspaceServicing {
    func inspect(project: Repo) async throws -> WorkspaceSource {
        WorkspaceSource(projectPath: project.path, scm: .git, branch: "main", revision: "abc123",
                        destinationDirectory: "/Users/preview/lumi/workspaces/\(project.name)")
    }
    func branches(project: Repo, limit: Int) async throws -> [WorkspaceBranch] {
        [WorkspaceBranch(name: "main"), WorkspaceBranch(name: "feature/preview")]
    }
    func create(_ request: WorkspaceCreateRequest) async throws -> WorkspaceCreateResult {
        throw WorkspaceFailure("Creation is unavailable in previews.")
    }
    func copyLibrary(sourcePath: String, workspacePath: String) async throws {}
    func remove(_ workspace: ProjectWorkspace, force: Bool) async throws {}
}

/// Diskte hiçbir şey yoktur; değerler bellekte tutulur.
private actor PreviewConfigService: ConfigServicing {
    private var storedConfig = AppConfig.defaults
    private var storedUIState = UIState.defaults

    func config() -> AppConfig { storedConfig }

    func updateConfig(_ mutate: @Sendable (inout AppConfig) -> Void) throws {
        mutate(&storedConfig)
    }

    func uiState() -> UIState { storedUIState }

    func updateUIState(_ mutate: @Sendable (inout UIState) -> Void) async {
        mutate(&storedUIState)
    }

    func isFirstRun() -> Bool { false }

    func flushPendingWrites() {}

    nonisolated func events() -> AsyncStream<ConfigEvent> { AsyncStream { _ in } }
}

@MainActor
private final class PreviewTerminalService: TerminalServicing {
    private(set) var terminals: [TerminalMeta] = []

    @discardableResult
    func spawn(repoPath: String, task: String?, command: String?) throws -> TerminalMeta {
        try spawn(repoPath: repoPath, task: task, command: command, environment: [:])
    }

    @discardableResult
    func spawn(
        repoPath: String,
        task: String?,
        command: String?,
        environment: [String: String]
    ) throws -> TerminalMeta {
        let meta = TerminalMeta(
            id: TerminalID(),
            name: "Terminal \(terminals.count + 1)",
            repoPath: repoPath,
            createdAt: Date(),
            task: task
        )
        terminals.append(meta)
        return meta
    }

    func write(id: TerminalID, text: String) throws {}
    func kill(id: TerminalID) throws {}
    func processID(for id: TerminalID) -> Int32? { nil }
    func setAgentHookEndpoint(_ endpoint: AgentHookEndpoint?) {}
    func setLaunchEnvironment(_ environment: [String: String], for provider: AgentProvider) {}
    func setClaudePluginDirectories(_ paths: [String]) {}
    func setClaudeConfigDirectory(_ path: String?) {}
    func setClaudeLaunchDefaults(_ defaults: ClaudeLaunchDefaults) {}
    func restartClaude(id: TerminalID, claudeConfigDirectory: String?, continuesSession: Bool) async throws {}
    func applyAgentHookEvent(_ event: AgentHookEvent) {}
    func killAll() {}
    func resize(id: TerminalID, cols: Int, rows: Int) {}
    func setFocused(_ id: TerminalID?) {}
    func setWindowFocused(_ focused: Bool) {}
    func setSurfaceState(_ state: TerminalSurfaceState, for id: TerminalID) {}
    func setSurfaceState(_ state: TerminalSurfaceState, in repoPath: String?) {}
    func events() -> AsyncStream<TerminalEvent> { AsyncStream { _ in } }
    func shutdown() {}
    func applyFont(_ font: NSFont) {}
    func applyCursor(shape: TerminalCursorShape, blink: Bool) {}

    // MARK: - Remote mirror
    private let remoteOutputBroadcaster = EventBroadcaster<Data>()
    func subscribeOutput(_ id: TerminalID) -> AsyncStream<Data> { remoteOutputBroadcaster.stream() }
    func writeInput(_ data: Data, to id: TerminalID) {}
    func serializeScrollback(_ id: TerminalID) -> (data: Data, cols: Int, rows: Int) { (Data(), 0, 0) }
    func applyLinkActions(enabled: Bool) {}
    func applyScrollSpeed(_ speed: Double) {}
}

@MainActor
private final class PreviewSleepAssertion: SleepAsserting {
    private(set) var isPreventingSleep = false
    func setPreventingSleep(_ prevent: Bool, reason: String) -> Bool {
        isPreventingSleep = prevent
        return true
    }
}

private struct PreviewLidSleepControl: LidSleepControlling {
    func isSleepDisabled() async -> Bool? { false }
    func setSleepDisabled(_ disabled: Bool) async -> LidSleepChange { .applied }
    func isOnBatteryPower() -> Bool { false }
}

/// İki hesaplı, ikincisi aktif bir liste — Settings ▸ Accounts önizlemesi
/// boş görünmesin (karar 56).
private struct PreviewClaudeAccountService: ClaudeAccountServicing {
    private static let snapshot = ClaudeAccountsSnapshot(
        accounts: [
            ClaudeAccount(
                id: "personal", email: "dev@example.com", organizationName: "Personal",
                createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
            ),
            ClaudeAccount(
                id: "work", email: "dev@company.com", organizationName: "Company",
                createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
            ),
        ],
        selection: .account("work"),
        systemDefaultEmail: "dev@example.com",
        statuses: ["personal": .needsReauthentication],
        configDirectories: ["personal": "/preview/personal/home", "work": "/preview/work/home"]
    )

    func accounts() async -> ClaudeAccountsSnapshot { Self.snapshot }
    func prepareAtLaunch() async {}
    func refreshProfiles(accountIDs: [String]?) async {}
    func selectedConfigDirectory() async -> String? { "/preview/work/home" }
    func resolvedResumeConfigDirectory(_ persisted: String?) async -> String? { persisted }
    func addAccount() async throws -> ClaudeAccountsSnapshot { Self.snapshot }
    func cancelPendingLogin() async {}
    func reauthenticate(accountID: String) async throws -> ClaudeAccountsSnapshot { Self.snapshot }
    func removeAccount(accountID: String) async throws -> ClaudeAccountsSnapshot { Self.snapshot }
    func select(_ selection: ClaudeAccountSelection) async throws -> ClaudeAccountsSnapshot {
        ClaudeAccountsSnapshot(
            accounts: Self.snapshot.accounts, selection: selection, systemDefaultEmail: Self.snapshot.systemDefaultEmail,
            statuses: Self.snapshot.statuses, configDirectories: Self.snapshot.configDirectories
        )
    }
}

private struct PreviewCodexAccountService: CodexAccountServicing {
    private static let snapshot = CodexAccountsSnapshot(
        accounts: [CodexAccount(
            id: UUID().uuidString, email: "codex@example.com", workspaceName: "Personal",
            createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
        )],
        selection: .systemDefault,
        systemDefaultEmail: "default@example.com"
    )
    func accounts() async -> CodexAccountsSnapshot { Self.snapshot }
    func syncActiveSelection() async {}
    func syncManagedHooks(enabled: Bool) async {}
    func addAccount() async throws -> CodexAccountsSnapshot { Self.snapshot }
    func cancelPendingLogin() async {}
    func reauthenticate(accountID: String) async throws -> CodexAccountsSnapshot { Self.snapshot }
    func removeAccount(accountID: String) async throws -> CodexAccountsSnapshot { Self.snapshot }
    func select(_ selection: CodexAccountSelection) async throws -> CodexAccountsSnapshot {
        CodexAccountsSnapshot(accounts: Self.snapshot.accounts, selection: selection)
    }
    func selectedHome() async -> String { "/Users/preview/.codex" }
    func resolvedResumeHome(_ persistedHome: String?) async -> String? {
        persistedHome ?? "/Users/preview/.codex"
    }
}

private struct PreviewCustomModelService: CustomModelServicing {
    private static let qwen = CustomModel(
        envFilePath: "/Users/preview/.claude/lumi-models/qwen-local.env",
        definition: CustomModelDefinition(name: "Qwen (local)", baseURL: "http://localhost:11434", model: "qwen3.6:35b")
    )

    func list() async -> [CustomModel] { [Self.qwen] }

    func save(_ definition: CustomModelDefinition, replacing envFilePath: String?) async throws -> CustomModel {
        CustomModel(envFilePath: envFilePath ?? Self.qwen.envFilePath, definition: definition)
    }

    func delete(envFilePath: String) async throws {}
}

private struct PreviewOllamaService: OllamaServicing {
    func status() async -> OllamaStatus { .running(version: "0.40.0") }
    func installedModels() async -> [OllamaInstalledModel] {
        [OllamaInstalledModel(name: "qwen3.6:35b", sizeBytes: 23_000_000_000)]
    }
    func loadedModels() async -> [OllamaLoadedModel] {
        [OllamaLoadedModel(name: "qwen3.6:35b", sizeBytes: 26_000_000_000)]
    }
    func pull(_ model: String) -> AsyncThrowingStream<OllamaPullProgress, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func delete(_ model: String) async throws {}
    func unload(_ model: String) async throws {}
    func start() async throws {}
    func install() -> AsyncThrowingStream<OllamaInstallProgress, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct PreviewProcessSampler: ProcessSampling {
    func sampleProcessTable() async -> ProcessTable? { .empty }
}

@MainActor
private final class PreviewTerminalViewProvider: TerminalViewProviding {
    func attachView(for id: TerminalID, into container: NSView) {}
    func detachView(for id: TerminalID, from container: NSView) {}
    func isAttached(_ id: TerminalID) -> Bool { false }
    func detachAll() {}
    func refreshAttachedViews() {}
}

private struct PreviewAgentSessionTransfer: AgentSessionTransferring {
    func exportSession(_ entry: AgentHistoryEntry, to destination: URL) async throws {}
    func importSession(from source: URL, projectPath: String) async throws -> AgentSessionImportResult {
        AgentSessionImportResult(provider: .claude, sessionID: "preview", logPath: "/tmp/preview.jsonl", subagentCount: 0, didRenameSession: false)
    }
}

private struct PreviewAgentHistoryService: AgentHistoryServicing {
    func deleteSession(_ entry: AgentHistoryEntry) async throws {}
    func entries(projectPath: String) async throws -> [AgentHistoryEntry] { [] }
}

private actor PreviewRepoService: RepoServicing {
    func searchContents(repoPath: String, paths: [String], query: ExplorerContentQuery) async throws -> ExplorerContentResult { ExplorerContentResult() }
    func editFile(repoPath: String, edit: ExplorerFileEdit) async throws {}
    func capabilities(repoPath: String) async -> ProjectCapabilities { ProjectCapabilities(isGitRepo: true) }
    func repos() -> [Repo] { [] }
    func setRoots(projectsRoot: String, additionalPaths: [AdditionalPath]) {}
    func fileTree(repoPath: String) -> [FileTreeNode] { [] }
    func watchFileTree(repoPath: String) {}
    func unwatchFileTree(repoPath: String) {}
    nonisolated func events() -> AsyncStream<RepoEvent> { AsyncStream { _ in } }
}

private struct PreviewQuickCommandLauncher: QuickCommandBackgroundLaunching {
    func launch(scriptPath: String, workingDirectory: String, logPath: String) async throws {}
}

private struct PreviewQuickCommandScripts: QuickCommandScriptWriting {
    func writeScript(named fileName: String, contents: String) async throws -> String { "/tmp/\(fileName)" }
}

private struct PreviewQuickCommandGenerator: QuickCommandGenerating {
    func generate(_ request: QuickCommandGenerationRequest) async throws -> String { "cd \"{path}\"\nls\n" }
}

private struct PreviewCommitMessageGenerator: CommitMessageGenerating {
    func generate(_ request: CommitMessageRequest) async throws -> String { "Update \(request.changes.count) files" }
}

private struct PreviewGitService: GitServicing {
    func workingTreeDiffText(repoPath: String, files: [String]) async -> String { "" }
    func branches(repoPath: String) async -> [GitBranch] { [] }
    func commits(repoPath: String, branch: String?) async -> [GitCommit] { [] }
    func history(repoPath: String, limit: Int) async -> [GitCommit] { PreviewSamples.history }
    func historyContext(repoPath: String) async -> GitHistoryContext? { PreviewSamples.historyContext }
    func remoteURL(repoPath: String) async -> String? { "git@github.com:lumi/lumi.git" }
    func isGitHubCLIAvailable() async -> Bool { true }
    func branchSummary(repoPath: String) async -> GitBranchSummary? { GitBranchSummary(upstream: "origin/main", ahead: 2, insertions: 4612, deletions: 691) }
    func status(repoPath: String) async -> [GitFileChange]? { [] }
    func commitFiles(repoPath: String, sha: String) async -> [CommitFile] { [] }

    func imagePreview(repoPath: String, file: String, sha: String?) async -> ImagePreview {
        ImagePreview(filePath: file, before: nil, after: nil)
    }

    /// Boş metin yerine örnek içerik: FileViewer preview'ı boş bir panel değil,
    /// gerçek bir belge gösterir.
    func readFile(repoPath: String, file: String) async throws -> String {
        PreviewSamples.markdown
    }

    func fileDiff(repoPath: String, file: String) async throws -> UnifiedDiff {
        PreviewSamples.diff(filePath: file)
    }

    func commitFileDiff(repoPath: String, sha: String, file: String) async throws -> UnifiedDiff {
        PreviewSamples.diff(filePath: file)
    }

    func commit(repoPath: String, message: String, files: [String]) async throws {}

    func writeFile(repoPath: String, file: String, contents: String) async throws {}
}

/// Sağlayıcı başına sabit bir yüzde döndürür; ağ/CLI yoktur.
private struct PreviewUsageService: UsageServicing {
    let provider: AgentProvider
    let percent: Int

    func fetch() async throws -> UsageSnapshot {
        UsageSnapshot(
            limits: [
                UsageLimit(
                    kind: .session,
                    rawLabel: "Current session",
                    window: window(percent)
                ),
                UsageLimit(
                    kind: .weeklyAll,
                    rawLabel: "Current week (all models)",
                    window: window(min(100, percent + 21))
                ),
            ],
            mode: .subscription,
            fetchedAt: Date()
        )
    }

    /// 5 saatlik pencerenin 3 saati kalmış → tempo çizgisi %40'ta durur
    /// (karar 74); yalnız Codex gerçekte süre bildirir, preview ikisinde de
    /// çizgiyi gösterir.
    private func window(_ percent: Int) -> UsageWindow {
        UsageWindow(
            percentUsed: percent,
            resetsAt: Date().addingTimeInterval(3 * 60 * 60),
            resetsRaw: "in 3h",
            timezone: nil,
            duration: 5 * 60 * 60
        )
    }
}

// MARK: - Örnek veriler

/// Preview'ların paylaştığı örnek içerikler. Tek yerde durur: aynı diff hem
/// `SideBySideDiffView` hem `MarkdownDiffView` hem FileViewer preview'ında
/// kullanılır.
enum PreviewSamples {
    /// Merge'lü, ref'li küçük bir graph — `CommitGraphView` önizlemesi.
    static let history: [GitCommit] = {
        func commit(
            _ hash: String, _ subject: String,
            parents: [String], refs: [GitRef] = [], minutesAgo: Int
        ) -> GitCommit {
            GitCommit(
                hash: hash,
                shortHash: String(hash.prefix(7)),
                message: subject,
                author: "Ada Lovelace",
                date: Date().addingTimeInterval(TimeInterval(-60 * minutesAgo)),
                parentHashes: parents,
                references: refs
            )
        }
        return [
            commit(
                "a1b2c3d4e5f6", "feat: commit graph", parents: ["b1", "c1"],
                refs: [
                    GitRef(name: "main", kind: .localBranch, isCurrent: true),
                ],
                minutesAgo: 4
            ),
            commit("b1", "refactor: lane algoritması", parents: ["d1"], minutesAgo: 40),
            commit(
                "c1", "fix: ref rozetleri", parents: ["d1"],
                refs: [GitRef(name: "v0.7.0", kind: .tag)], minutesAgo: 90
            ),
            commit("d1", "chore: ilk commit", parents: [], minutesAgo: 3000),
        ]
    }()

    /// `main` upstream'den hem önde hem geride: graph Incoming + Outgoing
    /// satırlarını birlikte gösterir.
    static let historyContext = GitHistoryContext(
        currentBranch: "main",
        headHash: "a1b2c3d4e5f6",
        upstream: GitHistoryContext.Upstream(name: "origin/main", hash: "e9f8"),
        mergeBase: "d1"
    )

    static let markdown = """
    # Lumi

    Birden çok Claude Code CLI instance'ını yöneten **desktop dashboard**.

    ## Kurulum

    1. `swift build`
    2. `swift run Lumi`

    > Terminaller arka planda yaşar; görünürlük ve odak ayrı kanallardır.

    ```swift
    let container = AppContainer()
    ```

    ---

    Ayrıntılar için `docs/design/` klasörüne bakın.
    """

    static func diff(filePath: String = "Sources/Lumi/App.swift") -> UnifiedDiff {
        UnifiedDiff(
            filePath: filePath,
            isBinary: false,
            hunks: [
                DiffHunk(
                    header: "@@ -12,7 +12,9 @@ struct App",
                    lines: [
                        DiffLine(kind: .context, oldLineNumber: 12, newLineNumber: 12, text: "## Kurulum"),
                        DiffLine(kind: .context, oldLineNumber: 13, newLineNumber: 13, text: ""),
                        DiffLine(kind: .deletion, oldLineNumber: 14, newLineNumber: nil, text: "1. `swift build`"),
                        DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: 14, text: "1. `swift build -c release`"),
                        DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: 15, text: "2. `swift run Lumi`"),
                        DiffLine(kind: .context, oldLineNumber: 15, newLineNumber: 16, text: ""),
                    ]
                ),
            ]
        )
    }
}

// MARK: - Store fabrikaları

public extension UsageStore {
    /// Sabit yüzdeli sahte bir servisle kurulur ve hemen yüklenir; preview
    /// `@Observable` üzerinden dolu hâli görür.
    @MainActor
    static func preview(provider: AgentProvider = .claude, percent: Int = 42) -> UsageStore {
        let store = UsageStore(
            service: PreviewUsageService(provider: provider, percent: percent)
        )
        Task { await store.loadInitialIfNeeded() }
        return store
    }
}

public extension DeepSeekBalanceStore {
    /// Dolu bir bakiyeyle kurulur (karar 75 preview'ları).
    @MainActor
    static var preview: DeepSeekBalanceStore {
        let store = DeepSeekBalanceStore(service: PreviewDeepSeekBalanceService())
        store.setEnabled(true)
        Task { await store.loadInitialIfNeeded() }
        return store
    }
}

/// Ağsız sahte bakiye (karar 75).
private struct PreviewDeepSeekBalanceService: DeepSeekBalanceServicing {
    func fetch() async throws -> DeepSeekBalance {
        DeepSeekBalance(
            isAvailable: true,
            accounts: [
                DeepSeekBalance.Account(
                    currency: "USD", total: 1.69, granted: 0, toppedUp: 1.69
                )
            ],
            fetchedAt: Date()
        )
    }
}

public extension ClaudeAccountStore {
    /// İki hesaplı, ikincisi aktif bir store (karar 56 preview'ları).
    @MainActor
    static var preview: ClaudeAccountStore {
        let store = ClaudeAccountStore(
            service: PreviewClaudeAccountService(), toasts: ToastStore()
        )
        Task { await store.load() }
        return store
    }
}

public extension RepoStore.RepoGroup {
    /// İki gruplu örnek repo listesi (dropdown preview'ı).
    static var previewGroups: [RepoStore.RepoGroup] {
        [
            RepoStore.RepoGroup(
                id: "__projects_root__",
                label: "Projects",
                repos: [
                    Repo(name: "lumi", path: "/Users/preview/Projects/lumi", isGitRepo: true, source: .projectsRoot),
                    Repo(name: "orca", path: "/Users/preview/Projects/orca", isGitRepo: true, source: .projectsRoot),
                    Repo(name: "scratch", path: "/Users/preview/Projects/scratch", isGitRepo: false, source: .projectsRoot),
                ]
            ),
            RepoStore.RepoGroup(
                id: "standalone",
                label: "Standalone Repos",
                repos: [
                    Repo(name: "dotfiles", path: "/Users/preview/dotfiles", isGitRepo: true, source: .standalone),
                ]
            ),
        ]
    }
}

private struct PreviewSessionStarterService: SessionStarterServicing {
    func start(prompt: String) async throws {}
}

private struct PreviewSystemService: SystemServicing {
    func runChecks(selectedProvider: AgentProvider) async -> [SystemCheckResult] { [] }
    func fixProcessPath() async {}
    func openWithDefaultApp(path: String) {}
    func openInBrowser(path: String) {}
    func openExternal(_ url: URL) throws {}
    func trash(path: String) async throws {}
    func revealInFinder(path: String) {}
    @MainActor func chooseFolder() async -> String? { nil }
}

/// Preview'da gerçek ayrıştırıcı (LumiServices) yoktur: her satır paragraf.
private struct PreviewMarkdownParser: MarkdownParsing {
    func parse(_ text: String) -> MarkdownDocument {
        MarkdownDocument(blocks: text
            .split(separator: "\n")
            .map { .paragraph([.text(String($0))]) })
    }
}

private final class PreviewHighlighter: SyntaxHighlighting {
    func highlight(code: String, fileName: String, fontSize: CGFloat) async -> NSAttributedString {
        NSAttributedString(string: code)
    }
}

@MainActor
private final class PreviewRemoteService: RemoteServicing {
    var state: RemoteConnectionState { .disconnected }
    var currentConfig: RemoteConfig { .defaults }
    func updateConfig(_ mutate: @Sendable (inout RemoteConfig) -> Void) async {}
    func regenerateToken() async {}
    func start() async {}
    func stop() {}
    func events() -> AsyncStream<RemoteEvent> { AsyncStream { _ in } }
}

@MainActor
private final class PreviewRemoteControllerService: RemoteControllerServicing {
    var directoryState: RemoteConnectionState { .disconnected }
    var hubs: [RemoteHubInfo] { [] }
    func linkState(_ hubId: String) -> RemoteHubLinkState { .disconnected }
    func snapshot(_ hubId: String) -> RemoteHubSnapshot? { nil }
    func configure(endpoint: RelayEndpoint?, identity: RemoteControllerIdentity) {}
    func stop() {}
    func connect(hubId: String, password: String?, remember: Bool) async {}
    func disconnect(hubId: String) {}
    func hasRememberedPassword(hubId: String) async -> Bool { false }
    func terminalOutput(hubId: String, sessionId: String) -> AsyncStream<RemoteTerminalChunk> { AsyncStream { _ in } }
    func sendInput(hubId: String, sessionId: String, data: Data) {}
    func startSession(hubId: String, checkoutPath: String, kind: RemoteSessionKind, prompt: String) async throws -> String? { nil }
    func closeSession(hubId: String, sessionId: String) async throws {}
    func sendText(hubId: String, sessionId: String, text: String, submit: Bool) async throws {}
    func readTerminal(hubId: String, sessionId: String) async throws -> RemoteTerminalReading { .screen("") }
    func readScreen(hubId: String, sessionId: String) async throws -> String { "" }
    func chatEvents(hubId: String, sessionId: String, afterId: String?) -> AsyncStream<RemoteChatEvent> { AsyncStream { _ in } }
    func sendChat(hubId: String, sessionId: String, text: String) {}
    func respondPrompt(hubId: String, sessionId: String, itemId: String, revision: Int, answer: RemotePromptAnswer) {}
    func events() -> AsyncStream<RemoteControllerEvent> { AsyncStream { _ in } }
}

public extension AppUpdateStore {
    /// Yeni sürüm bulunmuş hâl (karar 102 preview'ları).
    @MainActor
    static var preview: AppUpdateStore {
        let store = AppUpdateStore(
            currentVersion: "0.8.0",
            service: PreviewAppReleaseService(),
            installer: PreviewAppUpdateInstaller()
        )
        Task { await store.check() }
        return store
    }
}

/// Ağsız sahte sürüm (karar 102).
private struct PreviewAppReleaseService: AppReleaseChecking {
    func latestRelease() async throws -> AppRelease {
        AppRelease(
            version: AppVersion("0.9.0")!,
            pageURL: URL(string: "https://github.com/berkaysazlioglu/Lumi/releases/tag/v0.9.0")!,
            publishedAt: Date()
        )
    }
}
/// Ağsız, disksiz sahte kurucu (karar 118): sürüm anında "hazır" olur.
private struct PreviewAppUpdateInstaller: AppUpdateInstalling {
    func installSupport() -> AppUpdateInstallSupport { .supported }
    func prepare(_ release: AppRelease) async throws -> StagedAppUpdate {
        StagedAppUpdate(release: release, appPath: "/tmp/Lumi.app")
    }
    func scheduleInstall(_ update: StagedAppUpdate, relaunch: Bool) async throws {}
    func consumeInstallFailure() async -> String? { nil }
    func discardStaged(except keep: StagedAppUpdate?) async {}
}
#endif
