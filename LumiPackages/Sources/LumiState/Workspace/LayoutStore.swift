import Foundation
import LumiKit
import Observation

/// Persist edilen yerleşim alanlarının TEK snapshot'ı (refactor 5.2 / Faz 6.2).
///
/// Alan başına ayrı yazım yerine tek `persist(_:)` girdisi: hangi alanın diske
/// indiği bir yerde okunur. `leftSidebarOpen`/`rightSidebarOpen` artık bağımsız
/// alanlar değil, `panelLayout.visibleSlots`'un PROJEKSİYONudur (K34, karar 9):
/// diske yazılmaya devam ederler ki eski Electron sürümü aynı dosyayı okusun.
public struct LayoutSnapshot: Equatable, Sendable {
    public var panelLayout: PanelLayout
    public var projectGridLayouts: [String: GridLayout]
    /// Karar 61: arayüz ölçeği. %100'de `nil` yazılır — additive anahtar
    /// varsayılan değerde diske hiç girmez (karar 9).
    public var uiScale: Double?
    /// Karar 63: arayüz yazı tipi. `.system`'de `nil` yazılır (uiScale ile aynı
    /// gerekçe).
    public var uiFontFamily: UIFontFamily?
    /// karar 72: sağ panelin seçili sekmesi. Varsayılan sekmede `nil` yazılır.
    public var projectToolsTab: ProjectToolsTab?
    /// Karar 103: All Terminals'ın grid yerleşimi. Hiç seçilmediyse `nil`.
    public var allTerminalsGridLayout: GridLayout?
    /// Karar 135: Custom View id → grid yerleşimi.
    public var customViewGridLayouts: [String: GridLayout]
    /// Karar 150: Projects panelinde daraltılmış proje / ajan listesi yolları
    /// (sıralı). Hiç dokunulmadıysa `nil` — anahtar diske girmez.
    public var collapsedSidebarProjects: [String]?
    public var collapsedSidebarAgentLists: [String]?
    /// Karar 151: sol üst bölümün satır sırası. Hiç sıralanmadıysa `nil`.
    public var sidebarNavigationOrder: [String]?
    /// Karar 150 eki: Projects ▸ `Other` daraltılmış mı. Hiç dokunulmadıysa `nil`.
    public var sidebarOtherCollapsed: Bool?
    /// Source Control'ün bölümü (Changes / History). Varsayılan bölümde ve
    /// anahtar hiç yazılmamışken `nil` (`projectToolsTab` kuralı).
    public var sourceControlSection: SourceControlSection?
    /// Source Control ▸ Changes listesi daraltılmış mı. Hiç dokunulmadıysa `nil`.
    public var sourceControlChangesCollapsed: Bool?
    /// Projects ▸ `Remote` bölümünün daraltma durumu.
    public var remoteSidebar: RemoteSidebarCollapse

    public init(
        panelLayout: PanelLayout,
        projectGridLayouts: [String: GridLayout],
        uiScale: Double? = nil,
        uiFontFamily: UIFontFamily? = nil,
        projectToolsTab: ProjectToolsTab? = nil,
        allTerminalsGridLayout: GridLayout? = nil,
        customViewGridLayouts: [String: GridLayout] = [:],
        collapsedSidebarProjects: [String]? = nil,
        collapsedSidebarAgentLists: [String]? = nil,
        sidebarNavigationOrder: [String]? = nil,
        sidebarOtherCollapsed: Bool? = nil,
        sourceControlSection: SourceControlSection? = nil,
        sourceControlChangesCollapsed: Bool? = nil,
        remoteSidebar: RemoteSidebarCollapse = RemoteSidebarCollapse()
    ) {
        self.panelLayout = panelLayout
        self.projectGridLayouts = projectGridLayouts
        self.uiScale = uiScale
        self.uiFontFamily = uiFontFamily
        self.projectToolsTab = projectToolsTab
        self.allTerminalsGridLayout = allTerminalsGridLayout
        self.customViewGridLayouts = customViewGridLayouts
        self.collapsedSidebarProjects = collapsedSidebarProjects
        self.collapsedSidebarAgentLists = collapsedSidebarAgentLists
        self.sidebarNavigationOrder = sidebarNavigationOrder
        self.sidebarOtherCollapsed = sidebarOtherCollapsed
        self.sourceControlSection = sourceControlSection
        self.sourceControlChangesCollapsed = sourceControlChangesCollapsed
        self.remoteSidebar = remoteSidebar
    }

    /// Karar 9 projeksiyonu — eski bool alanı.
    public var leftSidebarOpen: Bool { panelLayout.isVisible(.left) }
    /// Karar 9 projeksiyonu — eski bool alanı.
    public var rightSidebarOpen: Bool { panelLayout.isVisible(.right) }
}

/// Panel yerleşimi/görünürlüğü, terminal yüzeyi başına grid yerleşimi,
/// maximize/solo ve focus mode (refactor 5.2, Faz 6.2; design/03 §4, §7).
///
/// Karar 103: yüzeye bağlı durum (maximize, Edit modu, grid) `TerminalScope`
/// ile anahtarlanır — repo route'u ve All Terminals aynı intent'leri kullanır.
/// `in repoPath:` imzaları `.repo` kapsamının kısayoludur.
///
/// Tek servis bağımlılığı `ConfigServicing`'dir. Maximize'ın "görünür mü?"
/// sorusu terminal store'una SOMUT bağ kurmadan `isTerminalVisible`
/// predikatıyla enjekte edilir — böylece layout, terminal listesinin tipini
/// hiç tanımaz.
///
/// **Panel intent'leri tektir** (Faz 6.2): eski `toggleLeftSidebar` /
/// `toggleRightSidebar` / `setLeftSidebarOpen` / `setRightSidebarOpen` dörtlüsü
/// `toggleSlot(_:)` + `setSlotVisible(_:_:)` ikilisine indi; yeni bir yuva
/// eklendiğinde yeni intent yazılmaz.
///
/// Dosyalar sorumluluğa göre bölünür: burada durum + yükleme + persist;
/// `LayoutStore+Panels` focus mode, yuvalar, genişlik ve auto-reveal;
/// `LayoutStore+Grid` grid yerleşimi, maximize ve Edit modu;
/// `LayoutStore+RemoteSidebar` uzak hub'ların daraltması. Extension'ların
/// yazdığı alanların setter'ı bu yüzden `internal`'dır — modül dışına açık
/// değildir.
@Observable
@MainActor
public final class LayoutStore {
    /// Yeni repo default'u: tek kolon + Fit (karar 31).
    public static let defaultGridLayout = GridLayout(mode: .columns, count: 1, heightMode: .fit)

    /// Hangi öğe hangi yuvada + yuva görünürlükleri + genişlikler (K33/K34).
    public internal(set) var panelLayout: PanelLayout = .defaults
    public internal(set) var projectGridLayouts: [String: GridLayout] = [:]
    /// Karar 103: All Terminals'ın grid yerleşimi; `nil` = varsayılan.
    /// `projectGridLayouts`'a yazılmaz — o sözlük repo yolu → yerleşimdir
    /// (karar 9) ve sahte bir anahtar taşımamalı.
    public internal(set) var allTerminalsGridLayout: GridLayout?
    /// Karar 135: Custom View başına grid yerleşimi; yoksa varsayılan. View
    /// silinince kaydı düşer (`forgetCustomViews`).
    public internal(set) var customViewGridLayouts: [CustomViewID: GridLayout] = [:]
    /// Oturumluk maximize/solo — yüzey başına en çok bir terminal tam alanı
    /// kaplar; diğer görünürler alt şeride iner. Persist edilmez.
    public internal(set) var maximizedByScope: [TerminalScope: TerminalID] = [:]
    /// Oturumluk — persist edilmez.
    public internal(set) var isFocusMode = false
    /// Focus mode'da fare üst kenara gelince top bar içeriğin ÜSTÜNDE iner
    /// (terminaller yeniden boyutlanmaz). Oturumluk — persist edilmez.
    public internal(set) var isFocusHeaderRevealed = false
    /// Karar 97: kartların elle sıralandığı Edit modu hangi yüzeyde açık.
    /// Yüzeye bağlıdır — başka checkout'a ya da All Terminals'a geçince o
    /// yüzeyde kapalı görünür. Oturumluk — persist edilmez.
    public internal(set) var arrangingScope: TerminalScope?
    /// Karar 44: kenar hover'ıyla o an içeriğin ÜSTÜNDE açık duran yuvalar.
    /// Oturumluk — persist edilmez; kalıcı tercih `panelLayout.autoRevealSlots`.
    public internal(set) var revealedSlots: Set<PanelSlot> = []

    /// Karar 125: sürükleme sürerken yuvanın canlı genişliği. Her karede diske
    /// yazılmasın diye ayrı tutulur; bırakınca `commitWidth` kalıcılaştırır.
    /// Oturumluk — persist edilmez.
    public internal(set) var liveWidths: [PanelSlot: Double] = [:]
    /// Kabuğun yatay genişliği (kabuk view'ı bildirir) — sürükleme orta alanı
    /// `PanelLayout.minContentWidth`'ten dar bırakamaz ve pencere daralınca
    /// docked yuvalar buna sığdırılır (`width(for:)`). Gözlenir, ama yalnız
    /// GERÇEK değişim view'ları geçersizler: kabuk her yerleşimde yazar.
    public var containerWidth: Double? {
        get { measuredContainerWidth }
        set {
            guard newValue != measuredContainerWidth else { return }
            measuredContainerWidth = newValue
        }
    }
    private var measuredContainerWidth: Double?

    /// Karar 61: arayüz ölçeği (⌘+/⌘−/⌘0). 1.0 = %100.
    public private(set) var uiScale: CGFloat = 1

    /// Karar 63: arayüz yazı tipi (Settings ▸ Appearance). Varsayılan `.system`
    /// = SF Mono, yani karar 63 öncesi davranış.
    public private(set) var uiFontFamily: UIFontFamily = .system

    /// karar 72: sağ panelin (Project Tools) seçili sekmesi. Seçim view'ın
    /// `@State`'indeyken panel her kapanışta — özellikle kenar hover'ıyla
    /// açılan geçici panelde — Explorer'a dönüyordu; yuvanın kendisi gibi
    /// yerleşim durumudur ve `ui-state`'e iner.
    public private(set) var projectToolsTab: ProjectToolsTab = .explorer
    /// Anahtar diskte var mı (ya da bu oturumda sekme değişti mi). Varsa
    /// Explorer'a dönüş de açıkça yazılır — yazılmasaydı merge eski sekmeyi
    /// diskte bırakır, yeniden açılışta Explorer yerine o sekme gelirdi.
    @ObservationIgnored private var hasProjectToolsTabKey = false

    /// Karar 150: Projects panelinde daraltılmış projeler ve "N agents"
    /// listesi daraltılmış checkout'lar (yol kümeleri). View'ın `@State`'inde
    /// dururken panel her yeniden kuruluşta (yuva kapanıp açılınca, route
    /// değişince, auto-reveal'de, ölçek değişiminde) ve her açılışta hepsi
    /// açık dönüyordu; karar 72 ile aynı gerekçeyle `ui-state`'e iner.
    public private(set) var collapsedSidebarProjects: Set<String> = []
    public private(set) var collapsedSidebarAgentLists: Set<String> = []
    /// Anahtarlar diskte var mı (ya da bu oturumda dokunuldu mu): yoksa boş
    /// küme yazılmaz (karar 9), varsa boş hâli de yazılır.
    @ObservationIgnored private var hasSidebarCollapseState = false
    /// Karar 150 eki: Projects ▸ `Other` (serbest terminaller) daraltılmış mı.
    /// Aynı gerekçeyle `@State`'ten taşındı.
    public private(set) var isSidebarOtherCollapsed = false
    @ObservationIgnored private var hasSidebarOtherCollapsedKey = false

    /// Projects ▸ `Remote` bölümünün daraltması; intent'ler `LayoutStore+RemoteSidebar`'dadır.
    public internal(set) var remoteSidebar = RemoteSidebarCollapse()

    /// Source Control'ün Changes / History bölümü ve Changes listesinin
    /// daraltması. View `@State`'indeyken sekme değişince ve panel kapanıp açılınca sıfırlanıyordu
    /// (karar 72'nin aynı sorunu). Intent'ler `LayoutStore+ToolsSection`'dadır.
    public internal(set) var sourceControlSection: SourceControlSection = .changes
    public internal(set) var isSourceControlChangesCollapsed = false
    /// Anahtarlar diskte var mı (ya da bu oturumda dokunuldu mu) — varsa
    /// varsayılana dönüş de yazılır, merge eski değeri diskte bırakmasın.
    @ObservationIgnored var hasSourceControlSectionKey = false
    @ObservationIgnored var hasSourceControlChangesCollapsedKey = false

    /// Sağ proje paneli şu an EKRANDA mı (karar 199). Yuva görünürlüğü yetmez:
    /// panel kenar hover'ıyla (auto-reveal) gizli yuvadan da açılır. Sayaç,
    /// yuva geçişinde yeni kopyanın eskisi kaybolmadan belirmesini karşılar.
    /// Gözlenmez — tüketicisi view değil, tazeleme köprüsüdür.
    @ObservationIgnored public private(set) var projectToolsPresentationCount = 0
    public var isProjectToolsPresented: Bool { projectToolsPresentationCount > 0 }
    @ObservationIgnored public var onProjectToolsPresentedChanged: ((Bool) -> Void)?

    public func projectToolsDidAppear() {
        projectToolsPresentationCount += 1
        if projectToolsPresentationCount == 1 { onProjectToolsPresentedChanged?(true) }
    }

    public func projectToolsDidDisappear() {
        guard projectToolsPresentationCount > 0 else { return }
        projectToolsPresentationCount -= 1
        if projectToolsPresentationCount == 0 { onProjectToolsPresentedChanged?(false) }
    }

    /// Karar 151: sol üst bölümün (All Terminals / view'lar / Remote)
    /// kayıtlı satır sırası — `SidebarNavigationItem.key` dizisi. Canlı
    /// view'larla birleşimi `sidebarNavigationItems(views:)` yapar; hiç
    /// sıralanmadıysa `nil` (anahtar diske girmez, karar 9).
    public private(set) var sidebarNavigationOrder: [String]?

    /// Kapalı basamak kümesi — Electron'un çarpansal zoom'u yerine bilinen
    /// değerler: diske yalnız bunlar iner, uçlarda sabitlenir.
    public static let uiScaleSteps: [CGFloat] = [0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]

    /// Traffic-light gizleme AppKit tarafında bu callback ile senkronlanır.
    @ObservationIgnored public var onFocusModeChanged: ((Bool) -> Void)?
    /// Focus mode'da inen top bar'ın açılıp kapanması — traffic light'lar
    /// bar'la birlikte görünür.
    @ObservationIgnored public var onFocusHeaderRevealChanged: ((Bool) -> Void)?

    /// Ölçek değişimi: token çarpanını kuran ve arayüzü yeniden kuran köprü
    /// (LumiUI/AppKit tarafı). Store `Theme`'i tanımaz.
    @ObservationIgnored public var onUIScaleChanged: ((CGFloat) -> Void)?

    /// Karar 63: yazı tipi değişimi — `onUIScaleChanged` ile aynı köprü deseni
    /// (token'ı kur + içerik view'ını yeniden kur). Store `Theme`'i tanımaz.
    @ObservationIgnored public var onUIFontFamilyChanged: ((UIFontFamily) -> Void)?

    @ObservationIgnored private let config: any ConfigServicing
    @ObservationIgnored let isTerminalVisible: (TerminalID, TerminalScope) -> Bool
    /// Maximize odak da verir. Odaklama terminal store'unun işidir; layout onu
    /// SOMUT olarak tanımasın diye dar bir closure ile enjekte edilir
    /// (`isTerminalVisible` ile aynı gerekçe).
    @ObservationIgnored let focusTerminal: (TerminalID) -> Void
    /// Persist zincirinin kuyruğu (1.17 — sıra garantisi).
    @ObservationIgnored private var pendingPersistTask: Task<Void, Never>?

    public init(
        config: any ConfigServicing,
        isTerminalVisible: @escaping (TerminalID, TerminalScope) -> Bool,
        focusTerminal: @escaping (TerminalID) -> Void = { _ in }
    ) {
        self.config = config
        self.isTerminalVisible = isTerminalVisible
        self.focusTerminal = focusTerminal
    }

    // MARK: - Yükleme

    /// `openTabs` yalnız legacy `gridColumns` migration'ı için gerekir: eski
    /// global değer açık her tab'ın path'ine kopyalanır.
    ///
    /// K34 migration: `panelLayout` anahtarı yoksa yerleşim default'tan,
    /// görünürlük eski `leftSidebarOpen`/`rightSidebarOpen` bool'larından gelir.
    public func load(state: UIState, openTabs: [String]) {
        // Bozuk/ara değer en yakın basamağa çekilir — arayüz okunamaz bir
        // ölçekle açılmaz.
        uiScale = Self.nearestScaleStep(state.uiScale.map { CGFloat($0) } ?? 1)
        onUIScaleChanged?(uiScale)
        // Karar 63: anahtar yoksa/bozuksa `.system` — eski davranış.
        uiFontFamily = state.uiFontFamily ?? .system
        onUIFontFamilyChanged?(uiFontFamily)
        // karar 72: anahtar yoksa/bozuksa Explorer.
        projectToolsTab = state.projectToolsTab.flatMap(ProjectToolsTab.init(rawValue:)) ?? .explorer
        hasProjectToolsTabKey = state.projectToolsTab != nil
        isSidebarOtherCollapsed = state.sidebarOtherCollapsed == true
        hasSidebarOtherCollapsedKey = state.sidebarOtherCollapsed != nil
        // Anahtar yoksa/bozuksa Changes, açık liste.
        sourceControlSection = state.sourceControlSection.flatMap(SourceControlSection.init(rawValue:)) ?? .changes
        hasSourceControlSectionKey = state.sourceControlSection != nil
        isSourceControlChangesCollapsed = state.sourceControlChangesCollapsed == true
        hasSourceControlChangesCollapsedKey = state.sourceControlChangesCollapsed != nil
        collapsedSidebarProjects = Set(state.collapsedSidebarProjects ?? [])
        collapsedSidebarAgentLists = Set(state.collapsedSidebarAgentLists ?? [])
        hasSidebarCollapseState = state.collapsedSidebarProjects != nil || state.collapsedSidebarAgentLists != nil
        remoteSidebar = RemoteSidebarCollapse(state: state)
        sidebarNavigationOrder = state.sidebarNavigationOrder
        projectGridLayouts = state.projectGridLayouts
        allTerminalsGridLayout = state.allTerminalsGridLayout
        customViewGridLayouts = Dictionary(
            uniqueKeysWithValues: (state.customViewGridLayouts ?? [:]).map { (CustomViewID(rawValue: $0.key), $0.value) }
        )
        if projectGridLayouts.isEmpty, let legacy = state.legacyGridColumns {
            for tab in openTabs {
                projectGridLayouts[tab] = legacy
            }
        }
        panelLayout = state.panelLayout ?? PanelLayout.migrating(
            leftOpen: state.leftSidebarOpen,
            rightOpen: state.rightSidebarOpen
        )

        // Karar 55: sessions → tasks dönüşümü SIRA migration'ından ÖNCE koşar
        // (sıra kuralı Tasks'ı çapa alır).
        let migratedTasks = panelLayout.migratingSessionsToTasks()
        if migratedTasks != panelLayout {
            panelLayout = migratedTasks
            persist()
        }

        let migratedOrder = panelLayout.migratingProjectsAfterTasks()
        if migratedOrder != panelLayout {
            panelLayout = migratedOrder
            persist()
        }
        if panelLayout.slot(of: .projects) == nil {
            let insertionIndex = panelLayout.items(in: .left).firstIndex(of: .tasks).map { $0 + 1 } ?? 0
            panelLayout = panelLayout.moving(.projects, to: .left, index: insertionIndex)
            persist()
        }
    }

    // MARK: - Panel genişlikleri (karar 125)

    /// Settings ▸ Appearance ▸ Reset: tüm yuvalar varsayılan genişliğe.
    public func resetPanelWidths() {
        liveWidths = [:]
        apply(panelLayout.resettingWidths())
    }

    /// Reset butonunun etkin olup olmadığı.
    public var hasCustomPanelWidths: Bool {
        panelLayout != panelLayout.resettingWidths()
    }

    private func apply(_ newLayout: PanelLayout) {
        updatePanelLayout(newLayout)
    }

    // MARK: - Persistence

    public var snapshot: LayoutSnapshot {
        LayoutSnapshot(
            panelLayout: panelLayout,
            projectGridLayouts: projectGridLayouts,
            // %100 varsayılanında nil: additive anahtar dosyada görünmez.
            uiScale: uiScale == 1 ? nil : Double(uiScale),
            // `.system` varsayılanında nil: aynı gerekçe.
            uiFontFamily: uiFontFamily == .system ? nil : uiFontFamily,
            // Anahtar hiç yokken Explorer'da nil: aynı gerekçe. Bir kez
            // yazıldıktan sonra Explorer da yazılır (bayat sekme kalmasın).
            projectToolsTab: hasProjectToolsTabKey || projectToolsTab != .explorer ? projectToolsTab : nil,
            allTerminalsGridLayout: allTerminalsGridLayout,
            customViewGridLayouts: Dictionary(
                uniqueKeysWithValues: customViewGridLayouts.map { ($0.key.rawValue, $0.value) }
            ),
            collapsedSidebarProjects: hasSidebarCollapseState ? collapsedSidebarProjects.sorted() : nil,
            collapsedSidebarAgentLists: hasSidebarCollapseState ? collapsedSidebarAgentLists.sorted() : nil,
            sidebarNavigationOrder: sidebarNavigationOrder,
            sidebarOtherCollapsed: hasSidebarOtherCollapsedKey ? isSidebarOtherCollapsed : nil,
            sourceControlSection: hasSourceControlSectionKey || sourceControlSection != .changes
                ? sourceControlSection : nil,
            sourceControlChangesCollapsed: hasSourceControlChangesCollapsedKey ? isSourceControlChangesCollapsed : nil,
            remoteSidebar: remoteSidebar
        )
    }

    // MARK: - Sağ panel sekmesi (karar 72)

    /// Idempotent; yalnız değişimde diske iner.
    public func setProjectToolsTab(_ tab: ProjectToolsTab) {
        guard tab != projectToolsTab else { return }
        projectToolsTab = tab
        hasProjectToolsTabKey = true
        persist()
        onProjectToolsTabChanged?()
    }

    /// Karar 159: sağ panel sekmesi değişti — gezinme geçmişi durağı kaydeder.
    @ObservationIgnored public var onProjectToolsTabChanged: (() -> Void)?

    // MARK: - Projects paneli daraltma durumu (karar 150)

    public func isSidebarProjectCollapsed(_ path: String) -> Bool {
        collapsedSidebarProjects.contains(path)
    }

    public func toggleSidebarProjectCollapsed(_ path: String) {
        collapsedSidebarProjects = Self.toggling(path, in: collapsedSidebarProjects)
        hasSidebarCollapseState = true
        persist()
    }

    public func isSidebarAgentListCollapsed(_ checkoutPath: String) -> Bool {
        collapsedSidebarAgentLists.contains(checkoutPath)
    }

    public func toggleSidebarAgentListCollapsed(_ checkoutPath: String) {
        collapsedSidebarAgentLists = Self.toggling(checkoutPath, in: collapsedSidebarAgentLists)
        hasSidebarCollapseState = true
        persist()
    }

    public func toggleSidebarOtherCollapsed() {
        isSidebarOtherCollapsed.toggle()
        hasSidebarOtherCollapsedKey = true
        persist()
    }

    // MARK: - Sol üst bölümün sırası (karar 151)

    /// Bölümün görünen satırları — kayıtlı sıra canlı view'larla birleşir.
    public func sidebarNavigationItems(views: [CustomViewID]) -> [SidebarNavigationItem] {
        SidebarNavigationOrder.resolve(saved: sidebarNavigationOrder ?? [], views: views)
    }

    /// `item` satırı `target`'ın yerine taşınır; tam sıra (silinmiş view'lar
    /// ayıklanmış hâliyle) diske iner. Değişiklik yoksa yazım olmaz.
    public func moveSidebarNavigationItem(
        _ item: SidebarNavigationItem,
        onto target: SidebarNavigationItem,
        views: [CustomViewID]
    ) {
        guard let moved = SidebarNavigationOrder.moving(
            item, onto: target, in: sidebarNavigationItems(views: views)
        ) else { return }
        sidebarNavigationOrder = moved.map(\.key)
        persist()
    }

    private static func toggling(_ path: String, in set: Set<String>) -> Set<String> {
        set.contains(path) ? set.subtracting([path]) : set.union([path])
    }

    // MARK: - Arayüz ölçeği (karar 61)

    public func zoomIn() { stepZoom(by: 1) }
    public func zoomOut() { stepZoom(by: -1) }
    public func resetZoom() { applyScale(1) }

    /// Ölçeği doğrudan bir adıma çeker (karar 155 `update_settings`); adım
    /// listesinde olmayan değer reddedilir.
    @discardableResult
    public func setUIScale(_ scale: CGFloat) -> Bool {
        guard Self.uiScaleSteps.contains(scale) else { return false }
        applyScale(scale)
        return true
    }

    private func stepZoom(by offset: Int) {
        let steps = Self.uiScaleSteps
        let current = steps.firstIndex(of: uiScale) ?? steps.firstIndex(of: 1) ?? 0
        let target = min(max(current + offset, 0), steps.count - 1)
        applyScale(steps[target])
    }

    // MARK: - Arayüz yazı tipi (karar 63)

    public func setUIFontFamily(_ family: UIFontFamily) {
        guard family != uiFontFamily else { return }
        uiFontFamily = family
        onUIFontFamilyChanged?(family)
        persist()
    }

    private func applyScale(_ scale: CGFloat) {
        guard scale != uiScale else { return }
        uiScale = scale
        onUIScaleChanged?(scale)
        persist()
    }

    /// Diskten gelen değeri kapalı kümeye çeker.
    static func nearestScaleStep(_ value: CGFloat) -> CGFloat {
        guard value.isFinite, value > 0 else { return 1 }
        return uiScaleSteps.min { abs($0 - value) < abs($1 - value) } ?? 1
    }

    /// Yazımlar tek zincirde serileştirilir (1.17): geç kalan BAYAT snapshot en
    /// son diske inmesin.
    func persist() {
        persist(snapshot)
    }

    private func persist(_ snapshot: LayoutSnapshot) {
        let previous = pendingPersistTask
        pendingPersistTask = Task { [config] in
            await previous?.value
            await config.updateUIState { state in
                // Karar 9: eski bool alanları `visibleSlots`'un projeksiyonu
                // olarak YAZILMAYA devam eder.
                state.leftSidebarOpen = snapshot.leftSidebarOpen
                state.rightSidebarOpen = snapshot.rightSidebarOpen
                state.panelLayout = snapshot.panelLayout
                state.projectGridLayouts = snapshot.projectGridLayouts
                state.uiScale = snapshot.uiScale
                state.uiFontFamily = snapshot.uiFontFamily
                state.projectToolsTab = snapshot.projectToolsTab?.rawValue
                state.allTerminalsGridLayout = snapshot.allTerminalsGridLayout
                // Karar 135: anahtar hiç yokken boş sözlük yazılmaz; bir kez
                // yazıldıktan sonra boş hâli de yazılır (silinen view diskte kalmasın).
                if !snapshot.customViewGridLayouts.isEmpty || state.customViewGridLayouts != nil {
                    state.customViewGridLayouts = snapshot.customViewGridLayouts
                }
                // Karar 150: hiç dokunulmadıysa (nil) anahtar yazılmaz.
                if let projects = snapshot.collapsedSidebarProjects {
                    state.collapsedSidebarProjects = projects
                }
                if let agentLists = snapshot.collapsedSidebarAgentLists {
                    state.collapsedSidebarAgentLists = agentLists
                }
                // Karar 151: hiç sıralanmadıysa (nil) anahtar yazılmaz.
                if let order = snapshot.sidebarNavigationOrder {
                    state.sidebarNavigationOrder = order
                }
                if let collapsed = snapshot.sidebarOtherCollapsed {
                    state.sidebarOtherCollapsed = collapsed
                }
                // Source Control bölümü ve Changes daraltması: hiç
                // dokunulmadıysa (nil) anahtar yazılmaz.
                if let section = snapshot.sourceControlSection {
                    state.sourceControlSection = section.rawValue
                }
                if let collapsed = snapshot.sourceControlChangesCollapsed {
                    state.sourceControlChangesCollapsed = collapsed
                }
                snapshot.remoteSidebar.write(to: &state)
            }
        }
    }
}
