import Foundation

/// `~/.lumi/ui-state.json` şeması.
/// DİKKAT: Gerçek dosyalarda spec dışı legacy alanlar yaşar (`gridColumns`,
/// `activeView`); bunlar tipli modele girmez ama yazımda KORUNUR — Electron'la
/// gidip-gelme (karar 9) servis katmanındaki ham-dict merge'iyle sağlanır.
///
/// **Persistence yalnız `ConfigCodec` üzerinden — karar 9.**
public struct UIState: Sendable, Equatable {
    public var openTabs: [String]
    public var activeTab: String?
    public var leftSidebarOpen: Bool
    public var rightSidebarOpen: Bool
    public var projectGridLayouts: [String: GridLayout]
    public var windowBounds: WindowBounds?
    public var windowMaximized: Bool?
    /// Karar 23/79 (additive): graceful quit'te canlı Claude/Codex oturumları
    /// buraya yazılır; açılışta tüketilip provider'ın resume komutuyla açılır.
    public var resumeSessions: [ResumeSession]
    /// K34 (additive): repo-dışı route kimliği (`WorkspaceRoute.content`
    /// rawValue'su). nil = route bir repo tab'ı ya da yok; o durumda
    /// `activeTab` otoritedir (karar 9).
    public var activeRoute: String?
    /// K34 (additive): panel yerleşimi (`panelLayout` + `visibleSlots` JSON
    /// anahtarları). nil = dosyada yok → `LayoutStore` eski
    /// `leftSidebarOpen`/`rightSidebarOpen` bool'larından türetir (tek seferlik
    /// migration). Eski bool'lar YAZILMAYA devam eder: `visibleSlots`'un
    /// projeksiyonudur (karar 9 — Electron'la gidip gelme korunur).
    public var panelLayout: PanelLayout?
    /// Legacy `gridColumns` alanının (number | "auto") çevirisi — yalnız OKUNUR
    /// (migration için); yazımda overlay'e girmez, ham anahtar
    /// bilinmeyen-anahtar korumasıyla diskte aynen kalır.
    public var legacyGridColumns: GridLayout?
    /// Karar 61 (additive): arayüz ölçeği (⌘+/⌘−/⌘0). nil = dosyada yok → %100.
    /// Terminal font boyutu ayrı bir ayardır ve bu ölçekle ÇARPILIR.
    public var uiScale: Double?
    /// Karar 63 (additive): arayüz yazı tipi. nil = dosyada yok → `.system`
    /// (SF Mono, eski davranış). Terminal fontu AYRI bir ayardır.
    public var uiFontFamily: UIFontFamily?
    /// Karar 65 (additive): proje yolu → o projede EN SON aktif olan checkout
    /// yolu. İndeksli kısayol bir projeye atlarken hangi checkout'un açılacağını
    /// buradan okur. Boşsa/proje yoksa projenin kendi kökü açılır.
    public var lastCheckouts: [String: String]
    /// karar 72 (additive): sağ panelin (Project Tools) seçili sekmesi —
    /// `explorer` / `agentHistory` / `sourceControl`. nil = dosyada yok →
    /// Explorer. Seçim view'ın `@State`'indeydi, panel her kapanışta (auto-reveal
    /// dahil) sıfırlanıyordu. Ham `String`: `ProjectToolsTab` LumiState'te
    /// tanımlı, LumiKit onu göremez; bilinmeyen değer okumada varsayılana iner.
    public var projectToolsTab: String?
    /// Karar 103 (additive): All Terminals görünümünün grid yerleşimi. nil =
    /// dosyada yok → varsayılan yerleşim. `projectGridLayouts`'a girmez: o
    /// sözlüğün anahtarı repo yoludur (karar 9).
    public var allTerminalsGridLayout: GridLayout?
    /// Karar 103 (additive): All Terminals'ın kart sırası — resume edilebilen
    /// terminallerin oturum kimlikleri (resume listesiyle aynı kimlik). Resume
    /// listesiyle birlikte checkpoint'te yazılır.
    public var allTerminalsOrder: [String]
    /// Karar 108 (additive): serbest terminal açılan son konumlar — en yeni
    /// başta, en fazla `LooseTerminalLocations.recentLimit`. Boşken yazılmaz.
    public var recentLooseLocations: [String]
    /// Karar 135 (additive): Custom View'lar — ad + resume oturum kimlikleriyle
    /// üye sırası. nil = anahtar dosyada yok; bir kez yazıldıktan sonra boş
    /// liste de yazılır (silinen view diskte kalıp geri doğmasın).
    public var customViews: [CustomViewState]?
    /// Karar 135 (additive): view id → grid yerleşimi. `customViews` ile aynı
    /// nil/boş kuralı.
    public var customViewGridLayouts: [String: GridLayout]?
    /// Karar 150 (additive): Projects panelinde daraltılmış projelerin yolları.
    /// nil = anahtar dosyada yok (hepsi açık); bir kez yazıldıktan sonra boş
    /// liste de yazılır (son açılan proje diskte daraltılmış kalmasın).
    public var collapsedSidebarProjects: [String]?
    /// Karar 150 (additive): "N agents" listesi daraltılmış checkout'ların
    /// yolları. Kök checkout'un yolu proje yoluyla aynı olduğu için ayrı
    /// anahtardır. `collapsedSidebarProjects` ile aynı nil/boş kuralı.
    public var collapsedSidebarAgentLists: [String]?
    /// Karar 151 (additive): sol üst bölümün (All Terminals / view'lar /
    /// Remote) satır sırası — `allTerminals`, `view:<id>`, `remote`. nil =
    /// hiç sıralanmadı (varsayılan düzen). Karar 198'den önce yazılmış
    /// `tasks` / `prompts` girdileri okumada düşer.
    public var sidebarNavigationOrder: [String]?
    /// Karar 150 eki (additive): Projects ▸ `Other` bölümü daraltılmış mı.
    /// nil = anahtar dosyada yok (açık); bir kez dokunulduktan sonra `false`
    /// da yazılır (merge eski `true`'yu diskte bırakmasın).
    public var sidebarOtherCollapsed: Bool?
    /// Additive: sağ panel ▸ Source Control'ün bölümü — `changes` / `history`
    /// nil = anahtar dosyada yok → Changes. Ham
    /// `String`: tip LumiState'te (`projectToolsTab` gerekçesi); bilinmeyen
    /// değer okumada varsayılana iner. Bir kez yazıldıktan sonra Changes da yazılır.
    public var sourceControlSection: String?
    /// Additive: Source Control ▸ Changes listesi daraltılmış mı. nil =
    /// anahtar dosyada yok (açık); bir kez dokunulduktan sonra `false` da yazılır.
    public var sourceControlChangesCollapsed: Bool?
    /// Additive: Projects ▸ `Remote` bölümünün tamamı daraltılmış mı.
    /// `sidebarOtherCollapsed` ile aynı nil/`false` kuralı.
    public var sidebarRemoteCollapsed: Bool?
    /// Additive: ağacı kapatılmış hub'ların kimlikleri. Bu ve sonraki iki liste
    /// `collapsedSidebarProjects` ile aynı nil/boş kuralındadır.
    public var collapsedRemoteHubs: [String]?
    /// Additive: daraltılmış uzak projeler ve hub'ların `Other` grupları
    /// (`RemoteSidebarKey` — hub kimliği ön ekli).
    public var collapsedRemoteProjects: [String]?
    /// Additive: "N agents" listesi daraltılmış uzak checkout'lar (`RemoteSidebarKey`).
    public var collapsedRemoteAgentLists: [String]?

    public static let defaults = UIState(
        openTabs: [],
        activeTab: nil,
        leftSidebarOpen: true,
        rightSidebarOpen: false,
        projectGridLayouts: [:],
        windowBounds: nil,
        windowMaximized: nil
    )

    public init(
        openTabs: [String],
        activeTab: String?,
        leftSidebarOpen: Bool,
        rightSidebarOpen: Bool,
        projectGridLayouts: [String: GridLayout],
        windowBounds: WindowBounds?,
        windowMaximized: Bool?,
        resumeSessions: [ResumeSession] = [],
        activeRoute: String? = nil,
        panelLayout: PanelLayout? = nil,
        legacyGridColumns: GridLayout? = nil,
        uiScale: Double? = nil,
        uiFontFamily: UIFontFamily? = nil,
        lastCheckouts: [String: String] = [:],
        projectToolsTab: String? = nil,
        allTerminalsGridLayout: GridLayout? = nil,
        allTerminalsOrder: [String] = [],
        recentLooseLocations: [String] = [],
        customViews: [CustomViewState]? = nil,
        customViewGridLayouts: [String: GridLayout]? = nil,
        collapsedSidebarProjects: [String]? = nil,
        collapsedSidebarAgentLists: [String]? = nil,
        sidebarNavigationOrder: [String]? = nil,
        sidebarOtherCollapsed: Bool? = nil,
        sourceControlSection: String? = nil,
        sourceControlChangesCollapsed: Bool? = nil,
        sidebarRemoteCollapsed: Bool? = nil,
        collapsedRemoteHubs: [String]? = nil,
        collapsedRemoteProjects: [String]? = nil,
        collapsedRemoteAgentLists: [String]? = nil
    ) {
        self.openTabs = openTabs
        self.activeTab = activeTab
        self.leftSidebarOpen = leftSidebarOpen
        self.rightSidebarOpen = rightSidebarOpen
        self.projectGridLayouts = projectGridLayouts
        self.windowBounds = windowBounds
        self.windowMaximized = windowMaximized
        self.resumeSessions = resumeSessions
        self.activeRoute = activeRoute
        self.panelLayout = panelLayout
        self.legacyGridColumns = legacyGridColumns
        self.uiScale = uiScale
        self.uiFontFamily = uiFontFamily
        self.lastCheckouts = lastCheckouts
        self.projectToolsTab = projectToolsTab
        self.allTerminalsGridLayout = allTerminalsGridLayout
        self.allTerminalsOrder = allTerminalsOrder
        self.recentLooseLocations = recentLooseLocations
        self.customViews = customViews
        self.customViewGridLayouts = customViewGridLayouts
        self.collapsedSidebarProjects = collapsedSidebarProjects
        self.collapsedSidebarAgentLists = collapsedSidebarAgentLists
        self.sidebarNavigationOrder = sidebarNavigationOrder
        self.sidebarOtherCollapsed = sidebarOtherCollapsed
        self.sourceControlSection = sourceControlSection
        self.sourceControlChangesCollapsed = sourceControlChangesCollapsed
        self.sidebarRemoteCollapsed = sidebarRemoteCollapsed
        self.collapsedRemoteHubs = collapsedRemoteHubs
        self.collapsedRemoteProjects = collapsedRemoteProjects
        self.collapsedRemoteAgentLists = collapsedRemoteAgentLists
    }
}

/// Karar 135: diske inen tek Custom View. `order` resume oturum kimlikleridir
/// (karar 103 `allTerminalsOrder` ile aynı kimlik).
public struct CustomViewState: Sendable, Equatable {
    public var id: String
    public var name: String
    public var order: [String]

    public init(id: String, name: String, order: [String]) {
        self.id = id
        self.name = name
        self.order = order
    }
}

/// Karar 23/79: quit anında canlı olan resumable ajan oturumunun kaydı.
///
/// **Persistence yalnız `ConfigCodec` üzerinden — karar 9.**
public struct ResumeSession: Sendable, Equatable {
    public let repoPath: String
    public let sessionID: String
    public let provider: AgentProvider
    /// Yalnız Codex için; thread'in rollout/auth kökünü sabitler.
    public let codexHome: String?
    /// Karar 141: yalnız Claude için; resume'a taşınan bayraklar (`--model opus`).
    public let arguments: [String]
    /// Karar 190: yalnız Claude için; konuşmanın sürdüğü hesabın config dizini.
    /// `nil` = anahtar yok (karar 190 öncesi kayıt → açılışta seçili hesap),
    /// boş dize = System default, yol = yönetilen hesabın home'u.
    public let claudeConfigDir: String?

    public init(
        repoPath: String,
        sessionID: String,
        provider: AgentProvider = .claude,
        codexHome: String? = nil,
        arguments: [String] = [],
        claudeConfigDir: String? = nil
    ) {
        self.repoPath = repoPath
        self.sessionID = sessionID
        self.provider = provider
        self.codexHome = codexHome
        self.arguments = arguments
        self.claudeConfigDir = claudeConfigDir
    }
}

/// İki eksenli grid yerleşimi (design/03; eski tek-eksenli auto/columns/rows
/// modeli emekli — `rows` yalnız okuma-migrasyonunda fit'e çevrilir):
/// (1) kolon ekseni `mode`+`count`, (2) yükseklik ekseni `heightMode`.
///
/// **Persistence yalnız `ConfigCodec` üzerinden — karar 9.**
public struct GridLayout: Sendable, Equatable {
    public var mode: Mode
    public var count: Int
    public var heightMode: HeightMode
    /// Yalnız `scroll` modunda anlamlı: satır yüksekliği = terminal alanının
    /// (maximize yüksekliği) bu oranı (karar 106). Büyük oran → uzun terminaller.
    public var heightRatio: HeightRatio

    /// Kolon ekseni. `rows` EMEKLİ — yeni yazımda üretilmez, eski dosyada
    /// karşılaşılırsa ConfigCodec fit'e migrate eder.
    public enum Mode: String, Sendable {
        case auto
        case columns
    }

    /// Yükseklik politikası: `fit` hepsini pencereye sığdırır (scroll yok);
    /// `scroll` min okunur boyutu korur, taşınca dikey scroll'lanır.
    public enum HeightMode: String, Sendable {
        case fit
        case scroll
    }

    /// Scroll modunda satır yüksekliğinin terminal alanı yüksekliğine oranı.
    /// Kullanıcıya dönük etiketi LumiUI'daki presenter verir (refactor 5.9).
    public enum HeightRatio: String, Sendable, CaseIterable {
        case full   // %100 — maximize yüksekliği
        case half   // %50
        case third  // %33

        public var multiplier: Double {
            switch self {
            case .full: return 1.0
            case .half: return 0.5
            case .third: return 1.0 / 3.0
            }
        }
    }

    public init(
        mode: Mode,
        count: Int,
        heightMode: HeightMode = .scroll,
        heightRatio: HeightRatio = .half
    ) {
        self.mode = mode
        self.count = count
        self.heightMode = heightMode
        self.heightRatio = heightRatio
    }
}

/// Pencere konumu/boyutu (`ui-state.json` → `windowBounds`). Tam sayı değerler
/// diske "580" olarak yazılır ("580.0" değil) — Electron paritesi, karar 9.
///
/// **Persistence yalnız `ConfigCodec` üzerinden — karar 9.**
public struct WindowBounds: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
