import AppKit
import LumiKit
import LumiRemote
@testable import LumiState
import LumiTerminal
import LumiTestSupport
@testable import LumiUI
import SwiftUI
import XCTest

/// Karar 215 uçtan uca: gerçek hub servisi + gerçek controller servisi, arada relay;
/// hub'da gerçek PTY ve emülatörde koşan sahte ajan. Controller tarafında yerel chat'in
/// kendi store'u sürülür.
@MainActor
final class RemoteFullChatTests: XCTestCase {
    private var manager: TerminalSessionManager!
    private var stub: ChatAgentStub!
    private var id: TerminalID!
    private var hub: RemoteService!
    private var controller: RemoteControllerService!
    private var store: RemoteControllerStore!
    private var relay: InProcessRelay!
    private var hooks: EventBroadcaster<AgentHookEvent>!
    private var root: URL!
    private var window: NSWindow!
    private var hubID = ""

    override func tearDown() async throws {
        store?.stop()
        hub?.stop()
        stub?.remove()
        manager?.killAll()
        manager?.shutdown()
        if let root { try? FileManager.default.removeItem(at: root) }
        window = nil
    }

    /// `LUMI_TEST_RELAY=ws://127.0.0.1:<port>|<token>`: aynı testler gerçek relay sunucusuyla koşar.
    private static let liveRelay: (url: String, token: String)? = ProcessInfo.processInfo.environment["LUMI_TEST_RELAY"].map {
        let parts = $0.split(separator: "|").map(String.init)
        return (parts[0], parts[1])
    }

    private static let lanPort = Int.random(in: 49_200...60_000)

    private var ref: RemoteSessionRef { RemoteSessionRef(hubId: hubID, sessionId: id.description) }
    private var full: RemoteHubChat { store.fullChat(ref)!.hub }

    private func start(
        _ provider: AgentProvider, source: any TerminalChatTranscriptSourcing = FakeTerminalChatSource(events: []),
        images: FakeTerminalChatImages = FakeTerminalChatImages(), latency: Duration = .zero, overLAN: Bool = false
    ) async throws {
        hubID = "hub-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-full-chat-\(UUID().uuidString)")
        let paths = LumiPaths(mode: .development, homeDirectory: root)
        try paths.ensureDirectoriesExist()
        let (url, token) = (Self.liveRelay?.url ?? "wss://test.invalid", Self.liveRelay?.token ?? "server-token-1234567890")
        try InProcessRelay.json([
            "enabled": false, "relayUrl": url, "token": "tok", "serverToken": token,
            "hubEnabled": !overLAN, "hubId": hubID, "hubName": "Build Mac",
            "directEnabled": overLAN, "directPort": Self.lanPort,
        ]).write(to: paths.remoteFile)

        stub = try ChatAgentStub(provider: provider, mode: .composer)
        manager = TerminalSessionManager(eventMonitor: nil)
        id = try manager.spawn(repoPath: stub.directory.path, task: nil, command: stub.command).id
        attach()
        let stub = self.stub!, manager = self.manager!, id = self.id!
        await waitUntil(timeout: .seconds(20), "ajan başlamadı") { stub.pid != nil }
        await waitUntil(timeout: .seconds(20), "kutu çizilmedi") {
            TerminalScreenGuard.read(manager.viewRegistry.screen(id), provider: provider) == .prompt
        }

        relay = InProcessRelay()
        hooks = EventBroadcaster()
        let keychain = FakeKeychain(), hooks = self.hooks!, relay = self.relay!
        try await RemoteHubSecrets(keychain: keychain).setPassword("pw")
        hub = RemoteService(
            paths: paths, terminal: StubbedAgentTerminals(manager, provider: provider), repos: FakeRepoService(),
            hubConnection: Self.liveRelay == nil ? InProcessRelayConnection(relay: relay, latency: latency) : nil,
            hubSecrets: RemoteHubSecrets(keychain: keychain), chatSource: FakeChatTranscriptSource(events: []),
            hookEvents: { hooks.stream() }, config: FakeConfigService(),
            chatHost: RemoteChatHost.Services(screens: manager.viewRegistry, transcripts: source, images: images))
        await hub.start()
        controller = Self.liveRelay != nil ? RemoteControllerService(keychain: FakeKeychain())
            : RemoteControllerService(keychain: FakeKeychain()) { InProcessRelayConnection(relay: relay, latency: latency) }
        store = RemoteControllerStore(service: controller, chat: RemoteChatEnvironment(
            service: controller, mirrors: RemoteTerminalMirrorFactory(), images: images,
            toasts: ToastStore(autoDismissAfter: 60), cacheDirectory: root.appendingPathComponent("images")))
        store.start()
        store.configure(
            endpoint: RelayEndpoint(url: url, token: token),
            identity: RemoteControllerIdentity(controllerId: "controller-0001", name: "Laptop", ownHubId: "own"))
        let store = self.store!
        if overLAN {
            let hub = self.hub!
            await waitUntil(timeout: .seconds(5), "dinleyici açılmadı: \(hub.directStatus)") { hub.directStatus.isListening }
            hubID = await controller.addDirectHub(address: DirectHubAddress(host: "127.0.0.1", port: UInt16(Self.lanPort)), name: "").id
        }
        await waitUntil(timeout: .seconds(5), "hub listelenmedi") { !store.hubs.isEmpty }
        let ref = self.ref
        await store.connect(hubId: ref.hubId, password: "pw", remember: false)
        await waitUntil(timeout: .seconds(5), "tam chat gelmedi") { store.fullChat(ref) != nil }
        store.select(ref)
        full.show(id)
        let chat = full.chat
        await waitUntil(timeout: .seconds(5), "uzak ekran gelmedi") { chat.promptLine(id) == .empty }
    }

    private func attach() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView?.addSubview(container)
        manager.viewRegistry.attachView(for: id, into: container)
        container.subviews.first?.setFrameSize(container.bounds.size)
    }

    private func record(_ id: String, _ text: String, role: TerminalTranscriptRecord.Role = .assistant) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: Date(timeIntervalSince1970: 1), parts: [.text(text)])
    }

    // MARK: - Testler

    func testRemoteTerminalOpensInChatAndTogglingWritesNothing() async throws {
        for provider in AgentProvider.allCases {
            try await start(provider)
            XCTAssertEqual(store.viewMode(ref), .chat)
            let resizes = stub.resizeCount
            for _ in 0..<20 { store.setViewMode(store.viewMode(ref) == .chat ? .terminal : .chat, for: ref) }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(stub.input, Data(), "\(provider)")
            XCTAssertEqual(stub.resizeCount, resizes, "\(provider)")
            try await tearDown()
        }
    }

    /// Hub'da elle başlatılan claude (kimliği hook'tan öğrenilen): model ve effort
    /// yerel chat'teki gibi seçilir. Buradaki ajan `claude` komutuyla açılmaz.
    func testModelCanBeChosenForAClaudeStartedByHandOnTheHub() async throws {
        try await start(.claude)
        let meta = try XCTUnwrap(full.terminals.meta(for: id))
        XCTAssertFalse(meta.launchedClaudeDirectly)
        let state = try XCTUnwrap(full.chat.modelState(for: id), "model seçici çizilmez")
        XCTAssertTrue(state.isEnabled)
    }

    /// Mesaj, uzak bir ağın gecikmesiyle de tek parça ve bir kez gider.
    func testMessageReachesTheHubsAgentOnce() async throws {
        for (provider, latency) in [(AgentProvider.claude, Duration.zero), (.codex, .milliseconds(120))] {
            try await start(provider, latency: latency)
            let chat = full.chat, stub = self.stub!
            chat.composer(for: id).draft = "ilk satır\nikinci"
            await chat.send(id)
            await waitUntil(timeout: .seconds(8), "mesaj ulaşmadı") { !stub.submitted.isEmpty }
            XCTAssertEqual(stub.submitted, [#"ilk satır\nikinci"#])
            XCTAssertNil(chat.composer(for: id).notice)
            XCTAssertEqual(chat.composer(for: id).draft, "")
            try await tearDown()
        }
    }

    /// Aynı chat, sunucusuz yerel ağ bağlantısında (karar 216): gerçek şifreli soket.
    func testFullChatWorksOverADirectConnection() async throws {
        let long = String(repeating: "yerel ağ ", count: 200_000)
        try await start(.claude, source: FakeTerminalChatSource(events: [.snapshot([record("a1", long)])]), overLAN: true)
        let chat = full.chat, stub = self.stub!, id = self.id!
        await chat.follow(id, try XCTUnwrap(full.terminals.meta(for: id)?.chatTranscript))
        XCTAssertEqual(chat.session(for: id)?.rawEntries.first?.text.count ?? 0, long.trimmingCharacters(in: .whitespaces).count, accuracy: 1)
        chat.composer(for: id).draft = "yerel ağdan selam"
        await chat.send(id)
        await waitUntil(timeout: .seconds(8), "mesaj ulaşmadı") { !stub.submitted.isEmpty }
        XCTAssertEqual(stub.submitted, ["yerel ağdan selam"])
    }

    /// Hub'ın ekranı controller'ın gördüğünden farklıysa tek bayt yazılmaz.
    func testHubRefusesAWriteAimedAtAnotherScreen() async throws {
        try await start(.claude)
        try controller.chatWrite(hubId: ref.hubId, sessionId: ref.sessionId, text: "\r", expecting: .menu("izin"))
        try controller.chatWrite(hubId: ref.hubId, sessionId: ref.sessionId, text: "1", expecting: .unknown)
        try controller.chatWrite(hubId: ref.hubId, sessionId: ref.sessionId, text: "x", expecting: .prompt)
        let stub = self.stub!
        await waitUntil(timeout: .seconds(5)) { !stub.input.isEmpty }
        XCTAssertEqual(stub.input, Data("x".utf8))
    }

    func testTranscriptArrivesAndResumesAfterTheConnectionDrops() async throws {
        try XCTSkipIf(Self.liveRelay != nil, "kopma süreç içi relay'de üretilir")
        let cursor = TerminalChatTranscriptCursor(offset: 42, lineIndex: 3)
        let source = FakeResumableTerminalChatSource(scripts: [
            [.init(event: .snapshot([record("u1", "soru", role: .user), record("a1", "cevap")]), cursor: cursor)],
            [.init(event: .append([record("a2", "devamı")]), cursor: cursor)],
        ])
        try await start(.claude, source: source)
        let chat = full.chat, id = self.id!
        let reference = try XCTUnwrap(full.terminals.meta(for: id).flatMap(chat.transcript(for:)))
        await chat.follow(id, reference)
        XCTAssertEqual(chat.session(for: id)?.rawEntries.map(\.text), ["soru", "cevap"])

        await relay.dropControllers()
        let store = self.store!, ref = self.ref
        await waitUntil { store.linkState(ref.hubId) != .connected }
        await waitUntil(timeout: .seconds(5), "yeniden bağlanmadı") { store.linkState(ref.hubId) == .connected }
        XCTAssertEqual(chat.session(for: id)?.rawEntries.count, 2, "kopunca satırlar silinmez")
        await chat.follow(id, reference)
        XCTAssertEqual(source.requests.map(\.cursor), [nil, cursor], "hub kalınan yerden okur")
        XCTAssertTrue(chat.session(for: id)?.rawEntries.map(\.text).joined().contains("devamı") == true)
    }

    /// Büyük sohbet relay'in 1 MB sınırının altında parçalanır.
    func testLargeTranscriptIsSplitIntoSmallFrames() async throws {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<300).map { index in
            record("a\(index)", (0..<1_200).map { _ in String(UInt64.random(in: 0 ... .max, using: &generator), radix: 36) }.joined())
        }
        try await start(.claude, source: FakeTerminalChatSource(events: [.snapshot(noise)]))
        let chat = full.chat, id = self.id!
        await chat.follow(id, try XCTUnwrap(full.terminals.meta(for: id)?.chatTranscript))
        XCTAssertEqual(chat.session(for: id)?.rawEntries.map(\.text).joined(), noise.map { record in
            if case .text(let text) = record.parts[0] { text } else { "" }
        }.joined())
        guard Self.liveRelay == nil else { return }
        let largest = await relay.largestFrame, dropped = await relay.droppedTypes
        XCTAssertLessThan(largest, 1_000_000)
        XCTAssertGreaterThan(largest, 500_000, "test gerçekten parçalamayı denesin")
        XCTAssertEqual(dropped, [], "relay'in tanımadığı frame gönderildi")
    }

    /// Controller sonradan bağlansa da bekleyen izin kartını görür; hub'ın çıkarsadığı kesme de gelir.
    func testPendingDecisionIsReplayed() async throws {
        try await start(.claude)
        full.show(nil)
        hooks.send(AgentHookEvent(provider: .claude, terminalID: id, kind: .userPromptSubmit))
        hooks.send(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .permissionRequest, toolName: "Bash",
            toolInput: #"{"command":"rm -rf build"}"#, toolUseID: "t1"))
        try await Task.sleep(for: .milliseconds(100))
        full.show(id)
        let composer = full.chat.composer(for: id)
        await waitUntil(timeout: .seconds(5), "karar tekrarlanmadı") { composer.pendingDecisions.count == 1 }
        XCTAssertEqual(composer.pendingDecisions.first?.content, TerminalChatDecision.from(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .permissionRequest, toolName: "Bash",
            toolInput: #"{"command":"rm -rf build"}"#, toolUseID: "t1"))?.content)
    }

    /// Ek hub'a kopyalanır ve ajana hub'daki yolu yazılır; bu Mac'in yolu gitmez.
    func testAttachmentIsCopiedToTheHub() async throws {
        try await start(.claude)
        let local = root.appendingPathComponent("notes.txt")
        let content = Data((0..<1_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try content.write(to: local)
        let chat = full.chat, composer = chat.composer(for: id)
        chat.addAttachments(paths: [local.path], to: id)
        await waitUntil(timeout: .seconds(10), "ek taşınmadı: \(composer.notice ?? "")") { composer.attachments.count == 1 }
        let remote = try XCTUnwrap(composer.attachments.first?.path)
        XCTAssertNotEqual(remote, local.path)
        XCTAssertEqual((remote as NSString).lastPathComponent, "notes.txt")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: remote)), content)
        composer.draft = "oku"
        await chat.send(id)
        let stub = self.stub!
        await waitUntil(timeout: .seconds(8)) { !stub.submitted.isEmpty }
        XCTAssertTrue(stub.submitted[0].contains(remote), stub.submitted[0])
        XCTAssertFalse(stub.submitted[0].contains(local.path))
        try FileManager.default.removeItem(atPath: (remote as NSString).deletingLastPathComponent)
    }

    /// Hub'daki görsel istenince iner; bu Mac'te aynı yolda duran başka dosya gösterilmez.
    func testImagesComeFromTheHubNotFromTheSameLocalPath() async throws {
        let images = FakeTerminalChatImages()
        try await start(.claude, images: images)
        let onHub = root.appendingPathComponent("hub.png"), samePath = root.appendingPathComponent("shot.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 1]).write(to: onHub)
        try Data("yerel".utf8).write(to: samePath)
        images.files["img"] = onHub
        let file = await full.chat.imageFile(for: TerminalChatImage(id: "img", candidatePaths: [samePath.path]))
        XCTAssertNotEqual(file, samePath)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(file)), Data([0x89, 0x50, 0x4E, 0x47, 1]))
    }

    /// Remote route'u uzak terminali yerel chat görünümüyle çizer.
    func testRemoteRouteDrawsTheLocalChatView() async throws {
        var call = TerminalChatToolCall(id: "t1", name: "Bash", label: "swift test", detail: "swift test", category: .command)
        call.isFinished = true
        call.output = "ok"
        try await start(.claude, source: FakeTerminalChatSource(events: [.snapshot([
            record("u1", "Testleri koşturup sonucu özetler misin?", role: .user),
            TerminalTranscriptRecord(id: "a1", role: .assistant, timestamp: Date(), parts: [.toolUse(call)], model: "claude-opus-5-6"),
            record("a2", "Bütün testler geçti.\n\n- **LumiKit**: 1.204\n- **LumiState**: 611\n\n```swift\nlet hub = \"Build Mac\"\n```"),
        ])], keepOpen: true))
        let shell = ShellContext.preview()
        let size = NSSize(width: 1100, height: 760)
        let view = NSHostingView(rootView: RemoteRouteView(remote: shell.remote, controller: store, mirrors: RemoteTerminalMirrorFactory())
            .environment(\.shell, shell).frame(width: size.width, height: size.height))
        let host = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        host.orderFrontRegardless()
        defer { host.close() }
        let chat = full.chat, id = self.id!
        // Örtülü test penceresinde görünüm transkripti bilerek yoklamaz (karar 207).
        let reference = try XCTUnwrap(full.terminals.meta(for: id)?.chatTranscript)
        let following = Task { await chat.follow(id, reference) }
        defer { following.cancel() }
        await waitUntil(timeout: .seconds(8), "görünüm transkripti izlemedi") { chat.session(for: id)?.rawEntries.isEmpty == false }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(stub.input, Data(), "görünüm terminale yazdı")
        guard let directory = ProcessInfo.processInfo.environment["LUMI_CHAT_SHOTS"] else { return }
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("remote-chat.png"))
    }

    func testChatIsReleasedWhenTheHubDisconnects() async throws {
        try await start(.claude)
        store.disconnect(hubId: ref.hubId)
        let store = self.store!, ref = self.ref
        await waitUntil(timeout: .seconds(5)) { store.fullChat(ref) == nil }
        XCTAssertNil(store.selectedFullChat)
    }
}
