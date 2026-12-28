import Foundation

/// `~/.lumi/config.json` şeması (gerçek dosyayla doğrulandı).
/// Alan adları diskteki JSON anahtarlarıyla birebir aynıdır (karar 9).
///
/// **Persistence yalnız `ConfigCodec` üzerinden — karar 9.** Tip `Codable`
/// DEĞİLDİR: disk formatı ham-dict + tipli-overlay merge'iyle yazılır
/// (bilinmeyen/legacy anahtarlar korunur). Bir `Codable` conformance'ı burada
/// "encode edilebilir" yanılsaması yaratır ve karar 9'u sessizce ihlal eden bir
/// yazım yolunun kapısını açar.
public struct AppConfig: Sendable, Equatable {
    /// Legacy projeler kökü. Arayüzde yoktur; açılışta `additionalPaths`'e
    /// `root` olarak taşınıp boşaltılır (`LegacyProjectsRootMigration`).
    /// Format değişmesin diye bu sürümde hâlâ okunur/yazılır (karar 9).
    public var projectsRoot: String
    /// Onboarding tamamlandı mı. Additive (karar 9): yoksa legacy kuraldan
    /// türer — `projectsRoot` doluysa kullanıcı onboarding'i geçmiştir.
    public var onboardingCompleted: Bool
    public var additionalPaths: [AdditionalPath]
    /// Independently selected projects shown in the sidebar. Additive (karar
    /// 9): yoksa boş; `additionalPaths` ile migration yapılmaz.
    public var sidebarProjectPaths: [String]
    public var aiProvider: AgentProvider
    public var theme: String
    public var terminalFontSize: Int
    /// Terminal font ailesi. Boş = bundle'daki JetBrains Mono (default).
    /// Additive (karar 9): yoksa "".
    public var terminalFontFamily: String
    /// Caret şekli (`TerminalCursorShape.rawValue`). Additive (karar 9):
    /// yoksa/geçersizse "block".
    public var terminalCursorStyle: String
    /// Caret yanıp-sönmesi. Additive (karar 9): yoksa true.
    public var terminalCursorBlink: Bool
    /// Karar 197: terminal kaydırma hızı çarpanı (trackpad / tekerlek adımı
    /// başına). Değer her zaman `terminalScrollSpeedSteps`'ten biridir.
    /// Additive (karar 9): yoksa/geçersizse 1.
    public var terminalScrollSpeed: Double
    /// Karar 206: terminal fontunun kod ligatürleri (`->`, `!=`, `=>` birleşik
    /// çizimi). Kapalıyken satır şekillendirme yaklaşık yarı maliyetlidir.
    /// Additive (karar 9): yoksa false.
    public var terminalFontLigatures: Bool
    public var notifications: NotificationSettings
    /// Mesaj gönderilen (working'e geçen) terminal otomatik minimize edilir;
    /// turn bitince ya da girdi beklenince otomatik restore edilir (karar 24).
    /// Additive (karar 9): yoksa kapalı default.
    public var autoMinimizeOnSend: Bool
    /// Zamanlanmış oturum tetikleyicisi (günlük belirli saatte Claude oturumunu
    /// başlatan otomatik prompt). Additive (karar 9): yoksa kapalı default.
    public var sessionTrigger: SessionTrigger
    /// Kullanım göstergesinin otomatik tazelenmesi (opt-in, karar 20). Additive
    /// (karar 9): yoksa kapalı default.
    public var usageAutoRefresh: UsageAutoRefresh
    /// Topbar'da hangi sağlayıcıların kullanım göstergesinin görüneceği
    /// (karar 32). Additive (karar 9): yoksa claude açık / codex kapalı.
    public var usageIndicators: UsageIndicators
    /// Alt bardaki "Keep computer awake" modu (karar 43). Additive (karar 9):
    /// yoksa/geçersizse `off`.
    public var computerAwakeMode: ComputerAwakeMode
    /// Kapak kapalıyken uyku engelini (`pmset disablesleep`) Lumi açtı ve
    /// çıkışta geri alması gerekiyor (karar 122). Additive (karar 9): yoksa kapalı.
    public var lidSleepDisabledByLumi: Bool
    /// Claude/Codex hook'larının kurulup terminal durumunun hook'lardan okunması
    /// (karar 45). Kapatılınca yönetilen girdiler sağlayıcı ayarlarından silinir
    /// ve durum yalnız OSC/çıktı sezgisiyle türer. Additive (karar 9): yoksa açık.
    public var agentHooksEnabled: Bool
    /// ⌃1…⌃9 / ⌘1…⌘9 indeksli kısayolların hangi eksene bağlandığı (karar 62).
    /// Additive (karar 9): yoksa/geçersizse karar 59 düzeni (`repoOnControl`).
    public var indexShortcutStyle: IndexShortcutStyle
    /// Terminalde bir link/path'e DÜZ tıklayınca eylem popover'ının açılması
    /// (karar 57). Kapalıyken düz tık terminale aittir (seçim/caret) ve link
    /// yalnız ⌘ / ⇧⌘ ile açılır. Additive (karar 9): yoksa açık.
    public var terminalLinkActionsEnabled: Bool
    /// New Claude dropdown'unun başında model kısayolları (Fable / Opus /
    /// Sonnet / Haiku — karar 121). Additive (karar 9): yoksa açık.
    public var claudeModelShortcutsEnabled: Bool
    /// Karar 208: yeni Claude terminallerinin varsayılan modeli (`--model`).
    /// `nil` = seçilmedi, Claude Code'un kendi varsayılanı. Additive (karar 9):
    /// yoksa/tanınmıyorsa `nil`.
    public var claudeDefaultModel: ClaudeModelAlias?
    /// Karar 208: yeni Claude terminallerinin varsayılan effort'u (`--effort`).
    /// `nil` = seçilmedi. Additive (karar 9): yoksa/tanınmıyorsa `nil`.
    public var claudeDefaultEffort: ClaudeEffortLevel?
    /// Karar 160: Projects panelindeki ajan satırları duruma göre mi sıralanır
    /// (dikkat → çalışan → biten, Orca `smart`). Kapalıyken checkout'un kart
    /// sırası korunur. Additive (karar 9): yoksa kapalı.
    public var sidebarAgentsSortedByStatus: Bool
    /// Karar 195: doğarken Claude oturum kimliği taşıyan terminal (New Claude,
    /// model kısayolu, resume) kartında terminal yerine chat görünümüyle
    /// açılır. Additive (karar 9): yoksa kapalı.
    public var claudeChatViewByDefault: Bool
    /// Karar 214: chat görünümünün ayarları (Settings ▸ Chat). Additive
    /// (karar 9): yoksa varsayılanlar.
    public var chat: TerminalChatPreferences
    /// Mod klasörü adı → Lumi terminallerindeki Claude'a yüklensin mi (karar
    /// 142). Kaydı olmayan mod Lumi'ninse açık, kullanıcınınsa kapalıdır.
    /// Additive (karar 9): yoksa boş.
    public var claudeMods: [String: Bool]
    /// Bu Mac hub olarak paylaşılırken kapatılan modlar → paylaşımdan önceki
    /// durumları (karar 143 ek); paylaşım kapanınca geri yüklenir. Additive: yoksa boş.
    public var hubSuspendedClaudeMods: [String: Bool]
    /// Lumi'nin yönettiği Claude hesapları (karar 56). Kimlik bilgisi taşımaz —
    /// yalnız kimlik kartı. Additive (karar 9): yoksa boş.
    public var claudeAccounts: [ClaudeAccount]
    /// Hangi Claude hesabının `~/.claude` yüzeyine materialize edildiği
    /// (karar 56). Additive (karar 9): yoksa `systemDefault`.
    public var claudeAccountSelection: ClaudeAccountSelection
    /// Managed Codex identities. Credentials live in isolated homes on disk.
    public var codexAccounts: [CodexAccount]
    /// Home used by Codex terminals opened after a switch.
    public var codexAccountSelection: CodexAccountSelection
    /// Hangi Claude hesabının `~/.claude` yüzeyine materialize edildiği
    /// (karar 56). Additive (karar 9): yoksa `systemDefault`.
    public var workspaces: [ProjectWorkspace]
    /// Proje başına hızlı komutlar (karar 92). Additive (karar 9): yoksa boş.
    public var projectQuickCommands: [ProjectQuickCommand]
    /// Proje başına favori dosyalar (karar 107). Additive (karar 9): yoksa boş.
    public var projectFavoriteFiles: [ProjectFavoriteFile]
    /// Proje kökü (mutlak yol) → görünüm: renk + kök checkout ikonu/başlığı
    /// (karar 120). Boş görünüm tutulmaz. Proje Projects'ten kaldırılınca
    /// silinmez (favoriler gibi). Additive (karar 9): yoksa boş.
    public var projectAppearance: [String: ProjectAppearance]

    /// Terminal font boyutu için geçerli aralık — doğrulamanın TEK tanımı
    /// (refactor 5.7). `SettingsStore` clamp'i ve `SettingsView` slider'ı
    /// aynı sabitten türer; ikisi ayrı literal taşıdığında sessizce ayrışırdı.
    public static let terminalFontSizeRange = 10 ... 24

    /// Aralığa clamp'lenmiş font boyutu (doğrulama modelde, karar 9 sözleşmesi
    /// gibi tek yerde).
    public static func clampTerminalFontSize(_ size: Int) -> Int {
        min(max(size, terminalFontSizeRange.lowerBound), terminalFontSizeRange.upperBound)
    }

    /// Karar 197: seçilebilir kaydırma hızlarının TEK tanımı — Settings
    /// segmenti, Lumi araçları kataloğu ve codec aynı listeden türer.
    public static let terminalScrollSpeedSteps: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3]
    public static let defaultTerminalScrollSpeed: Double = 1

    /// Diskten ya da araçtan gelen değeri en yakın adıma oturtur; geçersiz
    /// (sıfır, negatif, sonsuz) değer varsayılana düşer.
    public static func normalizedTerminalScrollSpeed(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return defaultTerminalScrollSpeed }
        return terminalScrollSpeedSteps.min { abs($0 - value) < abs($1 - value) }
            ?? defaultTerminalScrollSpeed
    }

    public static let defaults = AppConfig(
        projectsRoot: "",
        onboardingCompleted: false,
        additionalPaths: [],
        aiProvider: .claude,
        theme: "dark",
        terminalFontSize: 13,
        terminalFontFamily: "",
        terminalCursorStyle: TerminalCursorShape.block.rawValue,
        terminalCursorBlink: true,
        terminalScrollSpeed: defaultTerminalScrollSpeed,
        terminalFontLigatures: false,
        notifications: .defaults,
        autoMinimizeOnSend: false,
        sessionTrigger: .defaults,
        usageAutoRefresh: .defaults,
        usageIndicators: .defaults,
        computerAwakeMode: .default,
        lidSleepDisabledByLumi: false,
        agentHooksEnabled: true,
        indexShortcutStyle: .default,
        terminalLinkActionsEnabled: true,
        claudeModelShortcutsEnabled: true,
        claudeDefaultModel: nil,
        claudeDefaultEffort: nil,
        sidebarAgentsSortedByStatus: false,
        claudeChatViewByDefault: false,
        chat: TerminalChatPreferences(),
        claudeMods: [:],
        hubSuspendedClaudeMods: [:],
        claudeAccounts: [],
        claudeAccountSelection: .systemDefault,
        codexAccounts: [],
        codexAccountSelection: .systemDefault,
        workspaces: [],
        sidebarProjectPaths: [],
        projectQuickCommands: [],
        projectFavoriteFiles: [],
        projectAppearance: [:]
    )

    public init(
        projectsRoot: String,
        onboardingCompleted: Bool = false,
        additionalPaths: [AdditionalPath],
        aiProvider: AgentProvider,
        theme: String,
        terminalFontSize: Int,
        terminalFontFamily: String,
        terminalCursorStyle: String,
        terminalCursorBlink: Bool,
        terminalScrollSpeed: Double = AppConfig.defaultTerminalScrollSpeed,
        terminalFontLigatures: Bool = false,
        notifications: NotificationSettings,
        autoMinimizeOnSend: Bool = false,
        sessionTrigger: SessionTrigger = .defaults,
        usageAutoRefresh: UsageAutoRefresh = .defaults,
        usageIndicators: UsageIndicators = .defaults,
        computerAwakeMode: ComputerAwakeMode = .default,
        lidSleepDisabledByLumi: Bool = false,
        agentHooksEnabled: Bool = true,
        indexShortcutStyle: IndexShortcutStyle = .default,
        terminalLinkActionsEnabled: Bool = true,
        claudeModelShortcutsEnabled: Bool = true,
        claudeDefaultModel: ClaudeModelAlias? = nil,
        claudeDefaultEffort: ClaudeEffortLevel? = nil,
        sidebarAgentsSortedByStatus: Bool = false,
        claudeChatViewByDefault: Bool = false,
        chat: TerminalChatPreferences = TerminalChatPreferences(),
        claudeMods: [String: Bool] = [:],
        hubSuspendedClaudeMods: [String: Bool] = [:],
        claudeAccounts: [ClaudeAccount] = [],
        claudeAccountSelection: ClaudeAccountSelection = .systemDefault,
        codexAccounts: [CodexAccount] = [],
        codexAccountSelection: CodexAccountSelection = .systemDefault,
        workspaces: [ProjectWorkspace] = [],
        sidebarProjectPaths: [String] = [],
        projectQuickCommands: [ProjectQuickCommand] = [],
        projectFavoriteFiles: [ProjectFavoriteFile] = [],
        projectAppearance: [String: ProjectAppearance] = [:]
    ) {
        self.projectsRoot = projectsRoot
        self.onboardingCompleted = onboardingCompleted
        self.additionalPaths = additionalPaths
        self.sidebarProjectPaths = sidebarProjectPaths
        self.aiProvider = aiProvider
        self.theme = theme
        self.terminalFontSize = terminalFontSize
        self.terminalFontFamily = terminalFontFamily
        self.terminalCursorStyle = terminalCursorStyle
        self.terminalCursorBlink = terminalCursorBlink
        self.terminalScrollSpeed = terminalScrollSpeed
        self.terminalFontLigatures = terminalFontLigatures
        self.notifications = notifications
        self.autoMinimizeOnSend = autoMinimizeOnSend
        self.sessionTrigger = sessionTrigger
        self.usageAutoRefresh = usageAutoRefresh
        self.usageIndicators = usageIndicators
        self.computerAwakeMode = computerAwakeMode
        self.lidSleepDisabledByLumi = lidSleepDisabledByLumi
        self.agentHooksEnabled = agentHooksEnabled
        self.indexShortcutStyle = indexShortcutStyle
        self.terminalLinkActionsEnabled = terminalLinkActionsEnabled
        self.claudeModelShortcutsEnabled = claudeModelShortcutsEnabled
        self.claudeDefaultModel = claudeDefaultModel
        self.claudeDefaultEffort = claudeDefaultEffort
        self.sidebarAgentsSortedByStatus = sidebarAgentsSortedByStatus
        self.claudeChatViewByDefault = claudeChatViewByDefault
        self.chat = chat
        self.claudeMods = claudeMods
        self.hubSuspendedClaudeMods = hubSuspendedClaudeMods
        self.claudeAccounts = claudeAccounts
        self.claudeAccountSelection = claudeAccountSelection
        self.codexAccounts = codexAccounts
        self.codexAccountSelection = codexAccountSelection
        self.workspaces = workspaces
        self.projectQuickCommands = projectQuickCommands
        self.projectFavoriteFiles = projectFavoriteFiles
        self.projectAppearance = projectAppearance
    }

    /// Karar 208: terminal servisine giden tek değer.
    public var claudeLaunchDefaults: ClaudeLaunchDefaults {
        ClaudeLaunchDefaults(model: claudeDefaultModel, effort: claudeDefaultEffort)
    }
}
