import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Hook diyalogdan önce gelir: ekranda hâlâ mesaj kutusu dururken karar
/// "kapandı" sayılmaz — sayılırsa Enter az sonra çizilen menüyü cevaplardı.
@MainActor
final class TerminalChatDecisionWaitTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!
    /// Store'un saati: testler gerçek zamandan bağımsızdır.
    private var clock: TestClock!

    @MainActor
    private final class TestClock {
        var now = Date(timeIntervalSinceReferenceDate: 10_000)
    }

    override func setUp() async throws { start(.claude) }

    private func start(_ provider: AgentProvider) {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        screens = FakeTerminalScreens()
        scheduler = RecordingScheduler()
        let clock = TestClock()
        self.clock = clock
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler, screens: screens, currentDate: { clock.now }
        )
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: provider == .claude ? "sid" : nil, codexSessionID: provider == .codex ? "tid" : nil,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        show(provider == .claude ? ClaudeScreens.prompt("") : CodexScreens.idle)
        store.toggle(id)
    }

    private var written: [String] { service.writtenTexts.map(\.1) }
    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func show(_ screen: TerminalScreen) {
        screens.styled[id] = screen
        screens.lines[id] = screen.lines
    }

    /// Yazılanı gösteren Claude kutusu.
    private func playPrompt() {
        var text = ""
        service.onWrite = { [self] _, keys in
            if keys.hasPrefix(PromptInjection.pasteStart) {
                text += keys.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)
            } else if keys == "\r" || keys.contains("\u{15}") {
                text = ""
            }
            show(ClaudeScreens.prompt(text))
        }
    }

    private func requestPermission(_ command: String, provider: AgentProvider = .claude) {
        store.noteHook(AgentHookEvent(
            provider: provider, terminalID: id, kind: .permissionRequest, sessionID: "tid", toolName: "Bash",
            toolInput: #"{"command":"\#(command)"}"#, transcriptPath: "/r.jsonl"
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
    }

    // MARK: - Claude

    func testAHookWithoutItsDialogDoesNotOpenTheComposer() {
        requestPermission("rm -rf build")
        // Ekranda hâlâ mesaj kutusu ve mod satırı var: diyalog daha çizilmedi.
        store.refreshDecision(id)

        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        XCTAssertFalse(store.canWrite(id))
    }

    /// Asıl yarış: gönderimin oturma payında hook gelir, Enter diyalog çizilmeden yazılırdı.
    func testAHookArrivingDuringTheSettleWithholdsTheEnter() async {
        playPrompt()
        var didRequest = false
        let onSleep: @MainActor () -> Void = { [self] in
            guard !didRequest, written.contains(where: { $0.hasPrefix(PromptInjection.pasteStart) }) else { return }
            didRequest = true
            requestPermission("rm -rf build")
            // Görünüm karar belirince ekranı hemen okutur; kutu hâlâ yerindedir.
            store.refreshDecision(id)
        }
        scheduler.onSleep = { await onSleep() }
        composer.setDraft("devam")

        await store.send(id)

        XCTAssertEqual(written, [PromptInjection.encodePaste("devam")], "Enter çizilecek menüyü cevaplamaz")
        XCTAssertEqual(composer.draft, "devam", "mesaj kaybolmaz")
    }

    func testTheComposerReopensOnceTheSeenDialogIsGone() {
        requestPermission("sleep 60")
        show(ClaudeScreens.permission("sleep 60"))
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)

        // İzin verildi, araç koşuyor: bayrak inmedi ama kutu geri geldi.
        show(ClaudeScreens.prompt(""))
        store.refreshDecision(id)

        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
    }

    /// Diyalog hiç çizilmeyebilir (kullanıcının hook'u izni verdi): composer kilitli kalmaz.
    func testADialogThatNeverAppearsStopsHoldingTheComposerAfterTheGrace() {
        requestPermission("ls")
        clock.now += TerminalChatDecisionWait.drawGrace / 2
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        XCTAssertFalse(store.canWrite(id))

        clock.now += TerminalChatDecisionWait.drawGrace
        store.refreshDecision(id)

        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
        XCTAssertTrue(store.canWrite(id))
    }

    /// Önceki kararın "kapandı" bilgisi, hook'u henüz gelmemiş yeni karara taşınmaz.
    func testARaisedFlagResetsAStaleSettledDecision() {
        requestPermission("sleep 60")
        show(ClaudeScreens.permission("sleep 60"))
        store.refreshDecision(id)
        show(ClaudeScreens.prompt(""))
        store.refreshDecision(id)
        XCTAssertTrue(composer.isDecisionSettled)
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .postToolUse, toolName: "Bash", toolInput: #"{"command":"sleep 60"}"#
        ))
        terminals.apply(.awaitingDecisionChanged(id, false))

        // Yeni izin: terminalin bayrağı hook'tan önce kalkar.
        terminals.apply(.awaitingDecisionChanged(id, true))

        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        XCTAssertFalse(store.canWrite(id), "ekranda kutu dursa da diyalog bekleniyor")
    }

    func testAnsweringFromTheCardCountsAsSeen() async throws {
        requestPermission("ls")
        show(ClaudeScreens.permission("ls"))
        store.refreshDecision(id)
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.first), in: id)

        show(ClaudeScreens.prompt(""))
        store.refreshDecision(id)

        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
    }

    // MARK: - Codex

    func testCodexApprovalWithoutItsMenuDoesNotOpenTheComposer() {
        start(.codex)
        requestPermission("touch demo.txt", provider: .codex)
        store.refreshDecision(id)

        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        XCTAssertFalse(store.canWrite(id))

        clock.now += TerminalChatDecisionWait.drawGrace + 1
        store.refreshDecision(id)
        XCTAssertTrue(store.composerAvailability(id).acceptsInput, "menü hiç çizilmediyse pay dolunca açılır")
    }

    // MARK: - Saf kural

    func testWaitTrustsThePromptOnlyAfterTheDialogOrTheGrace() {
        var wait = TerminalChatDecisionWait()
        let start = Date()
        XCTAssertTrue(wait.trustsPrompt(at: start), "izlenmeyen bekleyişte ekrana güvenilir")

        wait.begin(at: start)
        XCTAssertFalse(wait.trustsPrompt(at: start.addingTimeInterval(0.5)))
        XCTAssertTrue(wait.trustsPrompt(at: start.addingTimeInterval(TerminalChatDecisionWait.drawGrace)))

        wait.noteDialog()
        XCTAssertTrue(wait.trustsPrompt(at: start.addingTimeInterval(0.5)))

        wait.begin(at: start)
        XCTAssertFalse(wait.trustsPrompt(at: start.addingTimeInterval(0.5)), "yeni karar yeniden bekler")
    }
}
