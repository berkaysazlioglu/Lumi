import AppKit
import LumiKit
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiState
@testable import LumiUI

/// Projects ▸ `Remote`: çizim ve tıklar gerçek pencerede.
@MainActor
final class RemoteTerminalsSectionTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var stage: RemoteSidebarStage?
    private var shell: ShellContext { fixture.context }
    private var fake: FakeRemoteControllerService { fixture.remoteController }
    private var layout: LayoutStore { shell.layout }

    private static let size = NSSize(width: 300, height: 520)
    /// Yalnız hub'lar çizilirken ilk hub satırının ortası.
    private static let hubRowY = SidebarHeaderMetrics.rowHeight / 2

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
        fixture.openRepo()
    }

    override func tearDown() async throws {
        stage?.close()
        stage = nil
        fixture?.stop()
        fixture = nil
    }

    // MARK: - Bölüm

    func testNothingIsDrawnWithoutHubs() async throws {
        XCTAssertEqual(height { RemoteTerminalsSection(searchText: "") }, 0)

        try await publish([RemoteSample.build])
        XCTAssertGreaterThan(height { RemoteTerminalsSection(searchText: "") }, SidebarHeaderMetrics.rowHeight)
        XCTAssertEqual(height { RemoteTerminalsSection(searchText: "no such thing") }, 0, "eşleşme yokken arama bölümü gizler")
    }

    /// Yerel proje eşleşmezken uzak ağaçta eşleşme varsa liste boş değildir.
    func testNoMatchingProjectsYieldsToARemoteMatch() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        XCTAssertEqual(height { NoMatchingProjects(searchText: "rocket") }, 0)
        XCTAssertGreaterThan(height { NoMatchingProjects(searchText: "nothing") }, 0)
    }

    func testCollapsedSectionHidesItsHubsExceptWhileSearching() async throws {
        try await publish([RemoteSample.build, RemoteSample.office])
        let open = height { RemoteTerminalsSection(searchText: "") }
        layout.toggleSidebarRemoteCollapsed()

        XCTAssertEqual(open - height { RemoteTerminalsSection(searchText: "") }, SidebarHeaderMetrics.rowHeight * 2)
        XCTAssertGreaterThan(height { RemoteTerminalsSection(searchText: "office") }, SidebarHeaderMetrics.rowHeight)
        XCTAssertTrue(layout.isSidebarRemoteCollapsed, "arama tercihi değiştirmez")
    }

    /// Birini açmak ötekini kapatmaz; her hub kendi ağacını taşır.
    func testTwoConnectedHubsStayOpenTogether() async throws {
        try await publish([RemoteSample.build, RemoteSample.studio], connected: ["build", "lan-studio"])
        let both = height { RemoteTerminalsSection(searchText: "") }

        layout.setRemoteHubCollapsed("build", true)
        let onlyStudio = height { RemoteTerminalsSection(searchText: "") }
        layout.setRemoteHubCollapsed("build", false)
        layout.setRemoteHubCollapsed("lan-studio", true)
        let onlyBuild = height { RemoteTerminalsSection(searchText: "") }
        layout.setRemoteHubCollapsed("build", true)
        let none = height { RemoteTerminalsSection(searchText: "") }

        XCTAssertGreaterThan(onlyStudio, none)
        XCTAssertGreaterThan(onlyBuild, none)
        XCTAssertEqual(both - none, (onlyStudio - none) + (onlyBuild - none), accuracy: 0.5)
    }

    // MARK: - Hub satırı

    func testClickOnAConnectedHubTogglesItsTree() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        let stage = open(RemoteSample.build)

        try stage.click(x: 60, y: Self.hubRowY)
        XCTAssertTrue(layout.isRemoteHubCollapsed("build"))
        await stage.settle()
        try stage.click(x: 60, y: Self.hubRowY)

        XCTAssertFalse(layout.isRemoteHubCollapsed("build"))
        XCTAssertEqual(fake.connects, [])
    }

    func testRememberedPasswordConnectsWithoutAskingAndOpensTheTree() async throws {
        try await publish([RemoteSample.build])
        fake.rememberedHubs = ["build"]
        layout.setRemoteHubCollapsed("build", true)
        let stage = open(RemoteSample.build)

        try stage.click(x: 60, y: Self.hubRowY)
        await stage.waitUntil { !self.fake.connects.isEmpty }

        XCTAssertEqual(fake.connects, [.init(hubId: "build", password: nil, remember: true)])
        XCTAssertFalse(layout.isRemoteHubCollapsed("build"), "yeniden bağlanan ağacı görür")
        XCTAssertNil(stage.popover)
    }

    func testUnknownPasswordIsAskedInAPopoverThatDoesNotMoveTheTree() async throws {
        try await publish([RemoteSample.build])
        let stage = open(RemoteSample.build)

        try stage.click(x: 60, y: Self.hubRowY)
        await stage.waitUntil("şifre formu açılmadı") { !stage.popoverFields.isEmpty }
        XCTAssertEqual(fake.connects, [])
        try stage.enter("hunter2")
        await stage.waitUntil("şifre gönderilmedi") { !self.fake.connects.isEmpty }
        XCTAssertEqual(fake.connects, [.init(hubId: "build", password: "hunter2", remember: true)])

        fake.emit(.linkChanged(hubId: "build", .connecting))
        await stage.settle()
        XCTAssertNotNil(stage.popover, "sonuç formda beklenir")
        fake.emitConnected("build", RemoteSample.buildSnapshot)
        await stage.waitUntil("bağlanınca form kapanmadı") { stage.popover == nil }
    }

    /// Karar 216: ilk denemede hub anahtarı onaylatır; kullanıcı onu görüp şifreyi yeniden girer.
    func testARefusedAttemptShowsTheReasonAndAsksAgain() async throws {
        try await publish([RemoteSample.studio])
        fake.rememberedHubs = ["lan-studio"]
        let stage = open(RemoteSample.studio)
        try stage.click(x: 60, y: Self.hubRowY)
        await stage.waitUntil { self.fake.connects.count == 1 }
        XCTAssertNil(stage.popover)

        fake.emit(.linkChanged(hubId: "lan-studio", .connecting))
        fake.emit(.linkChanged(hubId: "lan-studio", .rejected(reason: "confirm_key")))
        await stage.waitUntil("reddedilen denemede form açılmadı") { !stage.popoverFields.isEmpty }
        try stage.enter("hunter2")
        await stage.waitUntil { self.fake.connects.count == 2 }

        XCTAssertEqual(fake.connects.last, .init(hubId: "lan-studio", password: "hunter2", remember: true))
        fake.emit(.linkChanged(hubId: "lan-studio", .rejected(reason: "wrong_password")))
        await stage.settle(.milliseconds(300))
        XCTAssertFalse(stage.popoverFields.isEmpty, "ikinci rette form açık kalır")
    }

    func testCancelStopsAnAttemptInProgress() async throws {
        try await publish([RemoteSample.build])
        let stage = open(RemoteSample.build)
        try stage.click(x: 60, y: Self.hubRowY)
        await stage.waitUntil { !stage.popoverFields.isEmpty }
        try stage.enter("hunter2")
        fake.emit(.linkChanged(hubId: "build", .connecting))
        await stage.settle(.milliseconds(300))

        // Formun son satırı: `Connect` · `Cancel`.
        let form = try XCTUnwrap(stage.popoverContent)
        let bottom = form.bounds.height - form.safeAreaInsets.top - form.safeAreaInsets.bottom
        try stage.clickInPopover(x: 150, y: bottom - Theme.Spacing.lg - Theme.Spacing.lg)
        await stage.waitUntil("form kapanmadı") { stage.popover == nil }
        XCTAssertEqual(fake.disconnects, ["build"])

        fake.emit(.linkChanged(hubId: "build", .rejected(reason: "wrong_password")))
        await stage.settle(.milliseconds(400))
        XCTAssertNil(stage.popover, "bırakılan denemenin sonucu formu açmaz")
    }

    func testAnUnaskedRefusalDoesNotOpenTheForm() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        let stage = open(RemoteSample.build)
        await stage.settle()

        fake.emit(.linkChanged(hubId: "build", .rejected(reason: "revoked")))
        await stage.settle(.milliseconds(400))
        XCTAssertNil(stage.popover)

        try stage.click(x: 60, y: Self.hubRowY)
        await stage.waitUntil("reddedilmiş hub'a tık formu açmadı") { !stage.popoverFields.isEmpty }
        XCTAssertEqual(fake.connects, [])
    }

    func testAnOfflineServerHubIgnoresClicks() async throws {
        try await publish([RemoteSample.office])
        fake.rememberedHubs = ["office"]
        let stage = open(RemoteSample.office)

        try stage.click(x: 60, y: Self.hubRowY)
        await stage.settle(.milliseconds(300))

        XCTAssertEqual(fake.connects, [])
        XCTAssertNil(stage.popover)
        XCTAssertFalse(layout.isRemoteHubCollapsed("office"))
    }

    // MARK: - Hub menüsü

    func testMenuDisconnectsAConnectedHub() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        let stage = open(RemoteSample.build)
        await stage.settle()

        try await openMenu(on: stage)
        try stage.clickMenuRow(0)
        await stage.waitUntil("menü kapanmadı") { stage.popover == nil }

        XCTAssertEqual(fake.disconnects, ["build"])
    }

    /// Menüden forma geçişte popover kapanmaz; içeriği değişir.
    func testMenuConnectSwapsToThePasswordForm() async throws {
        try await publish([RemoteSample.build])
        let stage = open(RemoteSample.build)
        try await openMenu(on: stage)

        try stage.clickMenuRow(0)
        await stage.waitUntil("form açılmadı") { !stage.popoverFields.isEmpty }
        await stage.settle(.milliseconds(400))

        XCTAssertFalse(stage.popoverFields.isEmpty)
        XCTAssertEqual(stage.window.childWindows?.filter(\.isVisible).count, 1)
    }

    func testMenuRenamesAndRemovesADirectHub() async throws {
        try await publish([RemoteSample.studio])
        let stage = open(RemoteSample.studio)
        try await openMenu(on: stage)
        try stage.clickMenuRow(1)
        await stage.waitUntil("ad formu açılmadı") { stage.popoverFields.first?.stringValue == "Studio" }
        try stage.enter("Render box")
        await stage.waitUntil { stage.popover == nil }
        XCTAssertEqual(fake.renamedHubs, [.init(hubId: "lan-studio", name: "Render box")])

        await stage.settle(.milliseconds(300))
        try await openMenu(on: stage)
        try stage.clickMenuRow(2, dividersAbove: 1)
        await stage.waitUntil { self.fake.removedHubs == ["lan-studio"] }
    }

    // MARK: - Ağaç

    func testClickOnAnAgentOpensItsTerminal() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        let stage = open(RemoteSample.build)
        shell.remoteController.page = .mobile

        var opened: [String] = []
        try await stage.sweep(x: 150, pause: .milliseconds(30)) { _ in
            // Başlıklara denk gelen tık daraltır; sıradaki tık yine açık ağaca gelsin.
            self.layout.forgetRemoteHub("build")
            if let ref = self.shell.remoteController.selectedSession, opened.last != ref.sessionId {
                opened.append(ref.sessionId)
            }
        }

        XCTAssertEqual(opened, ["s1", "s2", "s3", "s4"], "hub'ın sırası")
        XCTAssertTrue(shell.isRemoteRouteActive)
        XCTAssertEqual(shell.remoteController.page, .terminal)
    }

    /// Bağlantı kopunca ağaç yerinde kalır ama ne sol ne sağ tık işler.
    func testALostLinkKeepsTheTreeButIgnoresClicks() async throws {
        try await publish([RemoteSample.studio], connected: ["lan-studio"])
        let live = height { RemoteHubGroup(hub: RemoteSample.studio, search: RemoteTreeSearch("")) }
        fake.emit(.linkChanged(hubId: "lan-studio", .waitingForHub))
        try await waitForLink("lan-studio", .waitingForHub)

        XCTAssertEqual(height { RemoteHubGroup(hub: RemoteSample.studio, search: RemoteTreeSearch("")) }, live)
        let stage = RemoteSidebarStage(shell: shell, size: Self.size) {
            RemoteHubGroup(hub: RemoteSample.studio, search: RemoteTreeSearch(""))
                .padding(.top, -SidebarHeaderMetrics.rowHeight)
        }
        self.stage = stage
        await stage.settle()
        try await stage.sweep(x: 150)
        try await stage.sweep(x: Self.size.width - 16)
        XCTAssertNil(stage.popover, "soluk `+` menü açtı")
        try await stage.sweep(x: 150, secondary: true)

        XCTAssertNil(shell.remoteController.selectedSession)
        XCTAssertNil(stage.popover)
        XCTAssertFalse(layout.isRemoteProjectCollapsed(hubId: "lan-studio", path: "/p/studio"))
    }

    func testPlusStartsATerminalInItsCheckout() async throws {
        let stage = RemoteSidebarStage(shell: shell, size: NSSize(width: 300, height: 200)) {
            RemoteCheckoutGroup(hubId: "build", checkout: RemoteSample.buildSnapshot.projects[0].checkouts[0],
                                title: "Launch pad", agents: [])
        }
        self.stage = stage
        await stage.settle()
        // Satırın kendisi tıklanmaz; `+` sağ uçtadır.
        try stage.click(x: 60, y: 14)
        await stage.settle()
        XCTAssertNil(stage.popover)
        try stage.click(x: 300 - Theme.Spacing.sm - Theme.Spacing.md, y: 14)
        await stage.waitUntil("`+` menüsü açılmadı") { stage.popover != nil }
        await stage.settle(.milliseconds(300))

        try stage.clickMenuRow(0)
        await stage.waitUntil { !self.fake.starts.isEmpty }

        XCTAssertEqual(fake.starts, [.init(hubId: "build", checkoutPath: "/p/rocket", kind: .claude(model: nil))])
        await stage.waitUntil { self.shell.isRemoteRouteActive }
    }

    func testNewTerminalMenuOffersClaudeModelsAndBash() {
        var started: [RemoteSessionKind] = []
        let actions = RemoteNewTerminalButton.items { started.append($0) }.compactMap { item -> (String, () -> Void)? in
            guard case .action(let title, _, _, _, let action) = item else { return nil }
            return (title, action)
        }
        XCTAssertEqual(actions.map(\.0), ["New Claude"] + ClaudeModelAlias.allCases.map { "New Claude · \($0.displayName)" } + ["New Bash"])
        actions.forEach { $0.1() }
        XCTAssertEqual(started, [.claude(model: nil)] + ClaudeModelAlias.allCases.map { .claude(model: $0) } + [.shell])
    }

    /// Tek ajan daraltılmış listede de görünür; birden çoğu özetlenir.
    func testCollapsingTheAgentListHidesOnlySeveralAgents() async throws {
        let checkouts = RemoteSample.buildSnapshot.projects[0].checkouts
        func group(_ index: Int) -> CGFloat {
            height {
                RemoteCheckoutGroup(hubId: "build", checkout: checkouts[index], title: "x",
                                    agents: RemoteSample.buildSnapshot.sessions(of: checkouts[index].agentIds))
            }
        }
        let (several, single) = (group(0), group(1))
        for checkout in checkouts { layout.toggleRemoteAgentListCollapsed(hubId: "build", path: checkout.path) }
        XCTAssertLessThan(group(0), several)
        XCTAssertEqual(group(1), single)
    }

    // MARK: - Gözlem

    /// Arama kapalıyken bölüm yalnız hub listesini okur: ajan akışı onu uyandırmaz.
    func testTheSectionDoesNotReadSnapshotsUnlessSearching() async throws {
        try await publish([RemoteSample.build], connected: ["build"])
        let controller = shell.remoteController
        func wakes(searching text: String) async throws -> Bool {
            let flag = Flag()
            withObservationTracking { _ = controller.hubs(matching: RemoteTreeSearch(text)) } onChange: { flag.didFire = true }
            var next = RemoteSample.buildSnapshot
            next.sessions[0].title = "changed \(text)"
            fake.emit(.snapshotChanged(hubId: "build", next))
            try await waitUntil { controller.snapshots["build"] == next }
            return flag.didFire
        }
        let idle = try await wakes(searching: "")
        XCTAssertFalse(idle)
        let searching = try await wakes(searching: "rocket")
        XCTAssertTrue(searching)
    }

    private final class Flag: @unchecked Sendable { var didFire = false }

    // MARK: - Yardımcılar

    private func publish(_ hubs: [RemoteHubInfo], connected: [String] = []) async throws {
        fake.emit(.hubsChanged(hubs))
        for id in connected {
            fake.emitConnected(id, id == "build" ? RemoteSample.buildSnapshot : RemoteSample.studioSnapshot)
        }
        let store = shell.remoteController
        try await waitUntil { store.hubs == hubs && connected.allSatisfy { store.snapshots[$0] != nil } }
    }

    private func waitForLink(_ hubId: String, _ link: RemoteHubLinkState) async throws {
        let store = shell.remoteController
        try await waitUntil { store.linkState(hubId) == link }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > deadline { return XCTFail("koşul sağlanmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Hub'ın satırı pencerenin en üstünde, ağacı altında.
    private func open(_ hub: RemoteHubInfo) -> RemoteSidebarStage {
        let stage = RemoteSidebarStage(shell: shell, size: Self.size) {
            RemoteHubGroup(hub: hub, search: RemoteTreeSearch(""))
        }
        self.stage = stage
        return stage
    }

    private func openMenu(on stage: RemoteSidebarStage) async throws {
        await stage.settle()
        try stage.click(x: 60, y: Self.hubRowY, secondary: true)
        await stage.waitUntil("hub menüsü açılmadı") { stage.popover != nil }
        await stage.settle(.milliseconds(300))
    }

    private func height(@ViewBuilder _ content: () -> some View) -> CGFloat {
        NSHostingView(rootView: content().frame(width: Self.size.width)
            .fixedSize(horizontal: false, vertical: true).environment(\.shell, shell)).fittingSize.height
    }
}
