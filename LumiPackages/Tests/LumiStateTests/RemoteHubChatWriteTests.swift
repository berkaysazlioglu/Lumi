import AppKit
import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 215: hub'daki terminalin chat'i. Hub her yazımdan önce kendi ekranına
/// bakar; reddederse controller bunu öğrenir ve mesaj kaybolmaz. Panel yalnız
/// kendi terminalinin aynasını bırakır.
@MainActor
final class RemoteHubChatWriteTests: XCTestCase {
    private var service: FakeRemoteChatService!
    private var hub: RemoteHubChat!
    private var mirrors: [TerminalID: FakeMirror] = [:]
    private var outputs: [TerminalID: AsyncStream<RemoteTerminalChunk>.Continuation] = [:]
    private var mirrorRequests: [TerminalID] = []
    private let a = TerminalID()
    private let b = TerminalID()

    override func setUp() async throws {
        service = FakeRemoteChatService()
        let environment = RemoteChatEnvironment(
            service: service, mirrors: FakeMirrorMaker(), images: FakeTerminalChatImages(),
            toasts: ToastStore(autoDismissAfter: 60),
            cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("lumi-hub-chat-\(UUID().uuidString)")
        )
        hub = RemoteHubChat(hubId: "hub", environment: environment, preferences: TerminalChatPreferences(), close: { _ in })
        hub.mirrorOutput = { [unowned self] id in
            let (stream, continuation) = AsyncStream.makeStream(of: RemoteTerminalChunk.self)
            outputs[id] = continuation
            mirrorRequests.append(id)
            return stream
        }
        hub.makeMirror = { [unowned self] in
            let mirror = FakeMirror()
            if let id = mirrorRequests.last { mirrors[id] = mirror }
            return mirror
        }
        // Hub'ın yazdığını gösteren sahte TUI: yapıştırma kutuya düşer, Enter ve ⌃U boşaltır.
        service.onWritten = { [unowned self] sessionID, text in
            guard let id = [a, b].first(where: { $0.description == sessionID }), let mirror = mirrors[id] else { return }
            if text.hasPrefix(PromptInjection.pasteStart) {
                mirror.prompt += text.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)
            } else if text == "\r" || text.contains("\u{15}") {
                mirror.prompt = ""
            }
        }
        service.onLinkLost = { [unowned self] in hub.linkLost() }
        sync(status: "idle")
    }

    override func tearDown() async throws {
        hub.shutdown()
    }

    // MARK: - Yardımcılar

    private func sync(status: String) {
        hub.sync(RemoteHubSnapshot(sessions: [a, b].map { id in
            let meta = TerminalMeta(
                id: id, name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid-\(id.description)",
                launchedClaudeDirectly: true, provider: .claude
            )
            return RemoteSessionInfo(
                id: id.description, repoName: "repo", status: status, provider: .claude,
                chat: RemoteChatDescriptor(meta: meta, provider: .claude)
            )
        }))
    }

    /// Terminali gösterir ve ilk ekran görüntüsünü yollar.
    private func showReady(_ id: TerminalID) async {
        hub.show(id)
        outputs[id]?.yield(RemoteTerminalChunk(data: Data(), isSnapshot: true))
        await waitUntil("ayna hazır olmadı") { self.hub.chat.promptLine(id) == .empty }
    }

    private func waitUntil(_ message: String, _ condition: @escaping @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail(message) }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func send(_ text: String, to id: TerminalID) async {
        composer(id).setDraft(text)
        await hub.chat.send(id)
    }

    private func composer(_ id: TerminalID) -> TerminalChatComposer { hub.chat.composer(for: id) }
    private var confirmed: [String] { service.writes.filter(\.isConfirmed).map(\.text) }
    private var refusal: String? {
        RemoteWriteVerdict.refused(RemoteChatError.screenChanged).refusalNotice(agent: "Claude")
    }

    // MARK: - Panel yalnız kendi terminalini bırakır

    /// A'dan B'ye geçiş: yeni panelin `show(B)`'si eski panelin gidişinden önce koşar.
    func testALeavingPaneDoesNotReleaseTheTerminalShownAfterIt() async {
        await showReady(a)
        await showReady(b)

        hub.hide(a)

        XCTAssertEqual(hub.chat.promptLine(b), .empty, "B'nin aynası yerinde")
        XCTAssertTrue(hub.terminals.write(keys: "x", to: b))
        XCTAssertEqual(mirrorRequests, [a, b], "ayna yeniden kurulmadı")
    }

    func testAPaneLeavingItsOwnTerminalReleasesIt() async {
        await showReady(b)

        hub.hide(b)

        XCTAssertEqual(hub.chat.promptLine(b), .unknown, "ayna bırakıldı")
        XCTAssertFalse(hub.terminals.write(keys: "x", to: b), "ekran görülmeden yazılmaz")
        XCTAssertEqual(service.writes, [])
    }

    // MARK: - Hub'ın hükmü

    func testAMessageTheHubWritesIsSent() async {
        await showReady(a)

        await send("selam", to: a)

        XCTAssertEqual(confirmed, [PromptInjection.encodePaste("selam"), "\r"])
        XCTAssertEqual(service.writes.map(\.expecting), [.prompt, .prompt], "her yazım görülen ekranı taşır")
        XCTAssertEqual(composer(a).draft, "")
        XCTAssertNil(composer(a).notice)
        XCTAssertEqual(hub.chat.session(for: a)?.pending.map(\.text), ["selam"])
    }

    /// Bulgunun çekirdeği: hub yazmadı, controller "gitti" demez.
    func testAPasteTheHubRefusesComesBackToTheDraft() async {
        await showReady(a)
        service.verdict = { _ in .refuse(RemoteChatError.screenChanged) }

        await send("selam", to: a)

        XCTAssertEqual(service.writes.map(\.text), [PromptInjection.encodePaste("selam")], "Enter hiç istenmedi")
        XCTAssertEqual(composer(a).draft, "selam", "mesaj kaybolmaz")
        XCTAssertEqual(composer(a).notice, refusal)
        XCTAssertEqual(hub.chat.session(for: a)?.pending, [], "bekleyen balon asılı kalmaz")
    }

    func testARefusedEnterIsNotReportedAsSentAndTheRetrySendsOnce() async {
        await showReady(a)
        service.verdict = { $0.text == "\r" ? .refuse(RemoteChatError.screenChanged) : .accept }

        await send("selam", to: a)

        XCTAssertEqual(composer(a).draft, "selam")
        XCTAssertEqual(composer(a).notice, refusal)
        XCTAssertEqual(hub.chat.session(for: a)?.pending, [])
        XCTAssertEqual(mirrors[a]?.prompt, "selam", "metin hub'ın kutusunda kaldı")

        service.verdict = { _ in .accept }
        await hub.chat.send(a)

        XCTAssertEqual(mirrors[a]?.prompt, "", "kalan kopya silindi, mesaj bir kez gitti")
        XCTAssertEqual(confirmed.filter { $0 == PromptInjection.encodePaste("selam") }.count, 2)
        XCTAssertEqual(composer(a).draft, "")
        XCTAssertNil(composer(a).notice)
    }

    func testAQueuedCardTheHubRefusesStaysInTheQueue() async {
        await showReady(a)
        sync(status: "working")
        await send("sıradaki", to: a)
        XCTAssertEqual(composer(a).queue.messages.map(\.text), ["sıradaki"])
        service.verdict = { _ in .refuse(RemoteChatError.screenChanged) }

        sync(status: "waitingUnseen")
        await waitUntil("kuyruk durmadı") { self.composer(self.a).queue.pause != nil }

        XCTAssertEqual(composer(a).queue.pause, .failed)
        XCTAssertEqual(composer(a).queue.messages.map(\.text), ["sıradaki"], "kart silinmez")
        XCTAssertEqual(composer(a).queue.messages.first?.state, refusal.map(TerminalChatQueuedMessage.State.failed))
        XCTAssertEqual(hub.chat.session(for: a)?.pending, [])
    }

    /// Bağlantı yazım sırada beklerken koptu: yola hiç çıkmadı, bu kesindir.
    func testAWriteTheLinkNeverCarriedIsRefused() async {
        await showReady(a)
        XCTAssertTrue(hub.terminals.write(keys: "x", to: a))
        hub.linkLost()

        let verdict = await hub.chat.settleHubWrites(a)

        XCTAssertEqual(service.writes, [], "istek hub'a gitmedi")
        XCTAssertEqual(verdict, .refused(RemoteWriteVerdict.notConnected))
        XCTAssertEqual(composer(a).notice, "The hub isn't connected — nothing was sent.")
    }

    /// Enter yoldayken kopan bağlantı: hub yazmış olabilir. "Hiçbir şey gitmedi" denirse
    /// kullanıcı aynı mesajı ikinci kez gönderirdi.
    func testALinkLostAfterEnterLeftDoesNotClaimNothingWasSent() async {
        await showReady(a)
        service.verdict = { $0.text == "\r" ? .lostInFlight : .accept }

        await send("selam", to: a)

        XCTAssertEqual(mirrors[a]?.prompt, "", "hub Enter'ı yazmıştı")
        XCTAssertEqual(composer(a).draft, "selam", "mesaj kaybolmaz")
        XCTAssertEqual(composer(a).notice, RemoteWriteVerdict.unconfirmedNotice)
    }

    // MARK: - Görülmeyen ekran

    func testNothingIsWrittenBeforeTheMirrorShowsTheTerminal() async {
        hub.show(a)

        let isReady = await hub.chat.preparePromptLine(a)

        XCTAssertFalse(isReady, "uzakta okunamayan ekran 'yazılabilir' sayılmaz")
        XCTAssertEqual(composer(a).notice, RemoteWriteVerdict.unseenNotice(agent: "Claude"))
        XCTAssertFalse(hub.terminals.write(keys: "\r", to: a))
        XCTAssertEqual(service.writes, [])
    }

    func testALostLinkStopsWritesUntilTheScreenIsBack() async {
        await showReady(a)

        hub.linkLost()

        XCTAssertEqual(hub.chat.promptLine(a), .unknown)
        XCTAssertFalse(hub.terminals.write(keys: "\r", to: a))
        let hasLanded = await hub.chat.hasLeftPrompt("selam", in: a)
        XCTAssertFalse(hasLanded, "görülmeyen ekran 'kutudan çıktı' sayılmaz")
        XCTAssertEqual(composer(a).notice, RemoteWriteVerdict.unconfirmedNotice)
    }

    // MARK: - Hükmü bildirmeyen hub

    /// Sınırlı bekleme, sonra bugünkü davranış: yazımlar cevapsız gider, sonuç ekrandan okunur.
    func testAHubThatNeverAnswersFallsBackToUnconfirmedWrites() async {
        await showReady(a)
        service.verdict = { _ in .silent }

        await send("selam", to: a)

        XCTAssertEqual(service.writes.map(\.isConfirmed), [true, false], "ilk yazım beklendi, sonrası beklenmedi")
        XCTAssertEqual(service.writes.map(\.text), [PromptInjection.encodePaste("selam"), "\r"])
        XCTAssertEqual(composer(a).draft, "", "mesaj ekrandan doğrulanarak gitti")
        XCTAssertNil(composer(a).notice)

        await send("ikinci", to: a)
        XCTAssertEqual(service.writes.suffix(2).map(\.isConfirmed), [true, false], "her gönderim bir kez daha sorar")
        XCTAssertEqual(composer(a).draft, "")

        // Yeni bağlantıda hüküm yeniden beklenir.
        hub.linkLost()
        outputs[a]?.yield(RemoteTerminalChunk(data: Data(), isSnapshot: true))
        await waitUntil("ayna dönmedi") { self.hub.chat.promptLine(self.a) == .empty }
        service.verdict = { _ in .accept }
        await send("üçüncü", to: a)
        XCTAssertEqual(service.writes.suffix(2).map(\.isConfirmed), [true, true])
    }

    /// Tek bir yavaş cevap reddin haberini oturumun kalanından götürmez.
    func testOneSlowAnswerDoesNotHideLaterRefusals() async {
        await showReady(a)
        service.verdict = { _ in .silent }
        await send("selam", to: a)
        XCTAssertNil(composer(a).notice)

        service.verdict = { _ in .refuse(RemoteChatError.screenChanged) }
        await send("ikinci", to: a)

        XCTAssertEqual(service.writes.last?.text, PromptInjection.encodePaste("ikinci"), "Enter hiç istenmedi")
        XCTAssertEqual(service.writes.last?.isConfirmed, true)
        XCTAssertEqual(composer(a).draft, "ikinci")
        XCTAssertEqual(composer(a).notice, refusal)
    }

    /// Kart cevabı gerçek hub kanalında da reddedilen adımda durur.
    func testACardAnswerStopsAtTheStepTheHubRefuses() async throws {
        await showReady(a)
        hub.chat.noteHook(AgentHookEvent(
            provider: .claude, terminalID: a, kind: .permissionRequest, toolName: "ExitPlanMode", toolInput: ##"{"plan":"# P"}"##
        ))
        hub.terminals.apply(.awaitingDecisionChanged(a, true))
        mirrors[a]?.dialog = TerminalScreenFixture.screen("""
          Would you like to proceed?
        ❯ 1. Yes, and use auto mode
          2. Tell Claude what to change
          esc to cancel‸
        """)
        hub.chat.refreshDecision(a)
        let option = try XCTUnwrap(composer(a).decisionMenu?.options.last)
        service.verdict = { _ in .refuse(RemoteChatError.screenChanged) }

        await hub.chat.answer(option, text: "önce testler", in: a)

        XCTAssertEqual(service.writes.map(\.text), ["2"], "yapıştırma ve Enter hub'a gitmedi")
        XCTAssertFalse(composer(a).isAnswering)
        XCTAssertNotNil(composer(a).notice)
    }
}

// MARK: - Sahte hub kanalı ve ayna

@MainActor
private final class FakeRemoteChatService: RemoteChatServicing {
    enum Verdict {
        case accept
        case refuse(String)
        /// Hub yazdı ama cevap vermedi.
        case silent
        /// Hub yazdı, cevabı gelmeden bağlantı koptu.
        case lostInFlight
    }

    struct Write: Equatable {
        let text: String
        let expecting: TerminalScreenGuard
        /// `command_result`'ı beklenen yazım mı (yoksa cevapsız `chatWrite`).
        let isConfirmed: Bool
    }

    var verdict: (Write) -> Verdict = { _ in .accept }
    var onWritten: (_ sessionID: String, _ text: String) -> Void = { _, _ in }
    var onLinkLost: () -> Void = {}
    private(set) var writes: [Write] = []

    func chatRequest(
        hubId: String, sessionId: String, _ request: RemoteChatRequest, timeout: Duration
    ) async throws -> RemoteChatReply {
        switch request {
        case .isAgentInForeground:
            return .flag(true)
        case .write(let text, let expecting):
            let write = Write(text: text, expecting: expecting, isConfirmed: true)
            writes.append(write)
            switch verdict(write) {
            case .accept:
                onWritten(sessionId, text)
                return .done
            case .refuse(let reason):
                throw RemoteControllerError.failed(reason)
            case .silent:
                onWritten(sessionId, text)
                throw RemoteControllerError.timedOut
            case .lostInFlight:
                onWritten(sessionId, text)
                onLinkLost()
                throw RemoteControllerError.notConnected
            }
        default:
            return .done
        }
    }

    func chatStream(
        hubId: String, sessionId: String, _ make: (_ streamID: String) -> RemoteChatRequest
    ) -> AsyncStream<RemoteChatPush> {
        AsyncStream { $0.finish() }
    }

    func chatWrite(hubId: String, sessionId: String, text: String, expecting: TerminalScreenGuard) throws {
        writes.append(Write(text: text, expecting: expecting, isConfirmed: false))
        onWritten(sessionId, text)
    }
}

@MainActor
private final class FakeMirror: RemoteTerminalMirroring {
    let view = NSView()
    var onInput: ((Data) -> Void)?
    var onPasteImage: ((Data) -> Void)?
    var onGridRequest: ((TerminalGrid) -> Void)?
    /// Hub'daki Claude'un mesaj kutusundaki metin.
    var prompt = ""
    /// Kutunun yerine çizilen diyalog.
    var dialog: TerminalScreen?

    var screen: TerminalScreen { dialog ?? ClaudeScreens.prompt(prompt) }
    func apply(_ chunk: RemoteTerminalChunk) {}
    func focus() {}
    func setFont(_ font: NSFont) {}
}

@MainActor
private final class FakeMirrorMaker: RemoteTerminalMirrorMaking {
    func makeMirror() -> any RemoteTerminalMirroring { FakeMirror() }
}
