import Foundation
import LumiKit
import LumiState
import LumiUI
import SwiftUI

/// Repo keşfi, dosya ağacı ve git verileri (refactor 3.3).
///
/// Bootstrap sırasının iki sözleşmesi buradadır ve `AppContainerBootstrapTests`
/// bunları doğrular:
/// - `repoStore.additionalPaths` **`repoStore.start()`'tan ÖNCE** yazılır,
/// - `shared.loadWorkspace(state:repos:)` **`repoStore.reload()`'dan SONRA** çağrılır
///   (ui-state migration'ı repo listesini okur).
@MainActor
final class RepoFeatureAssembly: FeatureAssembly, ShellContributing {
    let bootstrapPhase = BootstrapPhase.repo

    private(set) var repoStore: RepoStore!
    private(set) var workspaceStore: ProjectWorkspaceStore!
    private(set) var workspaceSync: WorkspaceSyncCoordinator!
    private(set) var quickCommands: QuickCommandStore!
    private(set) var favoriteFiles: FavoriteFileStore!
    private(set) var gitStore: GitStore!
    private(set) var commitAssistant: CommitMessageAssistant!
    private(set) var agentHistory: AgentHistoryStore!
    /// Karar 138: Agent History'nin oturum sunucusu.
    private(set) var sessionShare: SessionShareStore!
    private(set) var fileViewer: FileViewerStore!

    private var services: (any ServiceRegistry)!
    private var shared: SharedStores!
    /// Sağ panel hedefinin izleme + yükleme köprüsü (karar 136 + birleştirme
    /// ve bırakma kuralı). `start()`'ta kurulur.
    private(set) var toolsTarget: ToolsTargetCoordinator!
    /// Birleştirme penceresinin beklemesi — testler deterministik bekleme verir.
    var toolsTargetSleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    private var fileTreeBridge: Task<Void, Never>?
    /// Dosya izleyicisi tazelemelerinin birleştiricisi + checkout başına
    /// biriken kapsam (karar 199).
    private var refreshCoalescer: KeyedRefreshCoalescer?
    private var pendingRefreshScopes: [String: RefreshScope] = [:]
    /// Kök güncellemeleri sıralı kalmalı: iki hızlı config değişimi
    /// `setRoots`'u ters sırada uygulamamalı.
    private var rootsTask: Task<Void, Never>?
    /// Karar 115: uygulama öne gelince worktree listesi yeniden okunur
    /// (Orca'da pencere görünür olunca tam tarama).
    private var activationObserver: NSObjectProtocol?

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        self.shared = shared
        repoStore = RepoStore(service: services.repo)
        workspaceStore = ProjectWorkspaceStore(
            service: services.workspaces, config: services.config,
            repos: repoStore, toasts: shared.toasts
        )
        workspaceSync = WorkspaceSyncCoordinator(
            discovery: services.worktrees, workspaces: workspaceStore,
            liveCheckoutPaths: { [terminals = shared.terminals] in Set(terminals.terminals.map(\.repoPath)) }
        )
        quickCommands = QuickCommandStore(
            config: services.config, generator: services.quickCommandGenerator,
            scripts: services.quickCommandScripts, launcher: services.quickCommandLauncher,
            toasts: shared.toasts
        )
        favoriteFiles = FavoriteFileStore(config: services.config, toasts: shared.toasts)
        agentHistory = AgentHistoryStore(
            service: services.agentHistory, transfer: services.agentSessionTransfer, toasts: shared.toasts
        )
        sessionShare = SessionShareStore(
            factory: services.sessionSharing, credentials: services.sessionServerCredentials,
            config: services.config, history: agentHistory, toasts: shared.toasts
        )
        gitStore = GitStore(git: services.git, toasts: shared.toasts)
        commitAssistant = CommitMessageAssistant(generator: services.commitMessages, toasts: shared.toasts)
        fileViewer = FileViewerStore(git: services.git, toasts: shared.toasts)
    }

    /// Faz 6.6: repo'ya bağlı panel öğeleri BU assembly'nin katkısıdır.
    func registerShellItems(into registries: ShellRegistries) {
        registries.panels.register(PanelItemDescriptor(
            id: .projects, title: "Projects", icon: "folder",
            defaultSlot: .left,
            makeView: { AnyView(ProjectsPanel()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .createWorkspace,
            isPresented: {
                if case .createWorkspace = $0.dialogs.active { return true }
                return false
            },
            makeView: { AnyView(CreateWorkspaceOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .quickCommands,
            isPresented: {
                if case .quickCommands = $0.dialogs.active { return true }
                return false
            },
            makeView: { AnyView(QuickCommandsOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .favoriteFiles,
            isPresented: {
                if case .favoriteFiles = $0.dialogs.active { return true }
                return false
            },
            makeView: { AnyView(FavoriteFilesOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .projectAppearance,
            isPresented: { $0.dialogs.projectAppearanceDialog != nil },
            makeView: { AnyView(ProjectAppearanceOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .deleteWorkspaceDialog,
            isPresented: { $0.dialogs.deleteWorkspaceDialog != nil },
            makeView: { AnyView(DeleteWorkspaceDialogOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .closeProjectSessionsDialog,
            isPresented: { $0.dialogs.closeProjectSessionsDialog != nil },
            makeView: { AnyView(CloseProjectSessionsDialogOverlay()) }
        ))
        // Karar 138: oturum sunucusu popup'ı + yükleme onayı. Durum store'da.
        registries.overlays.register(OverlayDescriptor(
            id: .sessionShareBrowser,
            isPresented: { $0.sessionShare?.isBrowserPresented == true },
            makeView: { AnyView(SessionShareBrowserOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .sessionShareExport,
            isPresented: { $0.sessionShare?.exportDraft != nil },
            makeView: { AnyView(SessionShareExportOverlay()) }
        ))
        registries.overlays.register(OverlayDescriptor(
            id: .deleteAgentSessionDialog,
            isPresented: { $0.dialogs.deleteAgentSessionDialog != nil },
            makeView: { AnyView(DeleteAgentSessionDialogOverlay()) }
        ))
        // Karar 96: hızlı komutlar checkout sağ tıkından üretim bölgesine taşındı.
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .quickCommands,
            region: .center,
            order: ShellToolbarItems.Order.quickCommands,
            isVisible: { $0.activeRepoPath != nil },
            makeView: { AnyView(QuickCommandsToolbarItem()) }
        ))
        // Karar 107: favori dosyalar, hızlı komutların solunda.
        registries.toolbar.register(ToolbarItemDescriptor(
            id: .favoriteFiles,
            region: .center,
            order: ShellToolbarItems.Order.favoriteFiles,
            isVisible: { $0.activeRepoPath != nil },
            makeView: { AnyView(FavoriteFilesToolbarItem()) }
        ))
        registries.panels.register(PanelItemDescriptor(
            id: .projectTools,
            title: "Project Tools",
            icon: "sidebar.right",
            defaultSlot: .right,
            // Karar 136: All Terminals / Custom View'da seçili terminalin checkout'u.
            isAvailable: { $0.toolsRepoPath != nil },
            makeView: { AnyView(ProjectToolsPanel()) }
        ))
    }

    func start() async {
        // Karar 119: legacy projeler kökü additionalPaths'e taşınır — repo
        // taraması ilk okumadan itibaren yeni düzeni görür.
        await shared.toasts.reporting {
            try await services.config.updateConfig(LegacyProjectsRootMigration.migrate)
        }
        let config = await services.config.config()
        // SIRA: additionalPaths start()'tan önce (aksi halde ilk reload eksik grup üretir)
        repoStore.setAdditionalPaths(config.additionalPaths)
        await services.repo.setRoots(
            projectsRoot: config.projectsRoot,
            additionalPaths: config.additionalPaths
        )

        repoStore.start()
        await repoStore.reload()
        await workspaceStore.load()
        await quickCommands.load()
        await favoriteFiles.load()
        await sessionShare.load()
        // SIRA: workspace yüklemesi repoStore.reload'dan SONRA (migration repo
        // listesini okur); tek ui-state okumasıyla önce navigation, sonra layout.
        let uiState = await services.config.uiState()
        shared.loadWorkspace(state: uiState, repos: repoStore.repos)

        wireProjectNavigation()
        wireActiveRepo()
        wireTabClosed()
        startFileTreeBridge()
        startWorkspaceSync()
    }

    func configDidChange(old: AppConfig, new: AppConfig) {
        if old.sidebarProjectPaths != new.sidebarProjectPaths {
            workspaceStore.updateSidebarProjects(new.sidebarProjectPaths)
            workspaceSync.requestSync()
        }
        if old.workspaces != new.workspaces {
            workspaceStore.updateRecords(new.workspaces)
        }
        if old.projectQuickCommands != new.projectQuickCommands {
            quickCommands.update(new.projectQuickCommands)
        }
        if old.projectFavoriteFiles != new.projectFavoriteFiles {
            favoriteFiles.update(new.projectFavoriteFiles)
        }
        guard old.projectsRoot != new.projectsRoot
            || old.additionalPaths != new.additionalPaths else { return }
        repoStore.setAdditionalPaths(new.additionalPaths)
        let previous = rootsTask
        let repo = services.repo
        rootsTask = Task { @MainActor in
            await previous?.value
            await repo.setRoots(
                projectsRoot: new.projectsRoot,
                additionalPaths: new.additionalPaths
            )
        }
    }

    func shutdown() async {
        toolsTarget?.stop()
        workspaceSync.stop()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        fileTreeBridge?.cancel()
        fileTreeBridge = nil
        shared.layout.onProjectToolsPresentedChanged = nil
        rootsTask?.cancel()
        rootsTask = nil
        repoStore.stop()
    }

    /// Karar 84: git olmayan projede git taburu (dal + durum + özet + geçmiş +
    /// dal başına commit listesi) her dosya değişiminde boşuna koşuyordu; her
    /// komut exit 128 ile sessizce düşüyor ama süreç yine de açılıyordu.
    /// Explorer'ın yenile butonu bu kapıyı zaten kullanıyordu, izleyici yolu
    /// kullanmıyordu. Yetenek bilgisi her iki çağrı yerinde de hemen önceki
    /// `loadFileTree` içinde tazelendiği için `git init` bir sonraki dosya
    /// değişiminde kendiliğinden yakalanır.
    private func isGitRepo(_ repoPath: String) -> Bool {
        repoStore.capabilities[repoPath]?.isGitRepo == true
    }

    // MARK: - Aktif repo

    /// Aktif repo değişimi: tek repo izlenir + git/tree yüklenir.
    /// Karar 65: indeksli kısayolun ve ⌘O'nun gezdiği liste PROJELER'dir.
    /// `NavigationStore` proje store'una bağımlı olmasın diye bağlantı iki
    /// okuma closure'ıyla kurulur (bkz. `NavigationStore.projectOrder`).
    ///
    /// Checkout sırası panelle AYNI olmalı ki ileride bir "N. checkout"
    /// kısayolu eklenirse görülenle tutarlı olsun: önce projenin kendi kökü,
    /// sonra yönetilen workspace'ler.
    private func wireProjectNavigation() {
        shared.navigation.projectOrder = { [weak self] in
            self?.workspaceStore.addedProjects.map(\.path) ?? []
        }
        shared.navigation.projectCheckouts = { [weak self] projectPath in
            guard let self else { return [projectPath] }
            return [projectPath] + workspaceStore.workspaces(for: projectPath).map(\.path)
        }
    }

    /// Hedef değişimi (`toolsRepoPath`) koordinatöre gider: repo route'unda
    /// beklemeden, terminal yüzeylerinde birleşerek. Hedef her zaman store'dan
    /// okunur — `closeTab`'ın ek `(kapanan, nil)` duyurusu hedefi `nil`e
    /// çekmesin.
    private func wireActiveRepo() {
        let navigation = shared.navigation
        toolsTarget = ToolsTargetCoordinator(
            operations: toolsTargetOperations(),
            isOpenTab: { [weak navigation] path in navigation?.openTabs.contains(path) == true },
            sleep: toolsTargetSleep
        )
        navigation.onActiveRepoChanged = { [weak self] _, _ in
            guard let self else { return }
            toolsTarget.targetChanged(
                to: shared.navigation.toolsRepoPath,
                immediately: shared.navigation.activeRepoPath != nil
            )
        }
        // Bootstrap'te hedef varsa ilk yükleme (load() callback'ten önce kuruldu)
        if let active = navigation.toolsRepoPath {
            toolsTarget.targetChanged(to: active, immediately: true)
        }
    }

    private func toolsTargetOperations() -> ToolsTargetCoordinator.Operations {
        let repo = services.repo
        return ToolsTargetCoordinator.Operations(
            watch: { await repo.watchFileTree(repoPath: $0) },
            unwatch: { await repo.unwatchFileTree(repoPath: $0) },
            load: { [weak self] path in await self?.loadToolsTarget(path) },
            release: { [weak self] path in self?.releaseToolsCaches(path) }
        )
    }

    /// Hedefin tam yüklemesi. Adımlar arasında hedef bırakıldıysa kalan
    /// adımlar koşmaz — bırakılmış checkout'un git yüklemesi yeni bir epoch'la
    /// başlayıp önbelleği yeniden doğururdu. Açık tab'ın yüklemesi bugünkü
    /// gibi tamamlanır.
    private func loadToolsTarget(_ path: String) async {
        guard toolsTarget.isLive(path) else { return }
        await repoStore.loadFileTree(path)
        guard toolsTarget.isLive(path) else { return }
        if isGitRepo(path) {
            await gitStore.loadAll(path)
        }
    }

    /// Açık tab'ı olmayan eski hedefin bellek önbellekleri. Taslaklar (commit /
    /// checkin mesajı, seçim) ve Explorer görünümü kalır; tab kapanışının
    /// `evict`'inden farkı budur. Grid yerleşimi (`LayoutStore`) sağ panelin
    /// değil yüzeyin durumudur — dokunulmaz.
    private func releaseToolsCaches(_ path: String) {
        gitStore.release(path)
        agentHistory.evict(path)
        repoStore.release(path)
    }

    /// Tab kapanışı → repo'ya ait bellek cache'lerinin boşaltılması
    /// (refactor 5.5). `LayoutStore.evict` yalnız oturumluk maximize/Edit modu
    /// kaydını düşürür; `projectGridLayouts` KASITLI olarak korunur: persist
    /// edilen kullanıcı tercihidir (karar 9).
    private func wireTabClosed() {
        shared.navigation.onTabClosed = { [weak self] repoPath in
            guard let self else { return }
            toolsTarget.forget(repoPath)
            refreshCoalescer?.forget(repoPath)
            pendingRefreshScopes.removeValue(forKey: repoPath)
            gitStore.evict(repoPath)
            agentHistory.evict(repoPath)
            repoStore.evict(repoPath)
            shared.layout.evict(repoPath)
        }
    }

    // MARK: - Worktree senkronu (karar 115)

    private func startWorkspaceSync() {
        workspaceStore.onWorkspacesDropped = { [weak self] paths in
            // Aktif checkout en son kapanır: kardeşleri ara adımda öne alınmaz.
            self?.shared.navigation.closeTabs(paths)
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.workspaceSync.requestSync() }
        }
        observeTerminalPaths()
        workspaceSync.start()
    }

    /// Yalnız terminal YOLLARI izlenir (durum değişimleri değil): canlı
    /// terminal yüzünden tutulan `Missing` kayıt, son terminal kapanınca düşer.
    private func observeTerminalPaths() {
        withObservationTracking {
            _ = shared.terminals.terminals.map(\.repoPath)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.activationObserver != nil else { return }
                self.workspaceSync.terminalsChanged()
                self.observeTerminalPaths()
            }
        }
    }

    /// Bir tazelemenin kapsamı — olay türlerinden birikir (`RepoEvent`).
    private struct RefreshScope: OptionSet {
        let rawValue: Int
        /// Çalışma ağacı değişti: dosya ağacı + `git status`.
        static let tree = RefreshScope(rawValue: 1 << 0)
        /// Depo durumu değişti: dal + durum + geçmiş.
        static let git = RefreshScope(rawValue: 1 << 1)
    }

    /// Aynı checkout'un iki tazelemesi arasındaki alt sınır (karar 199). Sağ
    /// panel ekrandayken canlılık hissi için kısa; değilken yalnız top bar'ın
    /// dal etiketi ve favori dosyalar için seyrek — panel görününce bekleyen
    /// tazeleme hemen koşar (`expedite`).
    static let presentedRefreshInterval: Duration = .seconds(1)
    static let hiddenRefreshInterval: Duration = .seconds(10)

    /// Dosya izleyicisi → dosya ağacı + git panellerinin canlılığı.
    /// Coalescing (karar 28): tarama uçuştayken gelen event'ler tek bir
    /// follow-up'a çöker; for-await döngüsü asla taramayı beklemez.
    private func startFileTreeBridge() {
        guard fileTreeBridge == nil else { return }
        let layout = shared.layout
        let coalescer = KeyedRefreshCoalescer(
            minimumInterval: { [weak layout] _ in
                layout?.isProjectToolsPresented == false ? Self.hiddenRefreshInterval : Self.presentedRefreshInterval
            },
            sleep: toolsTargetSleep
        ) { [weak self] repoPath in
            await self?.refreshWatchedCheckout(repoPath)
        }
        refreshCoalescer = coalescer
        layout.onProjectToolsPresentedChanged = { [weak self] isPresented in
            guard isPresented, let self, let target = shared.navigation.toolsRepoPath else { return }
            refreshCoalescer?.expedite(target)
        }
        let stream = services.repo.events()
        fileTreeBridge = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { return }
                switch event {
                case .fileTreeChanged(let repoPath): requestRefresh(repoPath, scope: .tree)
                case .gitStateChanged(let repoPath): requestRefresh(repoPath, scope: .git)
                case .reposChanged: break
                }
            }
        }
    }

    private func requestRefresh(_ repoPath: String, scope: RefreshScope) {
        pendingRefreshScopes[repoPath, default: []].formUnion(scope)
        refreshCoalescer?.request(repoPath)
    }

    /// Biriken kapsamı uygular. Çalışma ağacı değişimi geçmişi, depo durumu
    /// değişimi dosya ağacını değiştirmez — eskiden her tik ikisini de
    /// (tam tarama + sekiz git süreci) koşturuyordu.
    private func refreshWatchedCheckout(_ repoPath: String) async {
        let scope = pendingRefreshScopes.removeValue(forKey: repoPath) ?? [.tree, .git]
        // Bırakılmış checkout'un geç gelen tik'i (FSEvents gecikmesi)
        // önbelleği yeniden doğurmaz.
        guard toolsTarget.isLive(repoPath) else { return }
        // Yetenek bilgisi taramada tazelenir: `git init` yalnız `.git`'e yazar,
        // git olarak tanınmayan dizinde depo olayı taramayı da tetikler.
        if scope.contains(.tree) || !isGitRepo(repoPath) {
            await repoStore.loadFileTree(repoPath)
        }
        guard shared.navigation.toolsRepoPath == repoPath, isGitRepo(repoPath) else { return }
        if scope.contains(.git) {
            // Karar 84: remote adresi yapılandırmadır, her tik'te sorulmaz.
            await gitStore.refresh(repoPath, rescanRemote: false)
        } else {
            await gitStore.loadChanges(repoPath)
        }
    }
}
