import AppKit
import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import LumiUI
import XCTest
@testable import LumiAppCore

/// **Canlı kompozisyonun** top bar karakterizasyonu (Faz 6.4/6.6).
///
/// `HeaderBarView` artık hiçbir kontrolün adını bilmiyor; bar'ın gerçek
/// dizilişi `AppComposition.live`'ın kaydettiği descriptor kümesinden türüyor.
/// Bu test o kümeyi (servis grafiği olmadan, aynı katkıcı listesiyle) kurar ve
/// üç bölgenin çözümlenmiş id sırasını kilitler — kayıt sırası ya da `order`
/// değeri yanlışlıkla değişirse burada kırılır.
@MainActor
final class ShellToolbarCompositionTests: XCTestCase {
    private var fixture: ShellFixture!
    private var registries: ShellRegistries!

    override func setUp() async throws {
        fixture = await ShellFixture.make()
        // `AppComposition.live` ile AYNI katkıcı listesi.
        registries = ShellComposition.makeRegistries(
            contributors: [
                TerminalFeatureAssembly(), RepoFeatureAssembly(), UsageFeatureAssembly(),
                StatusBarFeatureAssembly(), TerminalLinkActionsAssembly(), AppUpdateFeatureAssembly(),
                RemoteFeatureAssembly(usage: UsageFeatureAssembly()),
            ]
        )
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
        registries = nil
    }

    private func ids(_ region: ToolbarRegion) -> [ToolbarItemID] {
        registries.toolbar.items(in: region, context: fixture.context).map(\.id)
    }

    // MARK: - Bölge karakterizasyonu

    /// Durum + global grup (sağdan sola: git · focus · usage). Settings karar
    /// 43'te alt bara taşındı. Codex göstergesi default kapalı (karar 32).
    func testTrailingRegionOrder() {
        fixture.openRepo()
        XCTAssertEqual(ids(.trailing), [
            .usageIndicator(.claude),
            .focusMode,
            .panelToggle(.right),
        ])
        XCTAssertFalse(ids(.trailing).contains(.settings), "settings alt barda (karar 43)")
    }

    // MARK: - Overlay'ler

    /// Karar 57: link eylemi popover'ı yalnız açık bir istek varken çizilir.
    func testTerminalLinkOverlayIsRegisteredAndGatedOnAnOpenRequest() async {
        let descriptor = registries.overlays.all.first { $0.id == .terminalLinkActions }
        XCTAssertNotNil(descriptor, "terminalLinkActions overlay'i kayıtlı değil")
        XCTAssertEqual(descriptor?.alignment, .topLeading)
        XCTAssertFalse(descriptor?.isPresented(fixture.context) ?? true)

        await fixture.context.terminalLinks.handle(TerminalLinkActivation(
            // Diskte var olmalı: olmayan yol popover açmaz (karar 116).
            terminalID: TerminalID(), link: "/tmp",
            gesture: .actions, anchor: CGPoint(x: 4, y: 4)
        ))

        XCTAssertTrue(descriptor?.isPresented(fixture.context) ?? false)
    }

    /// Karar 118: güncelleme dialogu ve alt bar segmenti `AppUpdateFeatureAssembly`'nin
    /// katkısıdır — katkıcı listesinden düşerse kart görünür ama dialog hiç çizilmez
    /// (girdi bloklanır). Segment yalnız hazır bir güncelleme varken görünür.
    func testAppUpdateDialogAndStatusItemAreRegistered() {
        let dialog = registries.overlays.all.first { $0.id == .installUpdateDialog }
        XCTAssertNotNil(dialog, "installUpdateDialog overlay'i kayıtlı değil")
        XCTAssertFalse(dialog?.isPresented(fixture.context) ?? true)
        fixture.context.dialogs.present(.installUpdate(
            InstallUpdateDialogState(version: "0.9.0", terminalCount: 0, isScheduledOnQuit: false)
        ))
        XCTAssertTrue(dialog?.isPresented(fixture.context) ?? false)
        XCTAssertFalse(ids(.statusTrailing).contains(.appUpdate), "hazır güncelleme yokken segment yok")
    }

    /// Karar 188: toast'lar sağ üstte, `Update Ready` kartı (karar 118) ayrı
    /// overlay'de sağ altta. Her biri yalnız kendi içeriği varken sunulur —
    /// boş bir yığın tıklamaları yutmaz, kart toast'larla birlikte doğmaz.
    func testToastsSitTopTrailingAndUpdateCardStaysBottomTrailing() {
        let toasts = registries.overlays.all.first { $0.id == .toasts }
        let card = registries.overlays.all.first { $0.id == .appUpdateCard }
        XCTAssertEqual(toasts?.alignment, .topTrailing)
        XCTAssertEqual(card?.alignment, .bottomTrailing)
        XCTAssertEqual(toasts?.layer, .standard, "toast'lar onay dialoglarının altında kalır")
        XCTAssertEqual(card?.layer, .standard)

        XCTAssertFalse(toasts?.isPresented(fixture.context) ?? true)
        XCTAssertFalse(card?.isPresented(fixture.context) ?? true)

        fixture.context.toasts.show(.info, title: "Saved")
        XCTAssertTrue(toasts?.isPresented(fixture.context) ?? false)
        XCTAssertFalse(card?.isPresented(fixture.context) ?? true, "toast güncelleme kartını sunmaz")
    }

    /// Karar 188: iki overlay de Settings'ten sonra kaydedilir — toast'lar ve
    /// kart Settings'in üstünde çizilmeye devam eder (bugünkü z-sırası).
    func testToastAndUpdateCardOverlaysAreRegisteredAfterSettings() {
        let order = registries.overlays.all.map(\.id)
        guard let settings = order.firstIndex(of: .settings),
              let toasts = order.firstIndex(of: .toasts),
              let card = order.firstIndex(of: .appUpdateCard) else {
            return XCTFail("settings / toasts / appUpdateCard overlay'leri kayıtlı değil")
        }
        XCTAssertLessThan(settings, toasts)
        XCTAssertLessThan(toasts, card)
    }

    /// Karar 73: kenar hover'ı overlay'i AÇIK BİR REPO İSTEMEZ. Sabit paneller
    /// de istemiyor; eski `activeRepoPath != nil` kapısı Remote
    /// route'unda ve hiç proje seçili değilken auto-reveal'ı sessizce
    /// kapatıyordu. Tek koşul, yuvanın kenar hover'ına uygun olmasıdır.
    func testPanelRevealOverlayIsPresentedWithoutAnActiveRepo() {
        let descriptor = registries.overlays.all.first { $0.id == .panelReveal }
        XCTAssertNotNil(descriptor, "panelReveal overlay'i kayıtlı değil")
        XCTAssertNil(fixture.context.activeRepoPath)
        XCTAssertFalse(descriptor?.isPresented(fixture.context) ?? true)

        // Yuva gizli + tercih açık: repo olmasa da şerit çizilmeli.
        fixture.context.layout.setSlotVisible(.left, false)
        fixture.context.layout.setAutoReveal(.left, true)

        XCTAssertTrue(descriptor?.isPresented(fixture.context) ?? false)
    }

    // MARK: - Alt bar (karar 43)

    func testStatusBarRegions() {
        XCTAssertEqual(ids(.statusLeading), [.settings])
        XCTAssertEqual(ids(.statusTrailing), [.keepAwake, .resourceManager])
    }

    func testStatusBarItemsAreRouteIndependent() {
        fixture.context.navigation.setRoute(.content(ContentRouteID("placeholder")))
        XCTAssertEqual(ids(.statusLeading), [.settings])
        XCTAssertEqual(ids(.statusTrailing), [.keepAwake, .resourceManager])
    }

    func testTrailingRegionIncludesCodexOnlyWhenEnabled() {
        fixture.enableUsageIndicator(.codex)
        XCTAssertEqual(ids(.trailing).prefix(2).map(\.self), [
            .usageIndicator(.claude),
            .usageIndicator(.codex),
        ], "sıra AgentProvider.allCases sırasıdır (eski enabledProviders)")
    }

    /// DeepSeek bakiyesi (karar 75) sağlayıcı ekseninin dışındadır: kendi
    /// config anahtarıyla açılır ve göstergelerin ARDINDA durur.
    func testTrailingRegionIncludesDeepSeekBalanceOnlyWhenEnabled() {
        XCTAssertFalse(
            ids(.trailing).contains(.deepSeekBalance),
            "varsayılan kapalı"
        )

        fixture.enableDeepSeekBalanceIndicator()

        XCTAssertEqual(ids(.trailing).prefix(2).map(\.self), [
            .usageIndicator(.claude),
            .deepSeekBalance,
        ], "bakiye, açık sağlayıcı göstergelerinin ardında durur")
    }

    /// Gezinme grubu: logo → hamburger (karar 55: tab şeridi kaldırıldı,
    /// toggle ürün adının ardına alındı).
    func testLeadingRegionOrder() {
        XCTAssertEqual(ids(.leading), [.logo, .panelToggle(.left)])
    }

    /// Üretim grubu: hızlı komutlar → grid ayarı → New <Provider> (karar 55:
    /// ayraç kaldırıldı; karar 96: hızlı komutlar grubun en soluna geldi;
    /// karar 208: varsayılan model / effort grid ile CTA arasında).
    func testCenterRegionOrder() {
        fixture.openRepo()
        XCTAssertEqual(ids(.center), [.favoriteFiles, .quickCommands, .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal])
    }

    /// `.bottom` yuvasının kayıtlı öğesi yok → toggle'ı bar'da görünmez.
    func testBottomSlotToggleIsHidden() {
        XCTAssertFalse(ids(.trailing).contains(.panelToggle(.bottom)))
        XCTAssertFalse(ids(.leading).contains(.panelToggle(.bottom)))
    }

    // MARK: - Üretim grubunun route kapısı (eski `if let activeTab`)

    func testProductionItemsAreHiddenWithoutAnActiveTab() {
        XCTAssertEqual(ids(.center), [], "tab yokken (.none) grid ayarı ve CTA çizilmez")
    }

    func testProductionItemsAreHiddenOnANonRepoRoute() {
        fixture.openRepo()
        XCTAssertEqual(ids(.center), [.favoriteFiles, .quickCommands, .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal])

        fixture.context.navigation.setRoute(.content(ContentRouteID("placeholder")))
        XCTAssertEqual(ids(.center), [], "repo-dışı route'ta üretim grubu bar'dan düşer")

        fixture.context.navigation.setRoute(.repo("/r/alpha"))
        XCTAssertEqual(ids(.center), [.favoriteFiles, .quickCommands, .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal], "geri dönüşte geri gelir")
    }

    // MARK: - Remote route'u (karar 55)

    /// Route değişince orta bölge o route'un KENDİ öğesine döner: grid ayarı ve
    /// CTA düşer, yerine route başlığı gelir.
    func testRemoteRouteReplacesTheProductionGroupWithItsOwnItem() {
        fixture.openRepo()
        XCTAssertEqual(ids(.center), [.favoriteFiles, .quickCommands, .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal])

        fixture.context.navigation.setRoute(.content(TasksPanelSection.remote.routeID))
        XCTAssertEqual(ids(.center), [ToolbarItemID("route.remote")], "route yalnız kendi öğesini gösterir")
    }

    /// Karar 198: kaldırılan Tasks / Prompts route'larının ne kendi içeriği
    /// (registry terminals'a düşer) ne de başlık öğesi kayıtlıdır.
    func testRetiredTasksAndPromptsRoutesAreNotRegistered() {
        for retired in ContentRouteID.retired {
            XCTAssertNotEqual(registries.routes.resolve(retired)?.id, retired, retired.rawValue)
            fixture.context.navigation.setRoute(.content(retired))
            XCTAssertEqual(ids(.center), [], retired.rawValue)
        }
    }

    /// Panel satırından dönüş: bir projeye tıklamak repo route'unu geri açar.
    func testOpeningARepoRestoresTheProductionGroup() {
        fixture.context.navigation.setRoute(.content(TasksPanelSection.remote.routeID))
        XCTAssertEqual(ids(.center), [ToolbarItemID("route.remote")])

        fixture.openRepo()
        XCTAssertEqual(ids(.center), [.favoriteFiles, .quickCommands, .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal])
    }

    func testEachSectionRegistersItsContentRoute() {
        for section in TasksPanelSection.allCases {
            XCTAssertEqual(
                registries.routes.resolve(section.routeID)?.id,
                section.routeID,
                "\(section.rawValue) route'u kayıtlı olmalı (yoksa terminals'a düşerdi)"
            )
        }
    }

    // MARK: - All Terminals (karar 103)

    /// Yüzey kontrolleri (Edit + grid) kalır, repo'ya bağlı olanlar (hızlı
    /// komutlar, favori dosyalar) düşer, route başlığı grubun BAŞINA gelir
    /// (birincil CTA'nın sağına değil). New <Provider> kalır — All
    /// Terminals'ta serbest terminal açar (karar 108).
    func testAllTerminalsRouteKeepsSurfaceControlsButDropsRepoActions() {
        fixture.openRepo()
        fixture.context.navigation.setRoute(AllTerminalsRoute.route)

        XCTAssertEqual(
            ids(.center),
            [ToolbarItemID("route.allTerminals"), .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal]
        )
    }

    /// Dar pencerenin son kademesinde yüzey başlığı düşer, kontroller kalır.
    func testSurfaceTitleIsTheOnlyItemDroppedWhenTheBarIsNarrow() {
        fixture.openRepo()
        fixture.context.navigation.setRoute(AllTerminalsRoute.route)

        XCTAssertEqual(
            registries.toolbar.items(in: .center, context: fixture.context, density: .minimal).map(\.id),
            [.arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal]
        )
        XCTAssertEqual(
            registries.toolbar.items(in: .trailing, context: fixture.context, density: .minimal).map(\.id),
            ids(.trailing),
            "durum göstergeleri ve global kontroller düşmez"
        )
    }

    /// Karar 135: her view kendi route'udur; registry önekli id'yi aile
    /// descriptor'ına çözer. Başlık view'ın adıdır; repo eylemleri düşer.
    func testCustomViewRouteResolvesToItsFamilyAndShowsTheViewName() async throws {
        XCTAssertEqual(
            registries.routes.resolve(.customView(CustomViewID(rawValue: "x")))?.id,
            .customViewFamily
        )
        fixture.openRepo()
        let terminals = fixture.context.terminals
        terminals.start() // idempotent; fixture.stop() susturur
        let meta = try XCTUnwrap(terminals.spawn(in: "/r/alpha"))
        let deadline = Date().addingTimeInterval(2)
        while terminals.meta(for: meta.id) == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let view = try XCTUnwrap(terminals.createCustomView(with: meta.id))

        fixture.context.navigation.setRoute(CustomViewRoute.route(view))

        XCTAssertEqual(
            ids(.center),
            [ToolbarItemID("route.customView"), .arrangeTerminals, .gridSettings, .claudeLaunchDefaults, .newTerminal]
        )
    }

    func testAllTerminalsRouteIsRegistered() {
        XCTAssertEqual(registries.routes.resolve(.allTerminals)?.id, .allTerminals)
    }

    /// Seçili proje yok → sağ panelin (Project Tools) çizilecek öğesi kalmaz;
    /// kalıcı görünürlük tercihi değişmez, projeye dönünce panel geri gelir.
    func testRightPanelHasNothingToShowOnAllTerminals() {
        fixture.openRepo()
        fixture.context.layout.setSlotVisible(.right, true)
        fixture.context.navigation.setRoute(AllTerminalsRoute.route)

        let resolved = registries.panels.resolved(
            slot: .right, layout: fixture.context.layout.panelLayout, context: fixture.context
        )
        XCTAssertTrue(resolved.isEmpty)
        XCTAssertTrue(fixture.context.layout.isSlotVisible(.right), "tercih korunur")

        fixture.openRepo()
        XCTAssertFalse(
            registries.panels.resolved(
                slot: .right, layout: fixture.context.layout.panelLayout, context: fixture.context
            ).isEmpty
        )
    }

    /// Kabuğun diğer öğeleri route'tan bağımsızdır (repo-dışı bir görünümde de
    /// gezinme ve global kontroller durur).
    func testShellItemsSurviveANonRepoRoute() {
        fixture.context.navigation.setRoute(.content(ContentRouteID("placeholder")))
        XCTAssertEqual(ids(.leading), [.logo, .panelToggle(.left)])
        XCTAssertTrue(ids(.trailing).contains(.focusMode))
    }
}

/// Canlı kompozisyonun descriptor'larını değerlendirmek için tamamen sahte
/// servislerle kurulmuş `ShellContext` (LumiUITests'teki fixture'ın
/// LumiAppTests karşılığı — paylaşılan `LumiTestSupport` yalnız LumiKit'e
/// bağlı olduğu için store/UI tiplerini göremez).
@MainActor
private struct ShellFixture {
    let context: ShellContext
    let shared: SharedStores

    static func make() async -> ShellFixture {
        let config = FakeConfigService()
        let terminalService = FakeTerminalService()
        let shared = SharedStores.make(
            config: config,
            terminal: terminalService,
            viewProvider: FakeTerminalViewProvider(),
            toastAutoDismissAfter: 60
        )
        let git = FakeGitService()
        let toasts = shared.toasts
        let repos = RepoStore(service: FakeRepoService())
        let context = ShellContext(
            navigation: shared.navigation,
            layout: shared.layout,
            dialogs: shared.dialogs,
            terminals: shared.terminals,
            repos: repos,
            workspaces: ProjectWorkspaceStore(service: FakeWorkspaceService(), config: config, repos: repos, toasts: toasts),
            quickCommands: QuickCommandStore(config: config, generator: FakeQuickCommandGenerator(), scripts: FakeQuickCommandScriptWriter(), launcher: FakeQuickCommandBackgroundLauncher(), toasts: toasts),
            favoriteFiles: FavoriteFileStore(config: config, toasts: toasts),
            git: GitStore(git: git, toasts: toasts),
            commitAssistant: CommitMessageAssistant(generator: FakeCommitMessageGenerator(), toasts: toasts),
            agentHistory: AgentHistoryStore(service: FakeAgentHistoryService(), transfer: FakeAgentSessionTransferService(), toasts: toasts),
            fileViewer: FileViewerStore(git: git, toasts: toasts),
            settings: shared.settings,
            remote: RemoteStore(service: FakeRemoteService()),
            remoteController: RemoteControllerStore(service: FakeRemoteControllerService()),
            sessionSchedule: SessionScheduleStore(starter: FakeSessionStarterService()),
            looseTerminals: LooseTerminalStore(config: config, toasts: toasts),
            toasts: toasts,
            onboarding: OnboardingStore(
                system: FakeSystemService(),
                settings: shared.settings,
                toasts: toasts,
                onComplete: {}
            ),
            usage: [:],
            customModels: CustomModelStore(service: FakeCustomModelService(), ollama: FakeOllamaService(), toasts: toasts),
            deepSeekBalance: DeepSeekBalanceStore(service: FakeDeepSeekBalanceService()),
            claudeAccounts: ClaudeAccountStore(service: FakeClaudeAccountService(), toasts: toasts),
            codexAccounts: CodexAccountStore(service: FakeCodexAccountService(), toasts: toasts),
            terminalLinks: TerminalLinkActionStore(
                terminals: shared.terminals, repos: repos, workspaces: ProjectWorkspaceStore(service: FakeWorkspaceService(), config: config, repos: repos, toasts: toasts)
            ),
            computerAwake: ComputerAwakeStore(
                terminals: shared.terminals, settings: shared.settings, assertion: FakeSleepAssertion(),
                lidSleep: FakeLidSleepControl()
            ),
            resourceUsage: ResourceUsageStore(
                terminals: shared.terminals, terminalService: terminalService, sampler: FakeProcessSampler()
            ),
            appUpdate: AppUpdateStore(currentVersion: "0.8.0", service: FakeAppReleaseService(), installer: FakeAppUpdateInstaller()),
            viewProvider: FakeTerminalViewProvider(),
            highlighter: NoopHighlighter(),
            markdownParser: FakeMarkdownParser(),
            actions: ShellActions(chooseFolder: { nil }, reveal: { _, _ in }, trash: { _, _ in })
        )
        return ShellFixture(context: context, shared: shared)
    }

    func stop() {
        shared.stop()
    }

    func openRepo(_ repoPath: String = "/r/alpha") {
        context.navigation.openTab(repoPath)
    }

    func enableUsageIndicator(_ provider: AgentProvider) {
        context.settings.setUsageIndicators(
            context.settings.current.usageIndicators.setting(true, for: provider)
        )
    }

    func enableDeepSeekBalanceIndicator() {
        context.settings.setUsageIndicators(
            context.settings.current.usageIndicators.settingDeepSeek(true)
        )
    }
}

/// FileViewer'ın gerçek `HighlightJSEngine`'ini (JSCore) testlere sokmamak için.
private final class NoopHighlighter: SyntaxHighlighting {
    func highlight(code: String, fileName: String, fontSize: CGFloat) async -> NSAttributedString {
        NSAttributedString(string: code)
    }
}
