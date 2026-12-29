import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Uzak hub'ların kabuk intent'leri: Projects paneli ile Remote route'unun birlikte
/// değiştiği yer (`ShellContext+Remote`).
@MainActor
final class ShellRemoteIntentTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private var fake: FakeRemoteControllerService { fixture.remoteController }
    private let ref = RemoteSessionRef(hubId: "build", sessionId: "s1")

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
        fixture.openRepo()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > deadline { return XCTFail("koşul sağlanmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testOpeningASessionShowsTheRemoteRoute() {
        XCTAssertFalse(shell.isRemoteRouteActive)

        shell.openRemoteSession(ref)

        XCTAssertTrue(shell.isRemoteRouteActive)
        XCTAssertTrue(shell.isRemoteSessionShown(ref))
        XCTAssertFalse(shell.isRemoteSessionShown(RemoteSessionRef(hubId: "office", sessionId: "s1")))
    }

    /// Seçim durur ama terminal ekranda değildir: satır seçili görünmez.
    func testASelectedSessionIsShownOnlyOnTheTerminalPageOfTheRoute() {
        shell.openRemoteSession(ref)
        shell.remoteController.page = .thisMac
        XCTAssertFalse(shell.isRemoteSessionShown(ref))

        shell.openRemoteSession(ref)
        XCTAssertTrue(shell.isRemoteSessionShown(ref), "seçili oturuma yeniden tık terminale döner")

        shell.navigation.openTab("/r/alpha")
        XCTAssertFalse(shell.isRemoteSessionShown(ref))
        XCTAssertEqual(shell.remoteController.selectedSession, ref)
    }

    func testStartingASessionOpensIt() async {
        await shell.startRemoteSession(hubId: "build", checkoutPath: "/p", kind: .claude(model: .opus))

        XCTAssertEqual(fake.starts, [.init(hubId: "build", checkoutPath: "/p", kind: .claude(model: .opus))])
        XCTAssertTrue(shell.isRemoteSessionShown(RemoteSessionRef(hubId: "build", sessionId: "new-session")))
    }

    func testAFailedStartKeepsTheRouteAndSaysWhy() async {
        fake.startError = RemoteControllerError.timedOut

        await shell.startRemoteSession(hubId: "build", checkoutPath: "/p", kind: .shell)

        XCTAssertEqual(shell.activeRepoPath, "/r/alpha")
        XCTAssertNil(shell.remoteController.selectedSession)
        XCTAssertEqual(shell.toasts.toasts.map(\.title), ["Remote"], "listede olmayan hub'ın adı bilinmez")
        XCTAssertEqual(shell.toasts.toasts.map(\.message), ["The hub did not answer in time."])
    }

    func testRemovingAHubForgetsItsCollapseState() async throws {
        shell.layout.setRemoteHubCollapsed("lan-1", true)
        shell.layout.toggleRemoteProjectCollapsed(hubId: "lan-1", path: "/p")
        shell.layout.toggleRemoteProjectCollapsed(hubId: "build", path: "/p")
        shell.remoteController.select(RemoteSessionRef(hubId: "lan-1", sessionId: "s1"))

        shell.removeRemoteHub("lan-1")
        let layout = shell.layout
        try await waitUntil { !layout.isRemoteHubCollapsed("lan-1") }

        XCTAssertEqual(fake.removedHubs, ["lan-1"])
        XCTAssertNil(shell.remoteController.selectedSession)
        XCTAssertFalse(layout.isRemoteProjectCollapsed(hubId: "lan-1", path: "/p"))
        XCTAssertTrue(layout.isRemoteProjectCollapsed(hubId: "build", path: "/p"))
    }

    /// Fixture'ın `emit`'i canlı store'a yansır.
    func testHubEventsReachTheStore() async throws {
        fake.emit(.hubsChanged([RemoteHubInfo(id: "build", name: "Build Mac", isOnline: true)]))
        fake.emitConnected("build", RemoteHubSnapshot(sessions: [RemoteSessionInfo(id: "s1", repoName: "lumi", status: "idle")]))
        let store = shell.remoteController
        try await waitUntil { store.snapshots["build"] != nil }
        XCTAssertEqual(store.hub("build")?.name, "Build Mac")
        XCTAssertTrue(store.linkState("build").isConnected)
    }
}
