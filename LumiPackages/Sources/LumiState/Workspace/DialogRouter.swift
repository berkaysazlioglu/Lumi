import Foundation
import LumiKit
import Observation

/// Close-tab guard dialogunun sunum verisi.
public struct CloseTabDialogState: Equatable, Sendable {
    public let repoPath: String
    public let repoName: String
    public let minimizedCount: Int
    /// Karar 66: onay bir PROJEYİ mi yoksa tek bir checkout'u mu kapatıyor.
    /// Aynı dialog zinciri iki akışı da taşır; onay yalnız burada ayrışır.
    public let isProject: Bool

    public init(
        repoPath: String,
        repoName: String,
        minimizedCount: Int,
        isProject: Bool = false
    ) {
        self.repoPath = repoPath
        self.repoName = repoName
        self.minimizedCount = minimizedCount
        self.isProject = isProject
    }
}

/// Workspace silme onayının sunum verisi (karar 51).
public struct DeleteWorkspaceDialogState: Equatable, Sendable {
    public let workspace: ProjectWorkspace
    /// Silmeyle birlikte kapanacak canlı terminal sayısı.
    public let sessionCount: Int

    public init(workspace: ProjectWorkspace, sessionCount: Int) {
        self.workspace = workspace
        self.sessionCount = sessionCount
    }
}

/// `Close All Sessions` onayının sunum verisi (karar 158–159): projenin bütün
/// checkout'ları ya da tek bir checkout (kök / workspace / worktree).
/// Sayı dialog açılırken alınır; onay anında kapanan küme yeniden çözülür.
public struct CloseProjectSessionsDialogState: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// Proje yolu — kök + bütün workspace/worktree checkout'ları.
        case project(String)
        /// Yalnız bu checkout'un terminalleri.
        case checkout(String)
    }

    public let target: Target
    /// Dialogda görünen ad (proje adı ya da checkout başlığı).
    public let name: String
    public let sessionCount: Int

    public init(target: Target, name: String, sessionCount: Int) {
        self.target = target
        self.name = name
        self.sessionCount = sessionCount
    }
}

/// Agent History oturum silme onayının sunum verisi (karar 53).
public struct DeleteAgentSessionDialogState: Equatable, Sendable {
    public let entry: AgentHistoryEntry
    /// Listenin yenileneceği proje.
    public let projectPath: String

    public init(entry: AgentHistoryEntry, projectPath: String) {
        self.entry = entry
        self.projectPath = projectPath
    }
}

/// Claude hesabı silme onayının sunum verisi (karar 56, karar 190).
public struct RemoveClaudeAccountDialogState: Equatable, Sendable {
    public let account: ClaudeAccount
    /// Silinecek hesap yeni terminallerin hesabı mı (seçim System default'a döner).
    public let isActive: Bool
    /// Bu hesapla şu an çalışan terminal sayısı — onay bunu söyler.
    public let runningTerminalCount: Int

    public init(account: ClaudeAccount, isActive: Bool, runningTerminalCount: Int = 0) {
        self.account = account
        self.isActive = isActive
        self.runningTerminalCount = runningTerminalCount
    }
}

/// Karar 191 (+ eki): terminalin Claude hesabını değiştirme dialogu — her
/// geçişte sorulur: aynı konuşmaya devam mı, yeni oturum mu.
public struct SwitchTerminalAccountDialogState: Equatable, Sendable {
    public let terminalID: TerminalID
    public let terminalTitle: String
    public let target: ClaudeAccountSelection
    public let targetLabel: String
    /// Devam edilecek konuşma var mı (oturum kimliği biliniyor).
    public let canContinue: Bool
    /// Task'e bağlı terminal — yeni oturum task bağlamını koparacağı için sunulmaz.
    public let isTaskBound: Bool
    /// Turn sürüyor ya da karar bekliyor — geçiş onu durdurur.
    public let isBusy: Bool

    public init(
        terminalID: TerminalID, terminalTitle: String, target: ClaudeAccountSelection, targetLabel: String,
        canContinue: Bool = true, isTaskBound: Bool = false, isBusy: Bool = false
    ) {
        self.terminalID = terminalID
        self.terminalTitle = terminalTitle
        self.target = target
        self.targetLabel = targetLabel
        self.canContinue = canContinue
        self.isTaskBound = isTaskBound
        self.isBusy = isBusy
    }

    /// `New Session` sunulur mu (task'e bağlı ve devam edilebilir terminalde hayır).
    public var offersNewSession: Bool { !(isTaskBound && canContinue) }
}

public struct RemoveCodexAccountDialogState: Equatable, Sendable {
    public let account: CodexAccount
    public let isActive: Bool

    public init(account: CodexAccount, isActive: Bool) {
        self.account = account
        self.isActive = isActive
    }
}

/// Güncelleme onayının sunum verisi (karar 118): kapanınca ölecek terminal
/// sayısı dialog açıldığı an sabitlenir.
public struct InstallUpdateDialogState: Equatable, Sendable {
    public let version: String
    public let terminalCount: Int
    /// `Install on Quit` zaten seçili — ikinci buton geri almaya döner.
    public let isScheduledOnQuit: Bool

    public init(version: String, terminalCount: Int, isScheduledOnQuit: Bool) {
        self.version = version
        self.terminalCount = terminalCount
        self.isScheduledOnQuit = isScheduledOnQuit
    }
}

/// Favori dosya modalının bağlamı (karar 107): arama `checkoutPath`'in
/// ağacında yapılır, kayıt `projectPath`'e yazılır. `relinkID` doluysa modal
/// kayıp bir favoriyi yeni yerine bağlamak için açılmıştır.
public struct FavoriteFilesDialogState: Equatable, Sendable {
    public let projectPath: String
    public let checkoutPath: String
    public let relinkID: String?
    /// Arama kutusunun başlangıç metni (yeniden bağlamada eski dosya adı).
    public let initialQuery: String

    public init(projectPath: String, checkoutPath: String, relinkID: String? = nil, initialQuery: String = "") {
        self.projectPath = projectPath
        self.checkoutPath = checkoutPath
        self.relinkID = relinkID
        self.initialQuery = initialQuery
    }
}

/// Settings ▸ General ▸ Project Paths satırını kaldırma onayı. Etkilenen
/// projeler dialog açılırken bir kez çözülür (`projectNames(removedWith:from:)`).
public struct RemoveProjectPathDialogState: Equatable, Sendable {
    public let entry: AdditionalPath
    /// Kaldırılınca Projects panelinden düşecek projelerin adları.
    public let affectedProjects: [String]

    public init(entry: AdditionalPath, affectedProjects: [String]) {
        self.entry = entry
        self.affectedProjects = affectedProjects
    }

    /// Yolun kaldırılmasıyla keşiften düşecek projeler (saf). Kök: o kökün
    /// altında bulunan projeler; tekil repo: yalnız kendisi — başka bir kökün
    /// altında da bulunduysa (keşif ilk kaynağı yazar) projede kalır.
    public static func projectNames(removedWith entry: AdditionalPath, from projects: [Repo]) -> [String] {
        projects.filter { project in
            switch (entry.type, project.source) {
            case (.root, .additionalRoot(let path, _)):
                return AdditionalPath.isSameFolder(path, entry.path)
            case (.repo, .standalone):
                return AdditionalPath.isSameFolder(project.path, entry.path)
            default:
                return false
            }
        }
        .map(\.name)
    }
}

/// Karar 120: proje görünümü modalı. `projectPath` düzenlenen projedir —
/// açılışta sağ tıklanan proje; modal içindeki listeden başka projeye geçmek
/// durumu `DialogRouter.selectProjectAppearance` ile değiştirir.
public struct ProjectAppearanceDialogState: Equatable, Sendable {
    public let projectPath: String

    public init(projectPath: String) {
        self.projectPath = projectPath
    }
}

/// Kabuğun modal/overlay durumu — TEK alan (refactor 5.2).
///
/// Önceden beş bağımsız bayrak vardı (`isRepoSelectorOpen`, `isSettingsOpen`,
/// `isOnboardingActive`, `closeTabDialog`, `quitDialogTerminalCount`); 2^5
/// durumun yalnız 6'sı geçerliydi ve "şu an bir overlay açık mı?" sorusu her
/// çağrı yerinde elle `||` listesi olarak yeniden yazılıyordu. Sum type ile
/// geçersiz durumlar TEMSİL EDİLEMEZ ve türevler yapısal olarak gelir.
public enum ActiveDialog: Equatable, Sendable {
    case none
    case repoSelector
    case sidebarProjectSelector
    case createWorkspace(projectPath: String)
    /// Projenin hızlı komut düzenleyicisi (karar 92).
    case quickCommands(projectPath: String)
    /// Favori dosya arama/yönetim modalı (karar 107).
    case favoriteFiles(FavoriteFilesDialogState)
    /// Proje görünümü: renk + kök checkout ikonu/başlığı (karar 120).
    case projectAppearance(ProjectAppearanceDialogState)
    case settings
    case onboarding
    case closeTab(CloseTabDialogState)
    case deleteWorkspace(DeleteWorkspaceDialogState)
    /// Karar 158: proje sağ tık ▸ `Close All Sessions` onayı.
    case closeProjectSessions(CloseProjectSessionsDialogState)
    case deleteAgentSession(DeleteAgentSessionDialogState)
    case removeClaudeAccount(RemoveClaudeAccountDialogState)
    case switchTerminalAccount(SwitchTerminalAccountDialogState)
    case removeCodexAccount(RemoveCodexAccountDialogState)
    case quit(terminalCount: Int)
    /// Karar 118: `Restart to Update` onayı.
    case installUpdate(InstallUpdateDialogState)
    /// Settings ▸ General: proje yolunu (kök / tekil repo) kaldırma onayı.
    case removeProjectPath(RemoveProjectPathDialogState)
    /// Remote ▸ Mobile (Settings ▸ Remote ve Remote route'u): telefon
    /// eşleştirme token'ını yenileme onayı — eşleşmiş telefonlar düşer.
    case regenerateMobileToken

    public var isPresented: Bool { self != .none }

    /// Settings'in İÇİNDEN açılan onaylar: Settings açıkken sunulunca onu
    /// kapatmaz, üstüne biner; onay kapanınca Settings'e dönülür. Önceden
    /// tek alanlık `active` Settings'i siliyordu — hesap silme onayı Settings'i
    /// kapatıyor, kullanıcı onaydan sonra pencerede kalıyordu. Quit bilinçli
    /// olarak dışarıda: iptali `.terminateLater`'ı yanıtlamak zorundadır.
    public var stacksOverSettings: Bool {
        switch self {
        case .removeProjectPath, .regenerateMobileToken, .removeClaudeAccount, .removeCodexAccount, .installUpdate:
            true
        default:
            false
        }
    }

    /// Terminal girdisini bloklaması gereken overlay'ler (Faz 6.5
    /// `OverlayDescriptor.blocksTerminalInput` bunun yerine geçecek).
    public var isInputBlockingOverlay: Bool {
        switch self {
        case .none: false
        case .repoSelector, .sidebarProjectSelector, .createWorkspace, .quickCommands, .favoriteFiles, .projectAppearance, .settings,
             .onboarding, .closeTab,
             .deleteWorkspace, .closeProjectSessions, .deleteAgentSession, .removeClaudeAccount, .removeCodexAccount,
             .switchTerminalAccount, .quit, .installUpdate, .removeProjectPath, .regenerateMobileToken: true
        }
    }
}

/// Hangi modalın açık olduğunun tek otoritesi (refactor 5.2).
@Observable
@MainActor
public final class DialogRouter {
    public private(set) var active: ActiveDialog = .none {
        // Settings yalnız Settings'e ait bir onayın altında kalabilir; `active`
        // başka bir yoldan (quit, proje görünümü) değişse de bayrak sızmaz.
        didSet { if !active.stacksOverSettings { isSettingsBeneath = false } }
    }

    /// Açık onay Settings'in üstünde mi (`ActiveDialog.stacksOverSettings`):
    /// Settings altta çizilmeye devam eder ve onay kapanınca geri gelir.
    public private(set) var isSettingsBeneath = false

    /// RepoSelector grup collapse durumu — session-local, persist edilmez
    /// (collapsedGroups paritesi). Dialog kapansa da korunur.
    public var collapsedRepoGroups: Set<String> = []

    /// Quit-onay çözümü app delegate'e köprülenir (.terminateLater akışı).
    @ObservationIgnored public var onQuitResolved: ((Bool) -> Void)?

    public init() {}

    // MARK: - Türevler

    public var isInputBlockingOverlayOpen: Bool { active.isInputBlockingOverlay }

    public var closeTabDialog: CloseTabDialogState? {
        guard case .closeTab(let state) = active else { return nil }
        return state
    }

    public var deleteWorkspaceDialog: DeleteWorkspaceDialogState? {
        guard case .deleteWorkspace(let state) = active else { return nil }
        return state
    }

    public var closeProjectSessionsDialog: CloseProjectSessionsDialogState? {
        guard case .closeProjectSessions(let state) = active else { return nil }
        return state
    }

    public var deleteAgentSessionDialog: DeleteAgentSessionDialogState? {
        guard case .deleteAgentSession(let state) = active else { return nil }
        return state
    }

    public var switchTerminalAccountDialog: SwitchTerminalAccountDialogState? {
        guard case .switchTerminalAccount(let state) = active else { return nil }
        return state
    }

    public var removeClaudeAccountDialog: RemoveClaudeAccountDialogState? {
        guard case .removeClaudeAccount(let state) = active else { return nil }
        return state
    }

    public var removeCodexAccountDialog: RemoveCodexAccountDialogState? {
        guard case .removeCodexAccount(let state) = active else { return nil }
        return state
    }

    public var removeProjectPathDialog: RemoveProjectPathDialogState? {
        guard case .removeProjectPath(let state) = active else { return nil }
        return state
    }

    public var installUpdateDialog: InstallUpdateDialogState? {
        guard case .installUpdate(let state) = active else { return nil }
        return state
    }

    public var projectAppearanceDialog: ProjectAppearanceDialogState? {
        guard case .projectAppearance(let state) = active else { return nil }
        return state
    }

    /// Modal açıkken düzenlenen projeyi değiştirir; başka bir modal açıksa
    /// hiçbir şey yapmaz (modal dışından kazara açılmaz).
    public func selectProjectAppearance(_ projectPath: String) {
        guard projectAppearanceDialog != nil else { return }
        active = .projectAppearance(ProjectAppearanceDialogState(projectPath: projectPath))
    }

    public var quitDialogTerminalCount: Int? {
        guard case .quit(let count) = active else { return nil }
        return count
    }

    public func isPresenting(_ dialog: ActiveDialog) -> Bool { active == dialog }

    /// Parametresiz dialog'lar için okuma+yazma adaptörleri. Kapatma YALNIZ o
    /// dialog açıkken etkilidir (`dismiss(_:)`) — bayrak set'i başka bir modalı
    /// kazara kapatmaz.
    public var isRepoSelectorOpen: Bool {
        get { isPresenting(.repoSelector) }
        set { setPresented(.repoSelector, newValue) }
    }

    /// Settings açılırken istenen sekme (karar 56: "Manage Accounts…",
    /// karar 102: menüdeki About). Panel onu bir kez okuyup tüketir; istek
    /// yoksa Settings her açılışta General'de başlar (karar 102).
    public private(set) var requestedSettingsTab: String?

    public func openSettings(tab: String? = nil) {
        requestedSettingsTab = tab
        present(.settings)
    }

    public func consumeRequestedSettingsTab() -> String? {
        defer { requestedSettingsTab = nil }
        return requestedSettingsTab
    }

    /// Settings ekranda mı — kendisi açık ya da üstünde ona ait bir onay var.
    /// Yazma yalnız Settings'in kendisini açar/kapatır (`dismiss(.settings)`
    /// üstte onay varken etkisizdir).
    public var isSettingsOpen: Bool {
        get { isPresenting(.settings) || isSettingsBeneath }
        set { setPresented(.settings, newValue) }
    }

    /// Settings'in kapatma yolları (✕, Esc, dışarı tıklama): üstte Settings'e
    /// ait bir onay açıksa önce yalnız o kapanır.
    public func dismissSettings() {
        if isSettingsBeneath {
            dismiss(active)
        } else {
            dismiss(.settings)
        }
    }

    public var isOnboardingActive: Bool {
        get { isPresenting(.onboarding) }
        set { setPresented(.onboarding, newValue) }
    }

    public func setPresented(_ dialog: ActiveDialog, _ presented: Bool) {
        if presented {
            present(dialog)
        } else {
            dismiss(dialog)
        }
    }

    // MARK: - Sunum

    /// Settings açıkken Settings'e ait bir onay sunulursa Settings altta kalır
    /// (`stacksOverSettings`); başka her dialog Settings'in yerini alır.
    public func present(_ dialog: ActiveDialog) {
        let keepsSettings = dialog.stacksOverSettings && isSettingsOpen
        active = dialog
        isSettingsBeneath = keepsSettings
    }

    /// Ne açıksa kapatır — altta bekleyen Settings dahil.
    public func dismiss() {
        active = .none
    }

    /// Yalnız BELİRTİLEN dialog açıksa kapatır — bayrak adaptörlerinin
    /// (`isSettingsOpen = false`) başka bir modalı yanlışlıkla kapatmasını
    /// engeller. Onay Settings'in üstündeyse Settings'e dönülür.
    public func dismiss(_ dialog: ActiveDialog) {
        guard active == dialog else { return }
        active = isSettingsBeneath ? .settings : .none
    }

    // MARK: - Quit akışı

    /// Karar 118: `Restart Now` kullanıcının onayıyla başlar; aynı kapanışta
    /// quit dialogu ikinci kez sorulmaz. Bayrak bir sonraki
    /// `applicationShouldTerminate`'te tüketilir (`terminate` onu senkron çağırır).
    @ObservationIgnored public private(set) var isQuitPreconfirmed = false

    public func preconfirmQuit() {
        isQuitPreconfirmed = true
    }

    public func consumeQuitPreconfirmation() -> Bool {
        defer { isQuitPreconfirmed = false }
        return isQuitPreconfirmed
    }

    public func presentQuitDialog(terminalCount: Int) {
        active = .quit(terminalCount: terminalCount)
    }

    public func resolveQuit(_ shouldQuit: Bool) {
        if case .quit = active { active = .none }
        onQuitResolved?(shouldQuit)
    }
}
