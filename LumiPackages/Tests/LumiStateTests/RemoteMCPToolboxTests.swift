import Testing
import Foundation
@testable import LumiState
import LumiKit

// Claude terminalinin remote araçları (karar 143, Faz 5).

@MainActor
private final class ScriptedController: RemoteControllerServicing {
    var directoryState: RemoteConnectionState = .connected
    var hubs: [RemoteHubInfo] = [
        RemoteHubInfo(id: "hub-build", name: "Build Mac", isOnline: true),
        RemoteHubInfo(id: "hub-office", name: "Office", isOnline: false),
    ]
    var links: [String: RemoteHubLinkState] = ["hub-build": .connected]
    var snapshots: [String: RemoteHubSnapshot] = [
        "hub-build": RemoteHubSnapshot(
            sessions: [
                RemoteSessionInfo(id: "aaaaaaaa-1111", title: "Fix build", repoName: "game", status: "working", provider: .claude),
                RemoteSessionInfo(id: "bbbbbbbb-2222", repoName: "game", status: "idle"),
            ],
            projects: [RemoteProjectNode(path: "/w/game", name: "Game", checkouts: [
                RemoteCheckoutNode(path: "/w/game", title: "main", kind: "original", branch: "main", agentIds: ["aaaaaaaa-1111", "bbbbbbbb-2222"]),
            ])]),
    ]
    var reading: RemoteTerminalReading = .screen("")
    var connectResult: RemoteHubLinkState = .connected
    private(set) var sent: [(String, String, Bool)] = []
    private(set) var started: [(String, RemoteSessionKind, String)] = []
    private(set) var inputs: [(String, Data)] = []
    private(set) var disconnected: [String] = []

    func setStatus(_ id: String, _ status: String, awaitingDecision: Bool = false) {
        guard let index = snapshots["hub-build"]?.sessions.firstIndex(where: { $0.id == id }) else { return }
        snapshots["hub-build"]?.sessions[index].status = status
        snapshots["hub-build"]?.sessions[index].awaitingDecision = awaitingDecision
    }

    func linkState(_ hubId: String) -> RemoteHubLinkState { links[hubId] ?? .disconnected }
    func snapshot(_ hubId: String) -> RemoteHubSnapshot? { snapshots[hubId] }
    func configure(endpoint: RelayEndpoint?, identity: RemoteControllerIdentity) {}
    func stop() {}
    func connect(hubId: String, password: String?, remember: Bool) async { links[hubId] = connectResult }
    func disconnect(hubId: String) {
        disconnected.append(hubId)
        links[hubId] = .disconnected
    }
    func hasRememberedPassword(hubId: String) async -> Bool { false }
    func terminalOutput(hubId: String, sessionId: String) -> AsyncStream<RemoteTerminalChunk> { AsyncStream { $0.finish() } }
    func sendInput(hubId: String, sessionId: String, data: Data) { inputs.append((sessionId, data)) }
    func startSession(hubId: String, checkoutPath: String, kind: RemoteSessionKind, prompt: String) async throws -> String? {
        started.append((checkoutPath, kind, prompt))
        return "cccccccc-3333"
    }
    func closeSession(hubId: String, sessionId: String) async throws {}
    func sendText(hubId: String, sessionId: String, text: String, submit: Bool) async throws { sent.append((sessionId, text, submit)) }
    func readTerminal(hubId: String, sessionId: String) async throws -> RemoteTerminalReading { reading }
    func readScreen(hubId: String, sessionId: String) async throws -> String { "" }
    func chatEvents(hubId: String, sessionId: String, afterId: String?) -> AsyncStream<RemoteChatEvent> { AsyncStream { $0.finish() } }
    func sendChat(hubId: String, sessionId: String, text: String) {}
    func respondPrompt(hubId: String, sessionId: String, itemId: String, revision: Int, answer: RemotePromptAnswer) {}
    func addDirectHub(address: DirectHubAddress, name: String) async -> RemoteHubInfo {
        let hub = RemoteHubInfo(id: "lan-1", name: name.isEmpty ? "Build Mac" : name, isOnline: true,
                                address: address.description, fingerprint: "AAAA-BBBB")
        hubs.append(hub)
        return hub
    }
    func events() -> AsyncStream<RemoteControllerEvent> { AsyncStream { $0.finish() } }
}

@MainActor
struct RemoteMCPToolboxTests {
    /// Karar 216: yerel ağdaki hub adresle eklenir; aynı adlı iki yoldan bağlı olan seçilir.
    @Test func hubsAreAddedByAddressAndTheKeyIsReported() async throws {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        let bad = await call(toolbox, RemoteMCPTools.addHub, ["address": "not an address"])
        #expect(bad.isError)
        let added = await call(toolbox, RemoteMCPTools.addHub, ["address": "192.168.1.20"])
        #expect(!added.isError && added.text.contains("lan-1") && added.text.contains("AAAA-BBBB"))
        #expect(await call(toolbox, RemoteMCPTools.listHubs).text.contains("192.168.1.20:47600"))
        #expect(try toolbox.resolveHub(["hub": "build mac"]).id == "hub-build")

        controller.connectResult = .rejected(reason: "confirm_key")
        let first = await call(toolbox, RemoteMCPTools.connectHub, ["hub": "lan-1", "password": "pw"])
        #expect(first.isError && first.text.contains("AAAA-BBBB"))
    }

    private func call(_ toolbox: RemoteMCPToolbox, _ name: String, _ args: [String: Any] = [:]) async -> MCPToolResult {
        await toolbox.call(name: name, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    @Test func listsHubsWithTheirConnection() async {
        let toolbox = RemoteMCPToolbox(controller: ScriptedController())
        let result = await call(toolbox, RemoteMCPTools.listHubs)
        #expect(!result.isError)
        #expect(result.text.contains("\"Build Mac\""))
        #expect(result.text.contains("\"connected\""))
        #expect(result.text.contains("\"not connected\""))
    }

    @Test func hubsResolveByNameCaseInsensitivelyOrById() async {
        let toolbox = RemoteMCPToolbox(controller: ScriptedController())
        #expect(!(await call(toolbox, RemoteMCPTools.listTerminals, ["hub": "build mac"])).isError)
        #expect(!(await call(toolbox, RemoteMCPTools.listTerminals, ["hub": "hub-build"])).isError)
        let unknown = await call(toolbox, RemoteMCPTools.listTerminals, ["hub": "Nope"])
        #expect(unknown.isError && unknown.text.contains("No hub named Nope"))
        let offline = await call(toolbox, RemoteMCPTools.listTerminals, ["hub": "Office"])
        #expect(offline.isError && offline.text.contains("remote_connect_hub"))
    }

    @Test func listTerminalsShowsCheckoutPathsAndStatuses() async {
        let toolbox = RemoteMCPToolbox(controller: ScriptedController())
        let result = await call(toolbox, RemoteMCPTools.listTerminals, ["hub": "Build Mac"])
        #expect(result.text.contains("\"path\" : \"/w/game\""))
        #expect(result.text.contains("\"status\" : \"running\""))
        #expect(result.text.contains("\"agent\" : \"shell\""))
    }

    @Test func connectAsksForThePasswordWhenNoneIsSaved() async {
        let controller = ScriptedController()
        controller.connectResult = .rejected(reason: "password_required")
        controller.hubs[1].isOnline = true
        let result = await call(RemoteMCPToolbox(controller: controller), RemoteMCPTools.connectHub, ["hub": "Office"])
        #expect(result.isError && result.text.hasPrefix("password required"))
    }

    @Test func readReturnsTheTranscriptOrTheScreenTail() async {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        controller.reading = .transcript([
            ChatMessage(id: "1", role: .user, blocks: [.text("Update the build", presentation: nil)], timestampMs: nil, turnId: nil),
            ChatMessage(id: "2", role: .assistant, blocks: [.text("Done.", presentation: nil)], timestampMs: nil, turnId: nil),
        ])
        let transcript = await call(toolbox, RemoteMCPTools.readTerminal, ["hub": "Build Mac", "terminal_id": "aaaaaaaa"])
        #expect(transcript.text.contains("Build Mac / game / Fix build — running"))
        #expect(transcript.text.contains("[assistant] Done."))

        controller.reading = .screen("line 1\nline 2\nline 3   \n\n\n")
        let screen = await call(toolbox, RemoteMCPTools.readTerminal, ["hub": "Build Mac", "terminal_id": "bbbbbbbb-2222", "limit": 2])
        #expect(screen.text.hasSuffix("Last screen lines:\nline 2\nline 3"))
    }

    @Test func terminalIdNeedsAUniquePrefixOfSixCharacters() async {
        let toolbox = RemoteMCPToolbox(controller: ScriptedController())
        let short = await call(toolbox, RemoteMCPTools.readTerminal, ["hub": "Build Mac", "terminal_id": "aaa"])
        #expect(short.isError && short.text.contains("at least 6"))
    }

    @Test func sendSubmitsByDefault() async {
        let controller = ScriptedController()
        controller.setStatus("aaaaaaaa-1111", "waiting-seen")
        let toolbox = RemoteMCPToolbox(controller: controller)
        _ = await call(toolbox, RemoteMCPTools.sendToTerminal, ["hub": "Build Mac", "terminal_id": "aaaaaaaa-1111", "text": "git pull"])
        _ = await call(toolbox, RemoteMCPTools.sendToTerminal, ["hub": "Build Mac", "terminal_id": "aaaaaaaa-1111", "text": "y", "submit": false])
        #expect(controller.sent.map(\.2) == [true, false])
        let empty = await call(toolbox, RemoteMCPTools.sendToTerminal, ["hub": "Build Mac", "terminal_id": "aaaaaaaa-1111", "text": ""])
        #expect(empty.isError)
    }

    /// Karar 221: çalışan ya da karar bekleyen ajana prompt yazılmaz; shell'e hep yazılır.
    @Test func sendRefusesABusyAgent() async {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        let args: [String: Any] = ["hub": "Build Mac", "terminal_id": "aaaaaaaa-1111", "text": "next"]
        let busy = await call(toolbox, RemoteMCPTools.sendToTerminal, args)
        #expect(busy.isError && busy.text.contains("still working") && busy.text.contains("Nothing was sent"))
        controller.setStatus("aaaaaaaa-1111", "working", awaitingDecision: true)
        let asking = await call(toolbox, RemoteMCPTools.sendToTerminal, args)
        #expect(asking.isError && asking.text.contains("remote_press_key"))
        #expect(controller.sent.isEmpty)

        controller.setStatus("aaaaaaaa-1111", "error")
        #expect(!(await call(toolbox, RemoteMCPTools.sendToTerminal, args)).isError)
        #expect(!(await call(toolbox, RemoteMCPTools.sendToTerminal, ["hub": "Build Mac", "terminal_id": "bbbbbbbb-2222", "text": "ls"])).isError)
        #expect(controller.sent.map(\.0) == ["aaaaaaaa-1111", "bbbbbbbb-2222"])
    }

    @Test func startOnlyAcceptsKnownCheckoutsAndModels() async {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        let started = await call(toolbox, RemoteMCPTools.startTerminal, [
            "hub": "Build Mac", "checkout_path": "/w/game", "prompt": "run the update", "model": "opus",
        ])
        #expect(started.text.contains("cccccccc-3333"))
        #expect(controller.started.first?.1 == .claude(model: .opus))
        #expect(controller.started.first?.2 == "run the update")

        let unknown = await call(toolbox, RemoteMCPTools.startTerminal, ["hub": "Build Mac", "checkout_path": "/etc"])
        #expect(unknown.isError && unknown.text.contains("not a checkout"))
        let badModel = await call(toolbox, RemoteMCPTools.startTerminal, ["hub": "Build Mac", "checkout_path": "/w/game", "model": "gpt"])
        #expect(badModel.isError)
        let shell = await call(toolbox, RemoteMCPTools.startTerminal, ["hub": "Build Mac", "checkout_path": "/w/game", "kind": "shell", "prompt": "ignored"])
        #expect(!shell.isError)
        #expect(controller.started.last?.1 == .shell && controller.started.last?.2 == "")
    }

    // Karar 155, Faz 4: tek tuş ve bağlantıyı kesme.

    @Test func pressKeySendsTheKeyBytesToTheTerminal() async {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        let esc = await call(toolbox, RemoteMCPTools.pressKey, ["hub": "Build Mac", "terminal_id": "aaaaaaaa", "key": "esc"])
        let two = await call(toolbox, RemoteMCPTools.pressKey, ["hub": "Build Mac", "terminal_id": "aaaaaaaa", "key": "2"])
        #expect(!esc.isError && !two.isError)
        #expect(controller.inputs.map(\.0) == ["aaaaaaaa-1111", "aaaaaaaa-1111"])
        #expect(controller.inputs.map(\.1) == [Data([0x1B]), Data("2".utf8)])
        let unknown = await call(toolbox, RemoteMCPTools.pressKey, ["hub": "Build Mac", "terminal_id": "aaaaaaaa", "key": "f5"])
        #expect(unknown.isError)
        let offline = await call(toolbox, RemoteMCPTools.pressKey, ["hub": "Office", "terminal_id": "aaaaaaaa", "key": "esc"])
        #expect(offline.isError)
        #expect(controller.inputs.count == 2)
    }

    @Test func disconnectDropsTheHubLinkOnce() async {
        let controller = ScriptedController()
        let toolbox = RemoteMCPToolbox(controller: controller)
        let done = await call(toolbox, RemoteMCPTools.disconnectHub, ["hub": "build mac"])
        #expect(!done.isError && done.text.contains("Disconnected from Build Mac"))
        let again = await call(toolbox, RemoteMCPTools.disconnectHub, ["hub": "Build Mac"])
        #expect(again.text.contains("Not connected"))
        #expect(controller.disconnected == ["hub-build"])
    }
}
