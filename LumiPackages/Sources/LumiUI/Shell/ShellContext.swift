import LumiKit
import LumiState
import Observation
import SwiftUI

/// Kabuğun TEK bağlamı (Faz 6.1, K33).
///
/// Registry'den dinamik inşa edilen panel öğeleri / route'lar / overlay'ler
/// `init()` ile kurulur ve bağlamı Environment'tan okur — bu yüzden prop
/// drilling'in (RootView → HeaderBar → RepoTabStrip, `usageStores`'un iki
/// yoldan taşınması) yerine tek bir enjeksiyon noktası vardır:
/// `.environment(\.shell, context)`.
///
/// **Facade yok:** `WorkspaceStore` Faz 6.1'de kaldırıldı; kabuk alt store'ları
/// (`navigation` / `layout` / `dialogs`) doğrudan sunar. Burada yalnız BİRDEN
/// FAZLA store'a dokunan koordinasyon intent'leri yaşar — tek store'a giden
/// her şey doğrudan çağrılır.
///
/// Bu dosya bağlamın çekirdeğidir (store'lar, köprüler, türevler). Intent'ler
/// sorumluluğa göre ayrı dosyalardadır:
/// - `ShellContext+NavTerminals` — terminal açma / terminale gitme / Edit modu
/// - `ShellContext+NavProjects` — proje ekleme, projeye gitme, kaldırma, hızlı komutlar
/// - `ShellContext+NavCheckouts` — tab kapatma guard'ı, Close All Sessions, workspace silme
/// - `ShellContext+Remote` — uzak hub terminalleri ve Remote route'unun sayfaları
/// - `ShellContext+CoreFiles` — sağ panel dosya intent'leri, favoriler, link niyetleri
/// - `ShellContext+CoreDialogs` — güncelleme ve Agent History silme onayları
/// - `ShellContext+CoreSettingsDialogs` — proje yolu kaldırma ve token yenileme onayları
/// - `ShellContext+CoreSourceControl` — commit / checkin mesajı üretimi
/// - `ShellContext+CoreActions` — `ShellActions` (sistem yan etkileri)
@Observable
@MainActor
public final class ShellContext {
    // MARK: - Store'lar

    public let navigation: NavigationStore
    public let layout: LayoutStore
    public let dialogs: DialogRouter
    public let terminals: TerminalListStore
    public let repos: RepoStore
    public let workspaces: ProjectWorkspaceStore
    /// Proje hızlı komutları (karar 92).
    public let quickCommands: QuickCommandStore
    /// Proje favori dosyaları (karar 107).
    public let favoriteFiles: FavoriteFileStore
    public let agentHistory: AgentHistoryStore
    public let git: GitStore
    /// Commit mesajı üretimi (karar 47).
    public let commitAssistant: CommitMessageAssistant
    public let fileViewer: FileViewerStore
    public let settings: SettingsStore
    public let remote: RemoteStore
    /// Mac'ten Mac'e remote'un controller tarafı: hub'lar ve terminalleri (karar 143).
    public let remoteController: RemoteControllerStore
    public let sessionSchedule: SessionScheduleStore
    /// Serbest terminallerin konumu (karar 108).
    public let looseTerminals: LooseTerminalStore
    public let toasts: ToastStore
    public let onboarding: OnboardingStore
    /// Sağlayıcı başına kullanım store'u (karar 32).
    public let usage: [AgentProvider: UsageStore]
    /// Model kayıtları (karar 177) — Settings ▸ Agent ▸ Models + `New <model>`.
    public let customModels: CustomModelStore
    /// DeepSeek bakiye göstergesi (karar 75).
    public let deepSeekBalance: DeepSeekBalanceStore
    /// Claude modları (karar 142) — Settings ▸ Agent ▸ Claude Mods.
    public let claudeMods: ClaudeModStore
    /// Claude hesapları (karar 56) — Settings ▸ Accounts + usage popover'ı.
    public let claudeAccounts: ClaudeAccountStore
    /// Codex isolated-home account selection.
    public let codexAccounts: CodexAccountStore
    /// Terminal link eylemleri (karar 57) — tık noktasındaki popover.
    public let terminalLinks: TerminalLinkActionStore
    /// Terminal içi arama çubukları (karar 144) — ⌘F.
    public let terminalSearch: TerminalSearchStore
    /// ⌃Tab terminal değiştiricisi (karar 161).
    public let terminalSwitcher: TerminalSwitcherStore
    /// Terminal kartlarının chat görünümü (karar 154).
    public let terminalChat: TerminalChatStore
    /// Alt bar store'ları (karar 43).
    public let computerAwake: ComputerAwakeStore
    public let resourceUsage: ResourceUsageStore
    /// Settings ▸ About'un sürüm kontrolü (karar 102).
    public let appUpdate: AppUpdateStore
    /// Karar 139: claude terminaline yapıştırılan görseller.
    public let pastedImages: ClaudePastedImageStore

    /// Karar 136: az önce `New View` ile doğan view — sol paneldeki satırı
    /// kısa bir süre parlayıp nabız atar. Oturumluk.
    public internal(set) var highlightedCustomView: CustomViewID?

    /// Bu kabuk bir hub'ın terminalini çiziyor (karar 215); yerel kabukta `nil`.
    @ObservationIgnored var remoteChat: RemoteChatShellActions?

    // MARK: - Köprüler

    @ObservationIgnored public let viewProvider: any TerminalViewProviding
    @ObservationIgnored public let highlighter: any SyntaxHighlighting
    @ObservationIgnored public let markdownParser: any MarkdownParsing
    @ObservationIgnored public let actions: ShellActions

    public init(
        navigation: NavigationStore,
        layout: LayoutStore,
        dialogs: DialogRouter,
        terminals: TerminalListStore,
        repos: RepoStore,
        workspaces: ProjectWorkspaceStore,
        quickCommands: QuickCommandStore,
        favoriteFiles: FavoriteFileStore,
        git: GitStore,
        commitAssistant: CommitMessageAssistant,
        agentHistory: AgentHistoryStore,
        fileViewer: FileViewerStore,
        settings: SettingsStore,
        remote: RemoteStore,
        remoteController: RemoteControllerStore,
        sessionSchedule: SessionScheduleStore,
        looseTerminals: LooseTerminalStore,
        toasts: ToastStore,
        onboarding: OnboardingStore,
        usage: [AgentProvider: UsageStore],
        customModels: CustomModelStore,
        deepSeekBalance: DeepSeekBalanceStore,
        claudeMods: ClaudeModStore = ClaudeModStore(),
        claudeAccounts: ClaudeAccountStore,
        codexAccounts: CodexAccountStore,
        terminalLinks: TerminalLinkActionStore,
        terminalSearch: TerminalSearchStore? = nil,
        terminalSwitcher: TerminalSwitcherStore? = nil,
        terminalChat: TerminalChatStore? = nil,
        computerAwake: ComputerAwakeStore,
        resourceUsage: ResourceUsageStore,
        appUpdate: AppUpdateStore,
        pastedImages: ClaudePastedImageStore = ClaudePastedImageStore(),
        viewProvider: any TerminalViewProviding,
        highlighter: any SyntaxHighlighting,
        markdownParser: any MarkdownParsing,
        actions: ShellActions
    ) {
        self.navigation = navigation
        self.layout = layout
        self.dialogs = dialogs
        self.terminals = terminals
        self.repos = repos
        self.workspaces = workspaces
        self.quickCommands = quickCommands
        self.favoriteFiles = favoriteFiles
        self.git = git
        self.commitAssistant = commitAssistant
        self.agentHistory = agentHistory
        self.fileViewer = fileViewer
        self.settings = settings
        self.remote = remote
        self.remoteController = remoteController
        self.sessionSchedule = sessionSchedule
        self.looseTerminals = looseTerminals
        self.toasts = toasts
        self.onboarding = onboarding
        self.usage = usage
        self.customModels = customModels
        self.deepSeekBalance = deepSeekBalance
        self.claudeMods = claudeMods
        self.claudeAccounts = claudeAccounts
        self.codexAccounts = codexAccounts
        self.terminalLinks = terminalLinks
        self.terminalSearch = terminalSearch ?? TerminalSearchStore(terminals: terminals)
        self.terminalSwitcher = terminalSwitcher
            ?? TerminalSwitcherStore(recency: TerminalRecency(), terminals: terminals, navigation: navigation)
        self.terminalChat = terminalChat ?? TerminalChatStore(terminals: terminals)
        self.computerAwake = computerAwake
        self.resourceUsage = resourceUsage
        self.appUpdate = appUpdate
        self.pastedImages = pastedImages
        self.viewProvider = viewProvider
        self.highlighter = highlighter
        self.markdownParser = markdownParser
        self.actions = actions
    }

    // MARK: - Türevler

    /// `.repo` route'unun projeksiyonu — panel öğelerinin `isAvailable` kapısı.
    public var activeRepoPath: String? { navigation.activeRepoPath }

    /// Karar 136: sağ panelin hedef checkout'u — repo route'unda aktif repo,
    /// All Terminals / Custom View'da seçili terminalin checkout'u.
    public var toolsRepoPath: String? { navigation.toolsRepoPath }

    /// Karar 103: orta alan bir terminal yüzeyiyse kapsamı — repo route'u ya
    /// da All Terminals. Grid/Edit gibi yüzey kontrollerinin kapısı; repo'ya
    /// bağlı eylemler (spawn, hızlı komutlar) `activeRepoPath`'te kalır.
    public var activeTerminalScope: TerminalScope? { navigation.activeRoute.terminalScope }

    /// Checkout'un kullanıcıya görünen adı: proje kökü için proje adı,
    /// yönetilen workspace için `proje / workspace` (Projects panelindeki
    /// hiyerarşinin tek satırlık hâli).
    public func checkoutLabel(for repoPath: String) -> String {
        CheckoutLabel.make(for: repoPath, workspaces: workspaces, repos: repos, navigation: navigation)
    }

    /// Karar 120: checkout'un ait olduğu projenin kimlik rengi. Sahiplik
    /// navigasyonun proje köprüsünden gelir (kök + yönetilen workspace'ler +
    /// worktree'ler); serbest terminal (karar 108) ve rengi olmayan proje `nil`.
    public func projectColor(forCheckout repoPath: String) -> ProjectColor? {
        ProjectColorResolver.color(
            forCheckout: repoPath,
            colors: settings.current.projectColors,
            owningProject: { navigation.projectPath(containing: $0) }
        )
    }

    /// Karar 120: tüm terminallerin rengi — terminal yüzeyinin ortamı.
    public var terminalProjectColors: [TerminalID: ProjectColor] {
        ProjectColorResolver.colors(
            // Renk checkout yolundan çözülür: yalnız yapı gözlenir (karar 207).
            for: terminals.terminalsObservingStructure,
            colors: settings.current.projectColors,
            owningProject: { navigation.projectPath(containing: $0) }
        )
    }

    /// Karar 108: Projects ▸ `Other` grubu — kural ve gruplama `ProjectTree`'de
    /// (telefon ve Lumi araçlarıyla ortak); sahiplik açık tab'ları da sayar.
    /// Grup içi sıra panelin ajan sıralamasıdır (`AgentRow.Model.sorted`),
    /// burada terminal listesinin sırası korunur.
    public var looseTerminalGroups: [LooseTerminalGroup] {
        // Gruplama yapıdan (yol), satırlar kendi terminallerinin hücresinden
        // okunur (karar 207): başka terminalin değişimi `Other`'ı uyandırmaz.
        ProjectTree.looseGroups(
            terminals: terminals.terminalsObservingStructure, ownedPaths: navigation.terminalOwnerPaths
        ).map { group in
            LooseTerminalGroup(
                path: group.path, label: group.label,
                terminals: group.terminals.compactMap { terminals.meta(for: $0.id) }
            )
        }
    }

    public var isFocusMode: Bool { layout.isFocusMode }
}

// MARK: - Environment

private struct ShellContextKey: EnvironmentKey {
    static let defaultValue: ShellContext? = nil
}

public extension EnvironmentValues {
    /// Kabuğun tek Environment girdisi (Faz 6.1).
    var shell: ShellContext? {
        get { self[ShellContextKey.self] }
        set { self[ShellContextKey.self] = newValue }
    }
}

/// `@Environment(\.shell)` sarmalayıcısı: kabuk içindeki her view bağlamın
/// KURULU olduğunu varsayabilsin diye opsiyonelliği tek yerde açar.
@propertyWrapper
struct Shell: DynamicProperty {
    @Environment(\.shell) private var context

    var wrappedValue: ShellContext {
        guard let context else {
            preconditionFailure("ShellContext Environment'a konmadı (RootViewFactory kurar)")
        }
        return context
    }
}
