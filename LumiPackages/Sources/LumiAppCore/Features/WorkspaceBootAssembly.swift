import Foundation
import LumiKit
import LumiState
import LumiTerminal

/// Repo/workspace yüklendikten SONRA anlamlı olan workspace boot durumu
/// (refactor 3.3, `.ui` fazı):
///
/// - **Onboarding kapısı:** ilk çalıştırmada sihirbaz açılır (design/03 §4).
/// - **Karar 23/80 oturum devamı:** önceki çalıştırmada persist edilen
///   Claude/Codex oturumları, açık tab'ı duran repo'larda ve dizini duran
///   serbest konumlarda (karar 108) yeniden spawn edilir. `shutdown()`
///   simetriktir ve canlı oturumları persist eder — `.ui` fazı ilk yıkılan faz
///   olduğu için persist, terminal feature'ının `killAll()`'undan ÖNCE koşar.
/// - **Karar 90 crash checkpoint'i:** aynı liste yalnız quit'te değil, canlı
///   küme her değiştiğinde (`.spawned` / `.exited` / `.codexSessionIDChanged` /
///   `.claudeSessionIDChanged` / `.providerChanged`)
///   yeniden yazılır; böylece crash / SIGKILL / güç kesintisinde de son
///   snapshot diskte durur. Kapanışta tüketici ÖNCE susturulur ki `killAll()`'ın
///   `.exited`'ları son snapshot'ı boş listeyle ezmesin.
/// - **Karar 103 All Terminals sırası:** resume listesinin eşidir — aynı
///   checkpoint'te yazılır, açılışta resume spawn'larından ÖNCE geri kurulur.
/// - **Karar 135 Custom View'lar:** aynı kalıp — ad + üye sırası checkpoint'te
///   yazılır, açılışta spawn'lardan ÖNCE kurulur; spawn'lar bitince doğmayan
///   üyeler düşer ve üyesiz kalan view silinir.
@MainActor
final class WorkspaceBootAssembly: FeatureAssembly {
    let bootstrapPhase = BootstrapPhase.ui

    private var services: (any ServiceRegistry)!
    private var shared: SharedStores!
    private var checkpointTask: Task<Void, Never>?
    /// Onboarding akışının state'i (refactor 5.8) — `RootView` bunu okur.
    private(set) var onboarding: OnboardingStore!

    func build(services: any ServiceRegistry, shared: SharedStores) {
        self.services = services
        self.shared = shared
        onboarding = OnboardingStore(
            system: services.system,
            settings: shared.settings,
            toasts: shared.toasts,
            onComplete: { [weak shared] in
                shared?.dialogs.isOnboardingActive = false
                // Karar 119: ilk açılış projesiz başlar — All Terminals'ta.
                shared?.navigation.setRoute(.content(.allTerminals))
            }
        )
    }

    func start() async {
        shared.dialogs.isOnboardingActive = await services.config.isFirstRun()
        await resumeAgentSessions()
        startCheckpointing()
    }

    func shutdown() async {
        checkpointTask?.cancel()
        checkpointTask = nil
        shared.terminals.onOrderChanged = nil
        // killAll'dan ÖNCE provider-owned kimlikler persist edilir. Codex'in
        // CODEX_HOME'u da thread rollout'unun bulunduğu hesapla birlikte sabitlenir.
        await checkpointResumeSessions()
    }

    /// Canlı terminallerin resume listesini `ui-state.json`'a yazar (karar 90).
    /// Debounce ve "değişmediyse yazma" `ConfigService`'tedir.
    private func checkpointResumeSessions() async {
        let live = Self.inDisplayOrder(services.terminal.terminals, order: shared.terminals.terminals)
        let resumeSessions = Self.resumeSessions(from: live)
        // Servisin canlı kümesi üzerinden: store spawn'ı henüz uygulamamış
        // olsa da yeni terminal sıranın sonunda diske iner.
        let allTerminalsOrder = shared.terminals.allArrangement.persistedKeys(live)
        let customViews = shared.terminals.customViews.persisted(live)
        await services.config.updateUIState {
            $0.resumeSessions = resumeSessions
            $0.allTerminalsOrder = allTerminalsOrder
            // Anahtar hiç yokken boş liste yazılmaz; bir kez yazıldıysa boş
            // hâli de yazılır — silinen view açılışta geri doğmasın.
            if !customViews.isEmpty || $0.customViews != nil {
                $0.customViews = customViews
            }
        }
    }

    /// Terminal kümesini değiştiren her olayda snapshot yenilenir. Stream,
    /// Task'tan ÖNCE alınır (`events()` nonisolated): abonelik `start()` dönmeden
    /// kurulmuş olur.
    private func startCheckpointing() {
        guard checkpointTask == nil else { return }
        // Karar 97: elle sıralama servis olayı üretmez — sıra da diskte dursun.
        shared.terminals.onOrderChanged = { [weak self] in
            Task { @MainActor in await self?.checkpointResumeSessions() }
        }
        let stream = services.terminal.events()
        checkpointTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { return }
                // Tab'ı kapalı checkout'ta doğan terminal (Lumi araçları,
                // telefon) resume filtresine girsin diye tab'ı açık sayılır.
                if case .spawned(let meta) = event {
                    self.shared.navigation.registerOpenTab(meta.repoPath)
                }
                guard Self.affectsResumeSessions(event) else { continue }
                await self.checkpointResumeSessions()
            }
        }
    }

    static func affectsResumeSessions(_ event: TerminalEvent) -> Bool {
        switch event {
        // Karar 140: sağlayıcı da girer — resume kapısı (`provider`) ona bakar.
        case .spawned, .exited, .codexSessionIDChanged, .claudeSessionIDChanged, .providerChanged,
             .claudeLaunchArgumentsChanged, .claudeAccountChanged:
            return true
        case .statusChanged, .titleChanged, .awaitingDecisionChanged, .bell,
             .writeFailed, .stalled, .viewFocused, .linkActivated, .interruptInferred:
            return false
        }
    }

    /// Karar 97: servis listesi spawn sırasındadır; elle sıralama yalnız
    /// store'dadır. Canlı küme store sırasına dizilir, store'a henüz
    /// yansımamış terminaller (spawn yarışı) kendi aralarındaki sırayla sona
    /// eklenir. Resume spawn'ları bu sırayla koştuğu için sıra açılışta döner.
    static func inDisplayOrder(_ live: [TerminalMeta], order: [TerminalMeta]) -> [TerminalMeta] {
        let rank = Dictionary(order.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = live
            .compactMap { meta in rank[meta.id].map { (rank: $0, meta: meta) } }
            .sorted { $0.rank < $1.rank }
            .map(\.meta)
        return known + live.filter { rank[$0.id] == nil }
    }

    static func resumeSessions(from terminals: [TerminalMeta]) -> [ResumeSession] {
        terminals.compactMap { meta in
            if meta.provider == .codex, let id = meta.codexSessionID,
               CodexSessionCommand.isSafe(id), let home = meta.codexHome {
                return ResumeSession(
                    repoPath: meta.repoPath,
                    sessionID: id,
                    provider: .codex,
                    codexHome: home
                )
            }
            guard meta.provider != .codex, let id = meta.claudeSessionID else { return nil }
            // Karar 140: hook'tan öğrenilen kimlik yalnız claude hâlâ koşarken —
            // `SessionEnd` gelmeden ölen claude'un shell'i claude olarak dönmesin.
            if meta.isClaudeSessionAdopted, meta.provider != .claude { return nil }
            // Karar 190: konuşma doğduğu hesapla geri açılır (boş dize = System default).
            return ResumeSession(
                repoPath: meta.repoPath, sessionID: id, arguments: meta.claudeLaunchArguments ?? [],
                claudeConfigDir: meta.claudeConfigDir ?? ClaudeConfigDirectoryEnvironment.systemDefaultOverride
            )
        }
    }

    /// Kayıtlar tek seferlik tüketilir: spawn'lar bittikten sonra liste canlı
    /// terminallerden yeniden üretilir — spawn başarısız olan ya da tab'ı
    /// kapanmış repo'nun bayat kaydı sonraki açılışa sarkmaz; başarılı resume
    /// aynı kimliği taşıdığından zincir kesintisiz sürer.
    private func resumeAgentSessions() async {
        let state = await services.config.uiState()
        // Karar 103: doğacak oturumlar All Terminals'taki eski yerlerine otursun.
        shared.terminals.restoreAllArrangement(state.allTerminalsOrder)
        // Karar 135: aynı gerekçe — doğan oturum kendi view'ına döner.
        shared.terminals.restoreCustomViews(state.customViews ?? [])
        let entries = state.resumeSessions
        if !entries.isEmpty {
            await spawnResumedSessions(entries)
        }
        shared.terminals.finishCustomViewRestore(aliveTerminals: services.terminal.terminals)
        settleCustomViewRoute()
        guard !entries.isEmpty else { return }
        await checkpointResumeSessions()
    }

    /// Karar 135: `activeRoute` artık var olmayan bir view'ı gösteriyorsa
    /// All Terminals'a düşülür; var olmayan view'ların yerleşimleri temizlenir.
    private func settleCustomViewRoute() {
        let existing = Set(shared.terminals.customViews.views.map(\.id))
        shared.layout.pruneCustomViewLayouts(keeping: existing)
        if let view = shared.navigation.activeRoute.terminalScope?.customViewID, !existing.contains(view) {
            shared.navigation.setRoute(.content(.allTerminals))
        }
    }

    /// Karar 108: açık tab'ı duran repo'nun kaydı ile, dizini hâlâ duran
    /// serbest terminal kaydı geri açılır. Projeye ait ama tab'ı kapalı yol
    /// atlanır (eski davranış); silinmiş serbest dizin sessizce düşer —
    /// spawn sonrası liste canlı terminallerden yeniden yazılır.
    static func resumableEntries(
        _ entries: [ResumeSession],
        isOpenTab: (String) -> Bool,
        isLoose: (String) -> Bool,
        directoryExists: (String) -> Bool = LooseTerminalStore.isDirectory
    ) -> [ResumeSession] {
        entries.filter { entry in
            isOpenTab(entry.repoPath) || (isLoose(entry.repoPath) && directoryExists(entry.repoPath))
        }
    }

    private func spawnResumedSessions(_ entries: [ResumeSession]) async {
        let navigation = shared.navigation
        let resumable = Self.resumableEntries(
            entries,
            isOpenTab: { navigation.openTabs.contains($0) },
            isLoose: { navigation.isLooseTerminalPath($0) }
        )
        for entry in resumable {
            switch entry.provider {
            case .claude:
                // Yalnız hâlâ geçerli, güvenilir bir hesabın home'u kabul edilir;
                // yoksa seçili hesap. Boş dize terminal servisine "System default" der.
                let directory = await services.claudeAccounts.resolvedResumeConfigDirectory(entry.claudeConfigDir)
                shared.terminals.spawn(
                    in: entry.repoPath,
                    command: ClaudeSessionCommand.resumeCommand(sessionID: entry.sessionID, arguments: entry.arguments),
                    environment: [
                        ClaudeConfigDirectoryEnvironment.variable:
                            directory ?? ClaudeConfigDirectoryEnvironment.systemDefaultOverride,
                    ]
                )
            case .codex:
                let pinnedHome = await services.codexAccounts.resolvedResumeHome(entry.codexHome)
                let home = if let pinnedHome {
                    pinnedHome
                } else {
                    await services.codexAccounts.selectedHome()
                }
                let command = CodexSessionCommand.resumeCommand(sessionID: entry.sessionID) ?? "codex"
                shared.terminals.spawn(
                    in: entry.repoPath,
                    command: command,
                    environment: ["CODEX_HOME": home]
                )
            }
        }
    }
}
