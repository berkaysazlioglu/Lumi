import AppKit
import LumiKit
import LumiState
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiUI

/// İsteğe bağlı görsel kontrol: `LUMI_REMOTE_SHOTS=<dizin>` verilirse Projects ▸ `Remote`
/// ve Remote route'unun sayfaları PNG olarak yazılır.
@MainActor
final class RemoteRenderingTests: XCTestCase {
    private static let project = Repo(name: "Lumi", path: "/Projects/lumi", isGitRepo: true, source: .standalone)

    private var directory: URL!
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private var fake: FakeRemoteControllerService { fixture.remoteController }

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["LUMI_REMOTE_SHOTS"] else {
            throw XCTSkip("Set LUMI_REMOTE_SHOTS=<directory> to export the remote views")
        }
        directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let repos = FakeRepoService()
        await repos.setRepos([Self.project])
        fixture = await ShellContextFixture.make(repo: repos)
        await shell.repos.reload()
        shell.workspaces.updateSidebarProjects([Self.project.path])
        let local = try await fixture.spawnTerminal(named: "Local agent", in: Self.project.path)
        fixture.terminalService.emit(.providerChanged(local.id, .claude))
        _ = try await fixture.spawnTerminal(named: "zsh", in: NSHomeDirectory())
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    func testRenderProjectsPanel() async throws {
        fake.emit(.hubsChanged([RemoteSample.build, RemoteSample.studio, RemoteSample.office]))
        fake.emitConnected("build", RemoteSample.buildSnapshot)
        fake.emitConnected("lan-studio", RemoteSample.studioSnapshot)
        fake.emit(.linkChanged(hubId: "lan-studio", .waitingForHub))
        shell.openRemoteSession(RemoteSessionRef(hubId: "build", sessionId: "s1"))
        try await shot("panel", size: NSSize(width: 300, height: 860)) { ProjectsPanel() }

        shell.layout.toggleRemoteAgentListCollapsed(hubId: "build", path: "/p/rocket")
        shell.layout.toggleRemoteProjectCollapsed(hubId: "build", path: "/p/tools")
        try await shot("panel-collapsed-list", size: NSSize(width: 240, height: 860)) { ProjectsPanel() }

        Theme.uiScale = 1.5
        defer { Theme.uiScale = 1 }
        try await shot("panel-zoom-150", size: NSSize(width: 420, height: 1000)) { ProjectsPanel() }
    }

    func testRenderHubStates() async throws {
        let states: [(RemoteHubInfo, RemoteHubLinkState)] = [
            (RemoteSample.build, .connected), (RemoteSample.build, .disconnected), (RemoteSample.build, .connecting),
            (RemoteSample.build, .rejected(reason: "wrong_password")), (RemoteSample.office, .waitingForHub),
            (RemoteSample.office, .disconnected), (RemoteSample.studio, .disconnected),
            (RemoteHubInfo(id: "x", name: "Berkay's MacBook Pro 16-inch", isOnline: true, address: "10.0.0.2:47600"), .connected),
        ]
        try await shot("hub-states", size: NSSize(width: 276, height: 260)) {
            VStack(spacing: 0) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, state in
                    RemoteHubHeader(
                        name: state.0.name, isDirect: state.0.isDirect, status: RemoteHubStatus(hub: state.0, link: state.1),
                        isCollapsed: state.1.isConnected ? false : nil, help: "",
                        action: RemoteHubActivation.resolve(hub: state.0, link: state.1).map { _ in {} }, showMenu: {})
                }
            }
        }
    }

    func testRenderForms() async throws {
        let hub = RemoteSample.studio
        try await shot("forms", size: NSSize(width: 320, height: 760)) {
            VStack(spacing: 12) {
                RemoteHubPasswordForm(hub: RemoteSample.build, link: .disconnected, remember: .constant(true),
                                      connect: { _ in }, cancel: {})
                RemoteHubPasswordForm(hub: hub, link: .rejected(reason: "confirm_key"), remember: .constant(false),
                                      connect: { _ in }, cancel: {})
                RemoteHubRenameForm(hub: hub, save: { _ in }, cancel: {})
                RemoteAddHubForm(close: {})
            }
            .background(Theme.bgDeep)
        }
    }

    /// Gerçek popover pencereleri: menü, menüden forma yerinde geçiş, açıkken gelen ret.
    func testRenderPopovers() async throws {
        let stage = RemoteSidebarStage(shell: shell, size: NSSize(width: 300, height: 300)) {
            RemoteHubGroup(hub: RemoteSample.studio, search: RemoteTreeSearch(""))
        }
        defer { stage.close() }
        await stage.settle(.milliseconds(300))
        func popoverShot(_ name: String) async throws {
            await stage.settle(.milliseconds(500))
            let window = try XCTUnwrap(stage.popover)
            try RemoteSidebarStage.write(try XCTUnwrap(window.contentView), to: directory.appendingPathComponent("\(name).png"))
        }
        try stage.click(x: 60, y: SidebarHeaderMetrics.rowHeight / 2, secondary: true)
        try await popoverShot("popover-menu")
        try stage.clickMenuRow(0)
        try await popoverShot("popover-password")
        try stage.enter("hunter2")
        fake.emit(.linkChanged(hubId: "lan-studio", .connecting))
        try await popoverShot("popover-connecting")
        fake.emit(.linkChanged(hubId: "lan-studio", .rejected(reason: "confirm_key")))
        try await popoverShot("popover-confirm-key")
    }

    func testRenderRoutePages() async throws {
        let size = NSSize(width: 900, height: 760)
        let server = RemoteStore(service: FakeRemoteService(config: RemoteConfig(
            enabled: true, relayUrl: "wss://relay.example.com", token: "phone", serverToken: "server", hubId: "me", hubName: "This")))
        let controller = shell.remoteController
        func route(_ remote: RemoteStore) -> RemoteRouteView {
            RemoteRouteView(remote: remote, controller: controller, mirrors: StubRemoteMirrors())
        }
        controller.page = .terminal
        try await shot("route-terminal-no-server", size: size) { route(shell.remote) }
        fake.emit(.directoryStateChanged(.connecting))
        try await shot("route-terminal-connecting", size: size) { route(server) }
        fake.emit(.hubsChanged([RemoteSample.build]))
        fake.emitConnected("build", RemoteSample.buildSnapshot)
        try await shot("route-terminal-empty", size: size) { route(server) }
        controller.select(RemoteSessionRef(hubId: "build", sessionId: "s4"))
        try await shot("route-terminal-session", size: size) { route(server) }
        for (page, name) in [(RemotePage.thisMac, "route-this-mac"), (.mobile, "route-mobile")] {
            controller.page = page
            try await shot(name, size: size) { route(server) }
        }
        try await shot("route-narrow", size: NSSize(width: 360, height: 500)) { route(server) }
    }

    private func shot(_ name: String, size: NSSize, @ViewBuilder _ content: () -> some View) async throws {
        let stage = RemoteSidebarStage(shell: shell, size: size, content: content)
        defer { stage.close() }
        await stage.settle(.milliseconds(500))
        try RemoteSidebarStage.write(stage.host, to: directory.appendingPathComponent("\(name).png"))
    }
}

/// İçeriği boş ayna.
@MainActor
final class StubRemoteMirrors: RemoteTerminalMirrorMaking {
    func makeMirror() -> any RemoteTerminalMirroring { Mirror() }

    private final class Mirror: RemoteTerminalMirroring {
        let view = NSView()
        var onInput: ((Data) -> Void)?
        var onPasteImage: ((Data) -> Void)?
        var onGridRequest: ((TerminalGrid) -> Void)?
        var screen: TerminalScreen { TerminalScreen(rows: [], cursor: nil) }
        func apply(_ chunk: RemoteTerminalChunk) {}
        func focus() {}
        func setFont(_ font: NSFont) {}
    }
}
