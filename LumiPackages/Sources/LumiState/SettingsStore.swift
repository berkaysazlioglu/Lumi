import Foundation
import LumiKit
import Observation

/// Settings aynası (karar 3: macOS anlık uygulama — draft/Save/Escape YOK).
/// Her kontrol değişikliği anında config'e yazılır; yan etkiler
/// ConfigSideEffectCoordinator'ın equality-diff'inden akar.
@Observable
@MainActor
public final class SettingsStore: StoreLifecycle {
    public private(set) var current: AppConfig = .defaults

    @ObservationIgnored private let config: any ConfigServicing
    @ObservationIgnored private let toasts: ToastStore
    @ObservationIgnored private let consumer = EventConsumer(label: "settings")
    /// Diske henüz inmemiş yerel yazım sayısı. Sıfırdan büyükken dışarıdan
    /// gelen değer (`configChanged` olayı, `refresh`) optimistik `current`'ı
    /// EZMEZ: olay sırayla uygulanan yazımların ARA hâlini taşır — hızlı
    /// yazılan metin alanında (Session ▸ Prompt) harf kaybına, ardışık
    /// toggle'larda geri sıçramaya yol açıyordu. Son yazım bitince disk
    /// okunur; o arada dışarıdan gelen değişiklikler de oradadır.
    @ObservationIgnored private var pendingWrites = 0
    /// Olaydan uygulanan her değerde artar: uzlaşma okuması uçarken gelen
    /// daha yeni bir olay bayat okumayla ezilmesin.
    @ObservationIgnored private var eventRevision = 0

    public init(config: any ConfigServicing, toasts: ToastStore) {
        self.config = config
        self.toasts = toasts
    }

    public func start() {
        // Stream Task'tan ÖNCE (plan 5.6): abonelik start() dönmeden kurulur.
        consumer.start(
            config.events(),
            prologue: { [weak self] in await self?.reconcileWithDisk() }
        ) { [weak self] event in
            guard let self else { return }
            switch event {
            case .configChanged(_, let new):
                guard pendingWrites == 0 else { return }
                current = new
                eventRevision += 1
            case .loadFailed(let file, let detail):
                // Karar 5: bozuk dosya sessizce defaults'a düşmez, kullanıcı görür.
                toasts.show(.error, title: "\(file) could not be read",
                            message: "Backed up and reset to defaults. \(detail)")
            case .writeFailed(let file, let detail):
                toasts.show(.error, title: "\(file) could not be saved", message: detail)
            }
        }
    }

    public func stop() {
        consumer.stop()
    }

    /// Modal her açılışta taze config çeker (mount'ta değil). Yerel yazım
    /// sürüyorsa bir şey yapmaz — o yazımın uzlaşması diski zaten okuyacak.
    public func refresh() async {
        await reconcileWithDisk()
    }

    public func apply(_ mutate: @escaping @Sendable (inout AppConfig) -> Void) {
        var copy = current
        mutate(&copy)
        current = copy // UI anında yansır; kalıcı yazım + yan etkiler aşağıda
        pendingWrites += 1
        Task { @MainActor in
            await toasts.reporting {
                try await self.config.updateConfig(mutate)
            }
            self.pendingWrites -= 1
            // Optimistik değer diskle uzlaşır (servis normalize edebilir, yazım
            // başarısız olabilir; `updated == old` ise event de gelmez).
            await self.reconcileWithDisk()
        }
    }

    /// `current`'ı diskteki değere çeker — yalnız bekleyen yerel yazım yokken
    /// ve okuma sürerken daha yeni bir olay gelmediyse.
    private func reconcileWithDisk() async {
        guard pendingWrites == 0 else { return }
        let revision = eventRevision
        let fresh = await config.config()
        guard pendingWrites == 0, revision == eventRevision else { return }
        current = fresh
    }

    // MARK: - Bölüm bazlı güncellemeler (yazım anında TAZE `current`'tan okur)

    /// View'ın body-anı snapshot'ına yazması ayar clobber'ına yol açıyordu:
    /// mutasyon burada, yazım anındaki güncel değerin üzerine uygulanır.
    public func updateNotifications(
        _ mutate: @escaping @Sendable (inout NotificationSettings) -> Void
    ) {
        apply { mutate(&$0.notifications) }
    }

    public func updateSessionTrigger(
        _ mutate: @escaping @Sendable (inout SessionTrigger) -> Void
    ) {
        apply { mutate(&$0.sessionTrigger) }
    }

    public func updateUsageAutoRefresh(
        _ mutate: @escaping @Sendable (inout UsageAutoRefresh) -> Void
    ) {
        apply { mutate(&$0.usageAutoRefresh) }
    }

    // MARK: - Alan bazlı kolaylıklar

    public func setProvider(_ provider: AgentProvider) {
        apply { $0.aiProvider = provider }
    }

    public func setTerminalFontSize(_ size: Int) {
        // Sınırların tek tanımı modelde (refactor 5.7): SettingsView slider'ı da
        // `AppConfig.terminalFontSizeRange`'den türer.
        let clamped = AppConfig.clampTerminalFontSize(size)
        apply { $0.terminalFontSize = clamped }
    }

    /// Karar 197: değer en yakın adıma oturtulur (adımların tek tanımı modelde).
    public func setTerminalScrollSpeed(_ speed: Double) {
        let normalized = AppConfig.normalizedTerminalScrollSpeed(speed)
        apply { $0.terminalScrollSpeed = normalized }
    }

    public func setTerminalFontFamily(_ family: String) {
        apply { $0.terminalFontFamily = family }
    }

    /// Karar 206: terminal fontunun kod ligatürleri.
    public func setTerminalFontLigatures(_ enabled: Bool) {
        apply { $0.terminalFontLigatures = enabled }
    }

    public func setTerminalCursorStyle(_ shape: TerminalCursorShape) {
        apply { $0.terminalCursorStyle = shape.rawValue }
    }

    public func setTerminalCursorBlink(_ blink: Bool) {
        apply { $0.terminalCursorBlink = blink }
    }

    public func setNotifications(_ settings: NotificationSettings) {
        apply { $0.notifications = settings }
    }

    public func setAutoMinimizeOnSend(_ enabled: Bool) {
        apply { $0.autoMinimizeOnSend = enabled }
    }

    /// Karar 45: hook tabanlı ajan durumu.
    public func setAgentHooksEnabled(_ enabled: Bool) {
        apply { $0.agentHooksEnabled = enabled }
    }

    /// Karar 121: New Claude dropdown'unun model kısayolları.
    public func setClaudeModelShortcutsEnabled(_ enabled: Bool) {
        apply { $0.claudeModelShortcutsEnabled = enabled }
    }

    /// Karar 208: yeni Claude terminallerinin varsayılan modeli; `nil` = seçilmedi.
    public func setClaudeDefaultModel(_ model: ClaudeModelAlias?) {
        apply { $0.claudeDefaultModel = model }
    }

    /// Karar 208: yeni Claude terminallerinin varsayılan effort'u; `nil` = seçilmedi.
    public func setClaudeDefaultEffort(_ effort: ClaudeEffortLevel?) {
        apply { $0.claudeDefaultEffort = effort }
    }

    /// Karar 160: Projects panelinde ajanları duruma göre sıralama.
    public func setSidebarAgentsSortedByStatus(_ enabled: Bool) {
        apply { $0.sidebarAgentsSortedByStatus = enabled }
    }

    /// Karar 195: Claude terminalleri chat görünümüyle açılsın mı.
    public func setClaudeChatViewByDefault(_ enabled: Bool) {
        apply { $0.claudeChatViewByDefault = enabled }
    }

    /// Karar 214: chat ayarları, yazım anındaki TAZE değerin üzerinde.
    public func updateChat(_ mutate: @escaping @Sendable (inout TerminalChatPreferences) -> Void) {
        apply {
            mutate(&$0.chat)
            $0.chat = $0.chat.normalized()
        }
    }

    /// Karar 142: modun Lumi terminallerindeki Claude'a yüklenmesi.
    public func setClaudeModEnabled(_ modID: String, _ enabled: Bool) {
        apply { $0.claudeMods[modID] = enabled }
    }

    /// Karar 57: düz tıkla açılan terminal link eylemleri.
    public func setTerminalLinkActionsEnabled(_ enabled: Bool) {
        apply { $0.terminalLinkActionsEnabled = enabled }
    }

    /// Karar 62: indeksli kısayolların ⌘/⌃ ekseni. Menü yeniden kurulumu
    /// config yan etkisidir (`AppDelegate`); store AppKit'i tanımaz.
    public func setIndexShortcutStyle(_ style: IndexShortcutStyle) {
        apply { $0.indexShortcutStyle = style }
    }

    public func setSessionTrigger(_ trigger: SessionTrigger) {
        apply { $0.sessionTrigger = trigger }
    }

    public func setUsageAutoRefresh(_ settings: UsageAutoRefresh) {
        apply { $0.usageAutoRefresh = settings }
    }

    public func setUsageIndicators(_ indicators: UsageIndicators) {
        apply { $0.usageIndicators = indicators }
    }

    /// Tek göstergeyi yazım anındaki TAZE değerin üzerinde değiştirir —
    /// bütün yapıyı body-anı snapshot'ından yazmak (`setUsageIndicators`)
    /// arada dışarıdan (Lumi MCP) gelen değişikliği ezerdi.
    public func updateUsageIndicators(
        _ mutate: @escaping @Sendable (inout UsageIndicators) -> Void
    ) {
        apply { mutate(&$0.usageIndicators) }
    }

    public func addAdditionalPath(_ path: String, type: AdditionalPath.PathType) {
        let id = UUID().uuidString
        apply { $0.additionalPaths = AdditionalPath.adding(path, type: type, to: $0.additionalPaths, id: id) }
    }

    public func removeAdditionalPath(id: String) {
        apply { $0.additionalPaths.removeAll { $0.id == id } }
    }

    // MARK: - Karar 120: proje görünümü

    /// Projenin görünümünü yazım anındaki TAZE değerin üzerinde değiştirir;
    /// boşalan görünüm kaydı silinir (diske boş girdi yazılmaz). Anahtar proje
    /// köküdür — workspace/worktree'ler rengi sahiplikten alır.
    public func updateProjectAppearance(
        for projectPath: String,
        _ mutate: @escaping @Sendable (inout ProjectAppearance) -> Void
    ) {
        apply { config in
            var appearance = config.appearance(ofProject: projectPath)
            mutate(&appearance)
            config.projectAppearance[projectPath] = appearance.isEmpty ? nil : appearance
        }
    }

    /// `nil` rengi kaldırır.
    public func setProjectColor(_ color: ProjectColor?, for projectPath: String) {
        updateProjectAppearance(for: projectPath) { $0.color = color }
    }

    /// `nil` ya da varsayılan `house` → varsayılan ikon.
    public func setProjectIcon(_ icon: ProjectIcon?, for projectPath: String) {
        updateProjectAppearance(for: projectPath) { $0.setIcon(icon) }
    }

    /// Kırpılır ve sınırlanır; boş ya da `main` → varsayılan başlık.
    public func setProjectRootTitle(_ title: String, for projectPath: String) {
        updateProjectAppearance(for: projectPath) { $0.setRootTitle(title) }
    }

    /// `Reset`: projeyi bugünkü görünüme döndürür.
    public func resetProjectAppearance(for projectPath: String) {
        apply { $0.projectAppearance[projectPath] = nil }
    }
}
