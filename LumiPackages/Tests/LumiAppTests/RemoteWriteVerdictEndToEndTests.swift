import Foundation
import LumiKit
import LumiRemote
@testable import LumiState
import LumiTestSupport
import XCTest

/// Karar 215 uyumluluğu, uçtan uca: gerçek hub servisi + gerçek controller servisi,
/// arada süreç içi relay. Hub'ın `write` hükmü controller'a MEVCUT telle ulaşır —
/// hub kodu ve tel değişmedi; controller artık cevabı dinliyor.
@MainActor
final class RemoteWriteVerdictEndToEndTests: XCTestCase {
    private var terminal: FakeTerminalService!
    private var screens: FakeTerminalScreens!
    private var hub: RemoteService!
    private var controller: RemoteControllerService!
    private var store: RemoteControllerStore!
    private var root: URL!
    private var hubID = ""
    private var id: TerminalID!

    override func setUp() async throws {
        hubID = "hub-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-write-verdict-\(UUID().uuidString)")
        let paths = LumiPaths(mode: .development, homeDirectory: root)
        try paths.ensureDirectoriesExist()
        let (url, token) = ("wss://test.invalid", "server-token-1234567890")
        try InProcessRelay.json([
            "enabled": false, "relayUrl": url, "token": "tok", "serverToken": token,
            "hubEnabled": true, "hubId": hubID, "hubName": "Build Mac",
        ]).write(to: paths.remoteFile)

        terminal = FakeTerminalService()
        id = try terminal.spawn(repoPath: "/repo", task: nil, command: "claude").id
        screens = FakeTerminalScreens()
        screens.styled[id] = ClaudeScreens.prompt("")

        let relay = InProcessRelay()
        let keychain = FakeKeychain()
        try await RemoteHubSecrets(keychain: keychain).setPassword("pw")
        hub = RemoteService(
            paths: paths, terminal: terminal, repos: FakeRepoService(),
            hubConnection: InProcessRelayConnection(relay: relay), hubSecrets: RemoteHubSecrets(keychain: keychain),
            chatSource: FakeChatTranscriptSource(events: []), config: FakeConfigService(),
            chatHost: RemoteChatHost.Services(
                screens: screens, transcripts: FakeTerminalChatSource(events: []), images: FakeTerminalChatImages()))
        await hub.start()
        controller = RemoteControllerService(keychain: FakeKeychain()) { InProcessRelayConnection(relay: relay) }
        store = RemoteControllerStore(service: controller)
        store.start()
        store.configure(
            endpoint: RelayEndpoint(url: url, token: token),
            identity: RemoteControllerIdentity(controllerId: "controller-0001", name: "Laptop", ownHubId: "own"))
        let store = self.store!, hubID = self.hubID
        await waitUntil(timeout: .seconds(5), "hub listelenmedi") { !store.hubs.isEmpty }
        await store.connect(hubId: hubID, password: "pw", remember: false)
        await waitUntil(timeout: .seconds(5), "bağlanmadı") { store.linkState(hubID) == .connected }
    }

    override func tearDown() async throws {
        store?.stop()
        hub?.stop()
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func write(_ text: String, expecting: TerminalScreenGuard) async throws -> RemoteChatReply {
        try await controller.chatRequest(
            hubId: hubID, sessionId: id.description, .write(text: text, expecting: expecting), timeout: .seconds(3))
    }

    private var written: [String] { terminal.writtenTexts.map(\.text) }

    /// Yeni controller × bugünkü hub: kabul de ret de controller'a döner.
    func testTheHubsVerdictReachesTheController() async throws {
        let accepted = try await write("x", expecting: .prompt)
        XCTAssertEqual(accepted, .done)
        XCTAssertEqual(written, ["x"])

        // Hub'da izin menüsü açıldı; controller'ın gördüğü ekran eski.
        screens.styled[id] = ClaudeScreens.permission()
        do {
            _ = try await write("\r", expecting: .prompt)
            XCTFail("hub yazımı reddetmeliydi")
        } catch {
            XCTAssertEqual(error as? RemoteControllerError, .failed(RemoteChatError.screenChanged))
        }
        XCTAssertEqual(written, ["x"], "menüye tek bayt yazılmadı")
    }

    /// Bugünkü controller × hub: cevabı beklemeyen eski yol (`chatWrite`) çalışmaya
    /// devam eder; beklenmeyen `command_result` bağlantıyı bozmaz.
    func testFireAndForgetWritesStillWorkAndLeaveTheLinkHealthy() async throws {
        try controller.chatWrite(hubId: hubID, sessionId: id.description, text: "\r", expecting: .menu("izin"))
        try controller.chatWrite(hubId: hubID, sessionId: id.description, text: "x", expecting: .prompt)
        let terminal = self.terminal!
        await waitUntil(timeout: .seconds(5), "yazım ulaşmadı") { !terminal.writtenTexts.isEmpty }
        XCTAssertEqual(written, ["x"])

        let accepted = try await write("y", expecting: .prompt)
        XCTAssertEqual(accepted, .done)
        XCTAssertEqual(written, ["x", "y"], "sıra korunur")
    }
}
