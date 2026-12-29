import Foundation
import LumiKit
import LumiRemote
@testable import LumiState
import LumiTestSupport
import XCTest

/// Karar 221, uçtan uca: MCP aracı → controller servisi → süreç içi relay → gerçek hub
/// servisi. Hub'ın yayınladığı durum ve döktüğü ekran bugünkü teldedir.
@MainActor
final class RemoteWaitToolEndToEndTests: XCTestCase {
    private struct NoWait: KeystrokeScheduling {
        func sleep(_ duration: Duration) async throws {}
    }

    private var terminal: FakeTerminalService!
    private var hub: RemoteService!
    private var controller: RemoteControllerService!
    private var toolbox: RemoteMCPToolbox!
    private var root: URL!
    private var hubID = ""
    private var id: TerminalID!

    override func setUp() async throws {
        hubID = "hub-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-wait-tool-\(UUID().uuidString)")
        let paths = LumiPaths(mode: .development, homeDirectory: root)
        try paths.ensureDirectoriesExist()
        let (url, token) = ("wss://test.invalid", "server-token-1234567890")
        try InProcessRelay.json([
            "enabled": false, "relayUrl": url, "token": "tok", "serverToken": token,
            "hubEnabled": true, "hubId": hubID, "hubName": "Build Mac",
        ]).write(to: paths.remoteFile)
        terminal = FakeTerminalService()
        id = try terminal.spawn(repoPath: "/repo", task: nil, command: "claude").id
        setStatus(.waitingSeen)

        let relay = InProcessRelay()
        let keychain = FakeKeychain()
        try await RemoteHubSecrets(keychain: keychain).setPassword("pw")
        hub = RemoteService(
            paths: paths, terminal: terminal, repos: FakeRepoService(),
            hubConnection: InProcessRelayConnection(relay: relay), hubSecrets: RemoteHubSecrets(keychain: keychain),
            chatSource: FakeChatTranscriptSource(events: [.snapshot([
                ChatMessage(id: "m1", role: .assistant, blocks: [.text("It builds.", presentation: nil)], timestampMs: nil, turnId: nil),
            ])]), config: FakeConfigService())
        await hub.start()
        controller = RemoteControllerService(keychain: FakeKeychain(), scheduler: NoWait()) { InProcessRelayConnection(relay: relay) }
        controller.configure(
            endpoint: RelayEndpoint(url: url, token: token),
            identity: RemoteControllerIdentity(controllerId: "controller-0001", name: "Laptop", ownHubId: "own"))
        // Oturma payları (1,5 sn) testte onda birine iner.
        let origin = ContinuousClock.now
        toolbox = RemoteMCPToolbox(controller: controller, now: { origin + (ContinuousClock.now - origin) * 10 },
                                   sleep: { _ in try? await Task.sleep(for: .milliseconds(10)) })
        let controller = self.controller!
        await waitUntil(timeout: .seconds(5), "hub listelenmedi") { !controller.hubs.isEmpty }
        let connected = await call(RemoteMCPTools.connectHub, ["password": "pw"], terminal: false)
        XCTAssertFalse(connected.isError, connected.text)
    }

    override func tearDown() async throws {
        controller?.stop()
        hub?.stop()
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func setStatus(_ status: TerminalStatus) {
        guard var meta = terminal.terminals.first(where: { $0.id == id }) else { return XCTFail("terminal yok") }
        meta.status = status
        meta.statusChangedAt = Date()
        terminal.replaceSpawnedMeta(meta)
        terminal.emit(.statusChanged(id, status))
    }

    private func call(_ name: String, _ extra: [String: Any] = [:], terminal: Bool = true) async -> MCPToolResult {
        var args: [String: Any] = ["hub": "build mac"]
        if terminal { args["terminal_id"] = id.description }
        let data = try! JSONSerialization.data(withJSONObject: args.merging(extra) { $1 })
        return await toolbox.call(name: name, arguments: data)
    }

    func testAPromptIsSentWaitedAnsweredAndFinished() async throws {
        let sent = await call(RemoteMCPTools.sendToTerminal, ["text": "make it build"])
        XCTAssertFalse(sent.isError, sent.text)
        XCTAssertEqual(terminal.inputs.map(\.data), [Data("\u{1B}[200~make it build\u{1B}[201~".utf8)])
        XCTAssertEqual(terminal.writtenTexts.map(\.text), ["\r"], "Enter ayrı yazılır")

        // Tur başlar, izin ister. Hub'ın emülatörü atlanan hücreyi NUL döker.
        let asking = Task { await self.call(RemoteMCPTools.waitForTerminal) }
        try await Task.sleep(for: .milliseconds(100))
        setStatus(.working)
        terminal.scrollbacks[id] = "Do\u{0}you\u{0}want\u{0}to\u{0}proceed?\n❯\u{0}1.\u{0}Yes\n\u{0}\u{0}2.\u{0}No\n"
        terminal.emit(.awaitingDecisionChanged(id, true))
        let question = await asking.value
        XCTAssertTrue(question.text.contains("❯ 1. Yes"), question.text)

        let busy = await call(RemoteMCPTools.sendToTerminal, ["text": "another"])
        XCTAssertTrue(busy.isError, "izin menüsüne metin yazılmaz")

        // Cevaplandı; bayrak izin verilen araç bitene kadar düşmez.
        _ = await call(RemoteMCPTools.pressKey, ["key": "1"])
        let inputs = { self.terminal.inputs.map(\.data) }
        await waitUntil(timeout: .seconds(2), "tuş gitmedi") { inputs().last == Data("1".utf8) }
        XCTAssertEqual(terminal.inputs.count, 2)
        terminal.scrollbacks[id] = "⏺\u{0}Bash(make)\n  ⎿\u{0}Running…\n"
        var isWaiting = true
        let finishing = Task {
            defer { isWaiting = false }
            return await self.call(RemoteMCPTools.waitForTerminal)
        }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(isWaiting, "cevaplanmış karar yeniden sorulmaz")

        terminal.emit(.awaitingDecisionChanged(id, false))
        setStatus(.waitingUnseen)
        let finished = await finishing.value
        XCTAssertTrue(finished.text.contains("— done") && finished.text.contains("[assistant] It builds."), finished.text)
    }
}
