import LumiKit
import LumiState
import XCTest
@testable import LumiUI

/// Hub satırının, uzak ağacın ve Remote route'unun view'sız kuralları.
@MainActor
final class RemoteHubLogicTests: XCTestCase {
    private let online = RemoteHubInfo(id: "a", name: "Build Mac", isOnline: true)
    private let offline = RemoteHubInfo(id: "b", name: "Office", isOnline: false)
    private let untried = RemoteHubInfo(id: "c", name: "Studio", isOnline: false, address: "192.168.1.20:47600")
    private let reachable = RemoteHubInfo(id: "d", name: "Studio", isOnline: true, address: "192.168.1.21:47600")

    // MARK: - Durum dili

    func testLinkStateDecidesTheStatusBeforeTheDirectory() {
        for hub in [online, offline, untried, reachable] {
            assertStatus(hub, .connected, .connected, "connected")
            assertStatus(hub, .connecting, .connecting, "connecting…", isBusy: true)
            assertStatus(hub, .waitingForHub, .inactive, "waiting…", isBusy: true)
            assertStatus(hub, .rejected(reason: "wrong_password"), .refused, "refused")
        }
    }

    /// Denenmemiş yerel hub'a "offline" denmez: çevrimiçi olduğu ancak denenince bilinir.
    func testADisconnectedHubSaysWhetherItIsReachable() {
        assertStatus(online, .disconnected, .online, "online")
        assertStatus(reachable, .disconnected, .online, "online")
        assertStatus(offline, .disconnected, .inactive, "offline")
        assertStatus(untried, .disconnected, .inactive, "not connected")
    }

    private func assertStatus(
        _ hub: RemoteHubInfo, _ link: RemoteHubLinkState, _ tone: RemoteHubStatus.Tone, _ label: String,
        isBusy: Bool = false, line: UInt = #line
    ) {
        let status = RemoteHubStatus(hub: hub, link: link)
        XCTAssertEqual(status.tone, tone, line: line)
        XCTAssertEqual(status.label, label, line: line)
        XCTAssertEqual(status.isBusy, isBusy, line: line)
    }

    // MARK: - Tık ve menü

    func testClickDecision() {
        let rejected = RemoteHubLinkState.rejected(reason: "revoked")
        for hub in [online, offline, untried] {
            XCTAssertEqual(RemoteHubActivation.resolve(hub: hub, link: .connected), .toggleTree)
            XCTAssertNil(RemoteHubActivation.resolve(hub: hub, link: .connecting))
            XCTAssertNil(RemoteHubActivation.resolve(hub: hub, link: .waitingForHub))
        }
        for hub in [online, untried] {
            XCTAssertEqual(RemoteHubActivation.resolve(hub: hub, link: .disconnected), .connect)
            XCTAssertEqual(RemoteHubActivation.resolve(hub: hub, link: rejected), .askPassword)
        }
        XCTAssertNil(RemoteHubActivation.resolve(hub: offline, link: .disconnected))
        XCTAssertNil(RemoteHubActivation.resolve(hub: offline, link: rejected))
    }

    func testMenuOffersNamingAndRemovalOnlyForDirectHubs() {
        for link in [RemoteHubLinkState.connected, .connecting, .waitingForHub] {
            XCTAssertEqual(RemoteHubMenuAction.available(hub: online, link: link), [.disconnect])
            XCTAssertEqual(RemoteHubMenuAction.available(hub: untried, link: link), [.disconnect, .rename, .remove])
        }
        for link in [RemoteHubLinkState.disconnected, .rejected(reason: "locked")] {
            XCTAssertEqual(RemoteHubMenuAction.available(hub: online, link: link), [.connect])
            XCTAssertEqual(RemoteHubMenuAction.available(hub: untried, link: link), [.connect, .rename, .remove])
        }
    }

    func testClosingOnePopoverContentLeavesTheOthersOpen() {
        var popover = RemoteHubPopover()
        popover.show(.rename)
        popover.close(.password)
        XCTAssertTrue(popover.isPresented)
        popover.show(.password)
        popover.close(.password)
        XCTAssertFalse(popover.isPresented)
    }

    // MARK: - Ajan

    func testAgentTitleFallsBackToItsProviderThenShell() {
        XCTAssertEqual(RemoteSample.session("a", "Fix it").displayTitle, "Fix it")
        XCTAssertEqual(RemoteSample.session("a", "").displayTitle, "Claude")
        XCTAssertEqual(RemoteSample.session("a", nil, provider: .codex).displayTitle, "Codex")
        XCTAssertEqual(RemoteSample.session("a", nil, provider: nil).displayTitle, "Shell")
    }

    /// Hub'ın `waitingUnseen`'i vurgulanmaz: bu Mac'te "görüldü" olmazdı.
    func testOnlyAPendingDecisionOutOfSightNeedsAttention() {
        let waiting = RemoteSample.session("a", "x", status: .waitingUnseen)
        let deciding = RemoteSample.session("a", "x", status: .waitingUnseen, awaiting: true)
        XCTAssertFalse(waiting.needsAttention(isShown: false))
        XCTAssertEqual(waiting.activityState, .done)
        XCTAssertTrue(deciding.needsAttention(isShown: false))
        XCTAssertFalse(deciding.needsAttention(isShown: true))
        XCTAssertEqual(deciding.activityState, .awaitingDecision)
    }

    func testUnknownStatusReadsAsIdle() {
        XCTAssertEqual(RemoteSessionInfo(id: "a", repoName: "x", status: "brand-new").activityState, .idle)
    }

    // MARK: - Arama

    func testSearchKeepsWholeProjectsThatMatchAnywhere() {
        XCTAssertEqual(projects("rocket"), ["Rocket"])
        XCTAssertEqual(projects("LAUNCH"), ["Rocket"], "kök başlığı")
        XCTAssertEqual(projects("feat/inv"), ["Rocket"], "dal")
        XCTAssertEqual(projects("release notes"), ["Rocket"], "ajan başlığı")
        XCTAssertEqual(projects("main"), ["Tools"], "kökün varsayılan başlığı `rootTitle` varken aranmaz")
        XCTAssertEqual(projects("nothing"), [])
        XCTAssertEqual(filtered("rocket").projects.first, RemoteSample.buildSnapshot.projects.first, "proje bütünüyle kalır")
        XCTAssertEqual(filtered("rocket").sessions, RemoteSample.buildSnapshot.sessions)
    }

    func testSearchCoversTheOtherGroup() {
        XCTAssertEqual(filtered("desktop").others.map(\.label), ["~/Desktop"])
        XCTAssertEqual(filtered("shell").others.map(\.label), ["~/Desktop"], "başlıksız terminalin adı")
        XCTAssertEqual(filtered("rocket").others, [])
    }

    func testAHubNameMatchKeepsItsWholeTree() {
        XCTAssertEqual(filtered("build"), RemoteSample.buildSnapshot)
        XCTAssertEqual(filtered("  "), RemoteSample.buildSnapshot)
        XCTAssertFalse(RemoteTreeSearch("  ").isActive)
    }

    func testHubInclusion() {
        let search = RemoteTreeSearch("tools")
        XCTAssertTrue(search.includes(RemoteSample.build, snapshot: RemoteSample.buildSnapshot))
        XCTAssertFalse(search.includes(RemoteSample.studio, snapshot: RemoteSample.studioSnapshot))
        XCTAssertFalse(search.includes(RemoteSample.office, snapshot: nil))
        XCTAssertTrue(RemoteTreeSearch("OFFICE").includes(RemoteSample.office, snapshot: nil))
        XCTAssertTrue(RemoteTreeSearch("").includes(RemoteSample.office, snapshot: nil))
    }

    private func filtered(_ text: String) -> RemoteHubSnapshot {
        RemoteTreeSearch(text).filtered(RemoteSample.buildSnapshot, of: RemoteSample.build)
    }

    private func projects(_ text: String) -> [String] { filtered(text).projects.map(\.name) }

    // MARK: - Route

    func testDirectoryStatusSpeaksOnlyWhenSomethingIsWrong() {
        XCTAssertNil(RemoteDirectoryStatus(hasServer: false, state: .disconnected, issue: nil))
        XCTAssertNil(RemoteDirectoryStatus(hasServer: true, state: .connected, issue: nil))
        XCTAssertEqual(RemoteDirectoryStatus(hasServer: true, state: .connecting, issue: nil)?.isBusy, true)
        XCTAssertEqual(RemoteDirectoryStatus(hasServer: true, state: .disconnected, issue: nil)?.isBusy, false)
        // Allowlist reddinde bağlantı denemeyi sürdürür (karar 147); söylenecek olan rettir.
        let refused = RemoteDirectoryStatus(hasServer: true, state: .connecting, issue: .networkNotAllowed)
        XCTAssertEqual(refused?.isRefused, true)
        XCTAssertEqual(refused?.isBusy, false)
        XCTAssertEqual(refused?.detail, RemoteServerIssue.networkNotAllowed.message)
    }

    func testEmptyTerminalPageSaysTheNextStep() {
        let connecting = RemoteDirectoryStatus(hasServer: true, state: .connecting, issue: nil)
        func text(_ hubs: [RemoteHubInfo], _ links: [String: RemoteHubLinkState] = [:], hasServer: Bool,
                  directory: RemoteDirectoryStatus? = nil) -> String {
            RemoteRouteView.emptyText(hubs: hubs, links: links, hasServer: hasServer, directory: directory)
        }
        XCTAssertTrue(text([], hasServer: false).contains("Connect to a server in This Mac"))
        XCTAssertEqual(text([], hasServer: true, directory: connecting), "Connecting to the relay…")
        XCTAssertTrue(text([], hasServer: true).contains("No other Mac"))
        XCTAssertTrue(text([online], hasServer: true).hasPrefix("Connect to a hub under Remote"))
        XCTAssertTrue(text([online], ["a": .connected], hasServer: true).hasPrefix("Pick a terminal under Remote"))
        XCTAssertTrue(text([online], ["gone": .connected], hasServer: true).hasPrefix("Connect to a hub"))
    }
}
