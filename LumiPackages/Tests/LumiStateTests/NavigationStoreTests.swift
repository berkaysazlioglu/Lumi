import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// `NavigationStore` birim testleri — facade'sız (refactor 5.2).
/// Facade davranışı `WorkspaceStoreTests`'te ayrıca kilitlidir.
@MainActor
final class NavigationStoreTests: XCTestCase {
    private var config: FakeConfigService!
    private var terminals: SpyTerminalFocusCoordinator!
    private var store: NavigationStore!

    override func setUp() async throws {
        config = FakeConfigService()
        terminals = SpyTerminalFocusCoordinator()
        store = NavigationStore(config: config, terminals: terminals)
    }

    private func waitForPersist(minimumCount: Int = 1) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await config.uiStateUpdateCount < minimumCount {
            if Date() > deadline { return XCTFail("persist gerçekleşmedi") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Route sum type (5.1)

    func testDefaultRouteIsNone() {
        XCTAssertEqual(store.activeRoute, .none)
        XCTAssertNil(store.activeRepoPath)
    }

    func testOpenTabProducesRepoRoute() {
        store.openTab("/r/alpha")
        XCTAssertEqual(store.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(store.activeRepoPath, "/r/alpha")
    }

    func testContentRouteHasNoRepoProjection() {
        store.openTab("/r/alpha")
        var changes: [String?] = []
        store.onActiveRepoChanged = { _, new in changes.append(new) }

        store.setRoute(.content(ContentRouteID("remote")))

        XCTAssertEqual(store.activeRoute, .content(ContentRouteID("remote")))
        XCTAssertNil(store.activeRepoPath, "repo-dışı route repo projeksiyonu üretmez")
        XCTAssertEqual(changes, [nil], "repo → repo-dışı geçişi (old, nil) olarak bildirilir")
        XCTAssertEqual(store.openTabs, ["/r/alpha"], "tab listesi route'tan bağımsızdır")
    }

    func testRouteChangeBetweenNonRepoRoutesIsSilent() {
        var callCount = 0
        store.onActiveRepoChanged = { _, _ in callCount += 1 }

        store.setRoute(.content(ContentRouteID("remote")))
        store.setRoute(.none)

        XCTAssertEqual(callCount, 0, "repo ekseninde değişiklik yoksa köprü konuşmaz")
    }

    func testOnlyRepoRoutesActivateTerminalSurface() {
        store.setRoute(.content(ContentRouteID("remote")))
        XCTAssertTrue(terminals.calls.isEmpty, "repo-dışı route terminal yüzeyini etkilemez")

        store.setRoute(.repo("/r/alpha"))
        XCTAssertEqual(terminals.calls, [.activateSurface(.repo("/r/alpha"))])
    }

    // MARK: - Persist (karar 9)

    func testRepoRoutePersistsAsActiveTabPath() async throws {
        store.openTab("/r/alpha")
        try await waitForPersist()
        let persisted = await config.uiState()
        XCTAssertEqual(persisted.activeTab, "/r/alpha")
        XCTAssertEqual(persisted.openTabs, ["/r/alpha"])
    }

    func testNonRepoRouteWritesNilActiveTab() async throws {
        store.openTab("/r/alpha")
        try await waitForPersist()
        store.setRoute(.content(ContentRouteID("remote")))
        try await waitForPersist(minimumCount: 2)
        let persisted = await config.uiState()
        XCTAssertNil(persisted.activeTab, "repo-dışı route activeTab'a path yazmaz")
        XCTAssertEqual(persisted.openTabs, ["/r/alpha"], "açık tab'lar korunur")
    }

    // MARK: - activeRoute (K34, additive)

    func testNonRepoRoutePersistsRouteID() async throws {
        store.setRoute(.content(ContentRouteID("remote")))
        try await waitForPersist()

        let persisted = await config.uiState()
        XCTAssertEqual(persisted.activeRoute, "remote")
        XCTAssertNil(persisted.activeTab, "iki alan asla aynı anda dolu olmaz")
    }

    func testRepoRouteClearsRouteID() async throws {
        store.setRoute(.content(ContentRouteID("remote")))
        try await waitForPersist()
        store.openTab("/r/alpha")
        try await waitForPersist(minimumCount: 2)

        let persisted = await config.uiState()
        XCTAssertNil(persisted.activeRoute, "repo tab'ına dönünce bayat route silinir")
        XCTAssertEqual(persisted.activeTab, "/r/alpha")
    }

    func testLoadRestoresContentRoute() {
        let state = UIState(
            openTabs: ["/r/alpha"],
            activeTab: "/r/alpha",
            leftSidebarOpen: true,
            rightSidebarOpen: false,
            projectGridLayouts: [:],
            windowBounds: nil,
            windowMaximized: nil,
            activeRoute: "remote"
        )

        store.load(state: state, repos: [Repo(name: "alpha", path: "/r/alpha", isGitRepo: true, source: .projectsRoot)])

        XCTAssertEqual(store.activeRoute, .content(ContentRouteID("remote")))
        XCTAssertNil(store.activeRepoPath)
        XCTAssertEqual(store.openTabs, ["/r/alpha"], "tab listesi route'tan bağımsız yüklenir")
    }

    /// Karar 198: kaldırılan Tasks / Prompts route'unda kapatılan uygulama
    /// açık tab'a, tab yoksa All Terminals'a döner — Welcome çıkmazına değil.
    func testLoadSkipsRetiredContentRoutes() {
        for retired in ["tasks", "prompts"] {
            let withTab = UIState(
                openTabs: ["/r/alpha"],
                activeTab: "/r/alpha",
                leftSidebarOpen: true,
                rightSidebarOpen: false,
                projectGridLayouts: [:],
                windowBounds: nil,
                windowMaximized: nil,
                activeRoute: retired
            )
            store.load(state: withTab, repos: [Repo(name: "alpha", path: "/r/alpha", isGitRepo: true, source: .projectsRoot)])
            XCTAssertEqual(store.activeRoute, .repo("/r/alpha"), retired)

            let withoutTab = UIState(
                openTabs: [],
                activeTab: nil,
                leftSidebarOpen: true,
                rightSidebarOpen: false,
                projectGridLayouts: [:],
                windowBounds: nil,
                windowMaximized: nil,
                activeRoute: retired
            )
            store.load(state: withoutTab, repos: [])
            XCTAssertEqual(store.activeRoute, .content(.allTerminals), retired)
        }
    }

    /// `activeRoute` yoksa (eski dosya) `activeTab` otoritedir — karar 9.
    func testLoadFallsBackToActiveTabWhenRouteIsAbsent() {
        let state = UIState(
            openTabs: ["/r/alpha"],
            activeTab: "/r/alpha",
            leftSidebarOpen: true,
            rightSidebarOpen: false,
            projectGridLayouts: [:],
            windowBounds: nil,
            windowMaximized: nil
        )

        store.load(state: state, repos: [Repo(name: "alpha", path: "/r/alpha", isGitRepo: true, source: .projectsRoot)])

        XCTAssertEqual(store.activeRoute, .repo("/r/alpha"))
    }

    func testNavigationPersistDoesNotTouchLayoutFields() async throws {
        await config.seed(WorkspaceFixtures.uiState(
            leftSidebarOpen: false,
            rightSidebarOpen: true,
            projectGridLayouts: ["/r/alpha": GridLayout(mode: .columns, count: 3)]
        ))
        store.openTab("/r/alpha")
        try await waitForPersist()

        let persisted = await config.uiState()
        XCTAssertFalse(persisted.leftSidebarOpen, "navigasyon yazımı layout alanlarını ezmez")
        XCTAssertTrue(persisted.rightSidebarOpen)
        XCTAssertEqual(persisted.projectGridLayouts["/r/alpha"], GridLayout(mode: .columns, count: 3))
    }

    // MARK: - Close tab

    func testRequestCloseTabReturnsMinimizedCountWithoutClosing() {
        store.openTab("/r/alpha")
        terminals.minimizedByRepo["/r/alpha"] = [WorkspaceFixtures.meta("t1", repo: "/r/alpha")]

        XCTAssertEqual(store.requestCloseTab("/r/alpha"), 1, "guard sayıyı çağırana döner")
        XCTAssertEqual(store.openTabs, ["/r/alpha"], "tab henüz kapanmaz")
    }

    func testRequestCloseTabWithoutMinimizedClosesImmediately() {
        store.openTab("/r/alpha")
        XCTAssertNil(store.requestCloseTab("/r/alpha"))
        XCTAssertTrue(store.openTabs.isEmpty)
    }

    func testCloseTabEmitsTabClosedEventAfterRepoChange() {
        store.openTab("/r/alpha")
        var order: [String] = []
        store.onActiveRepoChanged = { _, _ in order.append("repoChanged") }
        store.onTabClosed = { order.append("tabClosed(\($0))") }

        store.closeTab("/r/alpha")

        XCTAssertEqual(order, ["repoChanged", "tabClosed(/r/alpha)"])
    }

    func testCloseInactiveTabStillEmitsEviction() {
        store.openTab("/r/alpha")
        store.openTab("/r/beta")
        var evicted: [String] = []
        store.onTabClosed = { evicted.append($0) }

        store.closeTab("/r/alpha")

        XCTAssertEqual(evicted, ["/r/alpha"])
        XCTAssertEqual(store.activeRepoPath, "/r/beta")
    }

    /// Son tab kapanınca route `.none` Welcome çıkmazı değil All Terminals'tır
    /// (karar 119'un evi); geçiş yüzey sözleşmesinden geçer.
    func testClosingLastTabFallsBackToAllTerminals() {
        store.openTab("/r/alpha")
        terminals.calls.removeAll()

        store.closeTab("/r/alpha")

        XCTAssertEqual(store.activeRoute, .content(.allTerminals))
        XCTAssertEqual(terminals.calls, [.activateSurface(.all), .closeAll("/r/alpha")])
    }

    /// All Terminals kapanan checkout'un hâlâ listede duran (ölmekte olan)
    /// kartlarını da kapsar — odak onlarda kalırsa bırakılır.
    func testClosingLastTabReleasesFocusOnTheClosingCheckout() {
        store.openTab("/r/alpha")
        terminals.activeRepoByScope[.all] = "/r/alpha"
        terminals.calls.removeAll()

        store.closeTab("/r/alpha")

        XCTAssertEqual(terminals.calls, [.activateSurface(.all), .focus(nil), .closeAll("/r/alpha")])
    }

    func testClosingActiveTabSwitchesToRemainingTabAndRemembersIt() {
        store.projectOrder = { ["/r/alpha", "/r/beta"] }
        store.openTab("/r/beta")
        store.openTab("/r/alpha")
        var routeChanges = 0
        store.onRouteChanged = { routeChanges += 1 }
        terminals.calls.removeAll()

        store.closeTab("/r/alpha")

        XCTAssertEqual(store.activeRoute, .repo("/r/beta"))
        XCTAssertEqual(terminals.calls, [.activateSurface(.repo("/r/beta")), .closeAll("/r/alpha")])
        XCTAssertEqual(store.lastCheckouts["/r/beta"], "/r/beta", "geçilen checkout hatırlanır")
        XCTAssertEqual(routeChanges, 1)
    }

    /// Ekrandaki All Terminals kapanan checkout'un seçili kartını gösteriyorsa
    /// odak bırakılır — sağ panel kapanan checkout'u hedeflemeye devam etmez.
    func testClosingInactiveTabReleasesFocusHeldOnAllTerminals() {
        store.openTab("/r/alpha")
        store.setRoute(.content(.allTerminals))
        terminals.activeRepoByScope[.all] = "/r/alpha"
        terminals.calls.removeAll()

        store.closeTab("/r/alpha")

        XCTAssertEqual(store.activeRoute, .content(.allTerminals), "route değişmez")
        XCTAssertEqual(terminals.calls, [.focus(nil), .closeAll("/r/alpha")])
    }

    /// Proje kaldırma / worktree düşmesi: aktif checkout en son kapanır, kardeş
    /// checkout'lar ara adımda öne alınmaz (izleme + git yüklemesi yok).
    func testCloseTabsClosesTheActiveCheckoutLast() {
        store.openTab("/r/other")
        store.openTab("/r/beta")
        store.openTab("/r/alpha")
        var announced: [String?] = []
        store.onActiveRepoChanged = { _, new in announced.append(new) }
        terminals.calls.removeAll()

        store.closeTabs(["/r/alpha", "/r/beta", "/r/missing"])

        XCTAssertEqual(store.openTabs, ["/r/other"])
        XCTAssertEqual(store.activeRoute, .repo("/r/other"))
        XCTAssertEqual(
            terminals.calls.filter { if case .activateSurface = $0 { true } else { false } },
            [.activateSurface(.repo("/r/other"))],
            "yalnız kalan checkout öne alınır"
        )
        XCTAssertFalse(announced.contains("/r/beta"), "kapanacak kardeş hiç hedef olmaz")
    }

    func testLoadWithoutRouteOrTabsOpensAllTerminals() {
        store.load(state: WorkspaceFixtures.uiState(), repos: WorkspaceFixtures.repos)

        XCTAssertEqual(store.activeRoute, .content(.allTerminals))
        XCTAssertEqual(terminals.calls, [.activateSurface(.all)])
    }

    // MARK: - Serbest terminaller (karar 108)

    func testPathOutsideProjectsAndTabsIsLoose() {
        wireProjects(["/r/alpha"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])
        XCTAssertTrue(store.isLooseTerminalPath("/Users/me"))
        XCTAssertFalse(store.isLooseTerminalPath("/r/alpha"))
        XCTAssertFalse(store.isLooseTerminalPath("/r/alpha/wt"))
    }

    func testOpenTabCountsAsOwnedWithoutProjectBridge() {
        store.openTab("/r/beta")
        XCTAssertFalse(store.isLooseTerminalPath("/r/beta"))
        XCTAssertTrue(store.isLooseTerminalPath("/Users/me"))
    }

    /// Route dışından (Lumi araçları / telefon) doğan terminalin checkout'u
    /// resume filtresine girsin diye tab'ı açılır — route'a ve aktif repo
    /// köprüsüne dokunmadan.
    func testRegisterOpenTabAddsCheckoutWithoutChangingRoute() async throws {
        wireProjects(["/r/alpha", "/r/beta"], checkouts: ["/r/beta": ["/r/beta/wt"]])
        store.openTab("/r/alpha")
        var repoChanges: [String?] = []
        store.onActiveRepoChanged = { _, new in repoChanges.append(new) }
        let persistsBefore = await config.uiStateUpdateCount

        XCTAssertTrue(store.registerOpenTab("/r/beta/wt"))

        XCTAssertEqual(store.openTabs, ["/r/alpha", "/r/beta/wt"])
        XCTAssertEqual(store.activeRoute, .repo("/r/alpha"))
        XCTAssertTrue(repoChanges.isEmpty)
        try await waitForPersist(minimumCount: persistsBefore + 1)
        let state = await config.uiState()
        XCTAssertEqual(state.openTabs, ["/r/alpha", "/r/beta/wt"])
    }

    func testRegisterOpenTabIgnoresOpenAndLoosePaths() {
        wireProjects(["/r/alpha"])
        store.openTab("/r/alpha")

        XCTAssertFalse(store.registerOpenTab("/r/alpha"))
        XCTAssertFalse(store.registerOpenTab("/Users/me"))

        XCTAssertEqual(store.openTabs, ["/r/alpha"])
    }

    /// Serbest terminale gitmek ev dizinini repo tab'ı yapmaz: aktif repo
    /// köprüsü (dosya izleyici + tarama) hiç ateşlenmez.
    func testLooseTerminalSurfaceIsAllTerminalsAndNeverOpensTab() {
        wireProjects(["/r/alpha"])
        var repoChanges: [String?] = []
        store.onActiveRepoChanged = { _, new in repoChanges.append(new) }

        store.openTerminalSurface(for: "/Users/me")

        XCTAssertEqual(store.activeRoute, .content(.allTerminals))
        XCTAssertFalse(store.openTabs.contains("/Users/me"))
        XCTAssertTrue(repoChanges.allSatisfy { $0 == nil })
    }

    func testLooseTerminalSurfaceKeepsAllTerminalsRouteWithoutRetransition() {
        store.setRoute(.content(.allTerminals))
        let before = terminals.calls.count

        store.openTerminalSurface(for: "/Users/me")

        XCTAssertEqual(store.activeRoute, .content(.allTerminals))
        XCTAssertEqual(terminals.calls.count, before)
    }

    func testCheckoutTerminalSurfaceOpensItsRepo() {
        wireProjects(["/r/alpha"])
        store.setRoute(.content(.allTerminals))

        store.openTerminalSurface(for: "/r/alpha")

        XCTAssertEqual(store.activeRoute, .repo("/r/alpha"))
        XCTAssertEqual(store.openTabs, ["/r/alpha"])
    }

    // MARK: - Proje gezinmesi (karar 65)

    private func wireProjects(_ projects: [String], checkouts: [String: [String]] = [:]) {
        store.projectOrder = { projects }
        store.projectCheckouts = { [$0] + (checkouts[$0] ?? []) }
    }

    /// Hiç kullanılmamış projede projenin KÖKÜ açılır.
    func testCheckoutToOpenFallsBackToProjectRoot() {
        wireProjects(["/r/alpha"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])
        XCTAssertEqual(store.checkoutToOpen(in: "/r/alpha"), "/r/alpha")
    }

    /// Bir checkout aktif olunca projesine karşı hatırlanır.
    func testActivatingCheckoutRemembersItForItsProject() {
        wireProjects(["/r/alpha"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])

        store.openTab("/r/alpha/wt")

        XCTAssertEqual(store.lastCheckouts["/r/alpha"], "/r/alpha/wt")
        XCTAssertEqual(store.checkoutToOpen(in: "/r/alpha"), "/r/alpha/wt")
    }

    /// Hatırlanan checkout projeden düşmüşse (worktree silinmiş) köke dönülür —
    /// aksi hâlde kısayol var olmayan bir yola giderdi.
    func testCheckoutToOpenIgnoresRememberedCheckoutThatLeftTheProject() {
        wireProjects(["/r/alpha"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])
        store.openTab("/r/alpha/wt")

        wireProjects(["/r/alpha"]) // worktree kayboldu

        XCTAssertEqual(store.checkoutToOpen(in: "/r/alpha"), "/r/alpha")
    }

    /// Bir checkout'un hangi projeye ait olduğu köprüden çözülür; projenin
    /// kendisi de kendi checkout'udur.
    func testProjectPathContainingResolvesBothRootAndWorktree() {
        wireProjects(["/r/alpha", "/r/beta"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])

        XCTAssertEqual(store.projectPath(containing: "/r/alpha"), "/r/alpha")
        XCTAssertEqual(store.projectPath(containing: "/r/alpha/wt"), "/r/alpha")
        XCTAssertNil(store.projectPath(containing: "/r/unknown"))
    }

    /// Köprü yoksa (proje feature'ı olmayan kompozisyon) proje gezinmesi
    /// sessizce devre dışıdır — tab davranışı bozulmaz.
    func testProjectNavigationIsInertWithoutBridge() {
        store.openTab("/r/alpha")
        store.openProject(at: 0)
        XCTAssertEqual(store.activeRepoPath, "/r/alpha")
        XCTAssertTrue(store.lastCheckouts.isEmpty)
    }

    /// Hatırlanan checkout diske iner ve geri okunur (additive, karar 9).
    func testLastCheckoutsRoundTripThroughUIState() async throws {
        wireProjects(["/r/alpha"], checkouts: ["/r/alpha": ["/r/alpha/wt"]])
        store.openTab("/r/alpha/wt")
        try await waitForPersist()

        let written = await config.uiState()
        XCTAssertEqual(written.lastCheckouts["/r/alpha"], "/r/alpha/wt")

        let reloaded = NavigationStore(config: config, terminals: terminals)
        reloaded.load(state: written, repos: [])
        XCTAssertEqual(reloaded.lastCheckouts["/r/alpha"], "/r/alpha/wt")
    }
}
