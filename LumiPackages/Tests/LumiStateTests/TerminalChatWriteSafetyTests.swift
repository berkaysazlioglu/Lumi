import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Karar 214, bağımsız incelemenin bulguları: chat'in yazdığı hiçbir bayt bir
/// diyaloğa, kullanıcının terminaldeki metnine ya da shell'e düşmez.
@MainActor
final class TerminalChatWriteSafetyTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws { start(.claude) }

    private func start(_ provider: AgentProvider) {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        screens = FakeTerminalScreens()
        scheduler = RecordingScheduler()
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler, screens: screens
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

    /// Yazılanı gösteren, Enter'da boşalan Claude kutusu; `text` sonradan da değişir.
    private final class Prompt { var text = "" }
    private func playPrompt(startingWith text: String = "") -> Prompt {
        let prompt = Prompt()
        prompt.text = text
        let draw = { [self] in show(ClaudeScreens.prompt(prompt.text)) }
        service.onWrite = { _, keys in
            if keys.hasPrefix(PromptInjection.pasteStart) {
                prompt.text += keys.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)
            } else if keys == "\r" || keys.contains("\u{15}") {
                prompt.text = ""
            }
            draw()
        }
        draw()
        return prompt
    }

    private func onSleep(_ body: @escaping @MainActor () -> Void) {
        scheduler.onSleep = { await body() }
    }

    private func settle() async {
        for _ in 0..<300 { await Task.yield() }
    }

    private func queueCard(_ text: String) {
        terminals.apply(.statusChanged(id, .working))
        composer.setDraft(text)
        store.enqueueDraft(id)
    }

    private func hook(_ kind: AgentHookEventKind, tool: String? = nil, input: String? = nil, provider: AgentProvider = .claude,
                      isPathNull: Bool = false, isInterrupt: Bool = false) {
        let event = AgentHookEvent(
            provider: provider, terminalID: id, kind: kind, sessionID: "tid", toolName: tool, isInterrupt: isInterrupt, toolInput: input,
            transcriptPath: isPathNull ? nil : "/r.jsonl", isTranscriptPathNull: isPathNull,
            receivedAt: Date(timeIntervalSinceReferenceDate: Double(service.writtenTexts.count + composer.pendingDecisions.count))
        )
        store.noteHook(event)
        store.noteQueueHook(event)
    }

    // MARK: - 1. Claude'un hook bildirmeyen diyalogları

    func testNothingIsTypedIntoAClaudeDialogAndTheUserIsSentToTheTerminal() async {
        for screen in [ClaudeScreens.folderTrust, ClaudeScreens.modelPicker, ClaudeScreens.permission(), ClaudeScreens.shellMode] {
            start(.claude)
            show(screen)
            composer.setDraft("hello")
            await store.send(id)
            XCTAssertEqual(written, [])
            XCTAssertEqual(composer.draft, "hello", "mesaj kaybolmaz")
            XCTAssertEqual(composer.notice, "Claude is waiting on another screen in the terminal. Finish it there, then send again.")
            XCTAssertTrue(store.followsDecision(id))
            store.refreshDecision(id)
            XCTAssertEqual(store.composerAvailability(id), .awaitingDecision, "kart: Answer in terminal")
            XCTAssertNil(composer.decisionMenu, "tanınmayan ekranın seçeneği sunulmaz")
        }
    }

    /// Varsayılan olarak chat ile açılan terminalde klasör onayı kendiliğinden kart olur.
    func testFolderTrustBecomesACardWhenTheTerminalOpensInChat() {
        store.applyOpensByDefault(true)
        let meta = TerminalMeta(
            id: TerminalID(), name: "yeni", repoPath: "/repo", createdAt: Date(), claudeSessionID: "s2", provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        show(TerminalScreenFixture.screen("me@mac demo % claude‸"))
        store.terminalSpawned(meta)
        store.refreshDecision(id)
        XCTAssertTrue(store.followsDecision(id), "ajan çizilene dek izlenir")
        XCTAssertEqual(store.composerAvailability(id), .ready(isWorking: false), "açılış diyalog değildir")
        show(ClaudeScreens.folderTrust)
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        show(ClaudeScreens.prompt(""))
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .ready(isWorking: false))
        XCTAssertFalse(store.followsDecision(id), "kutu görüldü: izleme biter")
        XCTAssertEqual(written, [])
    }

    /// İzin diyaloğu hook'undan önce çizildi: Enter onu onaylardı.
    func testADialogDrawnAfterThePasteWithholdsTheEnter() async {
        let prompt = playPrompt()
        onSleep { [self] in if !prompt.text.isEmpty { show(ClaudeScreens.permission()) } }
        composer.setDraft("go on")
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("go on")])
        XCTAssertEqual(composer.draft, "go on")
    }

    func testAStartingAgentIsWaitedFor() async {
        let prompt = playPrompt()
        show(TerminalScreenFixture.screen("me@mac demo % claude‸"))
        var reads = 0
        onSleep { [self] in
            reads += 1
            if reads == 30 { show(ClaudeScreens.prompt(prompt.text)) }
        }
        composer.setDraft("early")
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("early"), "\r"])
    }

    // MARK: - 2. Paralel izinler

    func testTheSecondParallelPermissionKeepsTheTerminalWaiting() async throws {
        for command in ["touch a.txt", "touch b.txt"] { hook(.permissionRequest, tool: "Bash", input: #"{"command":"\#(command)"}"#) }
        terminals.apply(.awaitingDecisionChanged(id, true))
        show(ClaudeScreens.permission("touch b.txt"))
        // A bitti: terminalin bayrağı iner, B'nin diyaloğu ekrandadır.
        hook(.postToolUse, tool: "Bash", input: #"{"command":"touch a.txt"}"#)
        terminals.apply(.awaitingDecisionChanged(id, false))
        XCTAssertTrue(store.followsDecision(id))
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        guard case .approval(let approval)? = composer.decision?.content else { return XCTFail("kart yok") }
        XCTAssertEqual(approval.detail, "touch b.txt")
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.first), in: id)
        XCTAssertEqual(written, ["1"])
        hook(.postToolUse, tool: "Bash", input: #"{"command":"touch b.txt"}"#)
        XCTAssertFalse(store.followsDecision(id))
        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
    }

    /// Sohbette iki istek de yazar; kart diyaloğun kendi metnine bakar ve
    /// cevaplanan yalnız ekrandakidir.
    func testTheCardDescribesTheDialogNotTheTranscriptAboveIt() async throws {
        for command in ["touch /work/demo/one.txt", "touch /work/demo/two.txt"] {
            hook(.permissionRequest, tool: "Bash", input: #"{"command":"\#(command)"}"#)
        }
        terminals.apply(.awaitingDecisionChanged(id, true))
        let dialog = ClaudeScreens.permission("touch /work/demo/two.txt").lines
        show(TerminalScreenFixture.screen((["⎿ touch /work/demo/one.txt"] + dialog).joined(separator: "\n")))
        store.refreshDecision(id)
        guard case .approval(let approval)? = composer.decision?.content else { return XCTFail("kart yok") }
        XCTAssertEqual(approval.detail, "touch /work/demo/two.txt")
    }

    /// Terminalden reddedilen izin hook doğurmaz: tur bitince unutulur.
    func testADeniedPermissionDoesNotLockTheComposerAfterTheTurn() {
        terminals.apply(.statusChanged(id, .working))
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"x"}"#)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        terminals.apply(.statusChanged(id, .waitingUnseen))
        XCTAssertEqual(store.composerAvailability(id), .ready(isWorking: false))
        XCTAssertFalse(store.followsDecision(id))
    }

    // MARK: - 3. Açık /rewind

    func testTheQueueWaitsForTheRewindToEnd() async {
        queueCard("bir")
        let menu = TerminalScreenMenu(title: "Rewind", options: [.init(number: 1, label: "Restore conversation")])
        composer.rewind = .init(entryID: "u1", prompt: "p", menu: menu, detail: "")
        show(ClaudeScreens.rewindList)
        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()
        let card = composer.queue.messages[0].id
        XCTAssertFalse(store.canSendQueued(card, in: id))
        XCTAssertNotNil(store.sendAllBlockedReason(id))
        await store.sendQueued(card, in: id)
        await store.sendAllQueued(id)
        store.resumeQueue(id)
        await store.continueAfterLimit(id)
        let direct = await store.deliverMessage(text: "x", attachments: [], to: id)
        await store.switchPermissionMode(to: .plan, in: id)
        await settle()
        XCTAssertFalse(direct)
        XCTAssertEqual(written, [], "hiçbir yol `/rewind` menüsüne yazmaz")

        _ = playPrompt()
        store.cancelRewind(id)
        await settle()
        XCTAssertEqual(written, [PromptInjection.encodePaste("bir"), "\r"], "geri sarma bitti: sıra yürür")
    }

    // MARK: - 4. Codex'in plan menüsü ve kuyruk

    private func openPlanMenu() {
        start(.codex)
        queueCard("bir")
        show(CodexScreens.planMenu)
        hook(.stop, provider: .codex)
        store.refreshDecision(id)
        terminals.apply(.statusChanged(id, .waitingUnseen))
    }

    func testAnsweringThePlanMenuReleasesTheQueue() async throws {
        openPlanMenu()
        XCTAssertTrue(composer.isScreenMenuOpen)
        await settle()
        XCTAssertEqual(written, [])
        let tui = FakeCodexTUI()
        service.onWrite = { [self] _, keys in
            if keys != "3" { tui.receive(keys) }
            show(tui.screen())
        }
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.last), in: id)
        await settle()
        XCTAssertFalse(composer.isScreenMenuOpen)
        XCTAssertEqual(tui.submitted, ["bir"])
    }

    func testClosingTheChatOrANewTurnClosesTheScreenCard() {
        openPlanMenu()
        store.toggle(id)
        XCTAssertFalse(composer.isScreenMenuOpen, "`Answer in terminal` chat'i kapatır")
        for kind in [AgentHookEventKind.userPromptSubmit, .interrupt] {
            openPlanMenu()
            hook(kind, provider: .codex)
            XCTAssertFalse(composer.isScreenMenuOpen)
        }
    }

    // MARK: - 5–6. Kullanıcının terminaldeki metni

    func testRetryingAFailedCardMovesTheUsersTextInsteadOfErasingIt() async {
        service.claudeForeground[id] = false
        queueCard("bir")
        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()
        XCTAssertEqual(composer.queue.pause, .failed)
        service.claudeForeground[id] = true
        _ = playPrompt(startingWith: "kullanıcının taslağı")
        await store.sendQueued(composer.queue.messages[0].id, in: id)
        XCTAssertEqual(composer.draft, "kullanıcının taslağı")
        XCTAssertEqual(written.filter { $0.contains("bir") }.count, 1)
    }

    func testAClosedChatNeverTouchesWhatTheUserIsTyping() async {
        queueCard("bir")
        store.toggle(id)
        let prompt = playPrompt(startingWith: "yarım cüm")
        var polls = 0
        onSleep { [self] in
            polls += 1
            guard polls == 5 else { return }
            XCTAssertEqual(composer.queue.hold, .terminalDraft, "neden kartta yazar")
            XCTAssertEqual(written, [])
            prompt.text = ""   // kullanıcı gönderdi
            show(ClaudeScreens.prompt(""))
        }
        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()
        XCTAssertEqual(composer.draft, "")
        XCTAssertEqual(written, [PromptInjection.encodePaste("bir"), "\r"])
        XCTAssertNil(composer.queue.hold)
    }

    /// Kullanıcı terminalden kendi mesajını gönderdi: kart o turun bitişini bekler.
    func testTheHoldEndsWhenANewTurnStarts() async {
        queueCard("bir")
        store.toggle(id)
        _ = playPrompt(startingWith: "yarım")
        scheduler.held = TerminalChatStore.holdPoll
        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()
        XCTAssertEqual(composer.queue.hold, .terminalDraft)
        terminals.apply(.statusChanged(id, .working))
        XCTAssertNil(composer.queue.hold)
        XCTAssertEqual(composer.queue.messages.map(\.text), ["bir"])
    }

    /// Yazım sürerken tuşlar araya girdi: karışık metin gönderilmez.
    func testKeystrokesDuringAnUnattendedWriteWithholdTheEnter() async {
        queueCard("bir")
        store.toggle(id)
        let prompt = playPrompt()
        onSleep { [self] in
            guard prompt.text == "bir" else { return }
            prompt.text = "birls -la"
            show(ClaudeScreens.prompt(prompt.text))
        }
        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()
        XCTAssertEqual(written, [PromptInjection.encodePaste("bir")])
        XCTAssertEqual(composer.queue.pause, .failed)
    }

    // MARK: - 7. Açılışta kendi metnimiz

    func testOpeningTheChatDoesNotPickUpLumisOwnText() async {
        store.toggle(id)
        composer.unsentPaste = "bizim mesaj"
        show(ClaudeScreens.prompt("bizim mesaj"))
        store.toggle(id)
        XCTAssertEqual(composer.draft, "")
        store.toggle(id)
        composer.unsentPaste = nil
        composer.isSending = true
        store.toggle(id)
        XCTAssertEqual(composer.draft, "", "yazım sürerken kutudaki metin bizimdir")
    }

    // MARK: - 8. Plan cevabından sonra çıkan izin

    func testAnApprovalAppearingAfterThePlanAnswerIsNotDismissed() async throws {
        openPlanMenu()
        composer.queue = TerminalChatQueue()
        service.onWrite = { [self] _, keys in if keys == "1" { show(CodexScreens.approval()) } }
        onSleep { [self] in store.refreshDecision(id) }
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.first), in: id)
        XCTAssertEqual(written, ["1"], "Esc görülmemiş izni reddederdi")
    }

    // MARK: - 9. Ajan çöktüyse cevap yazılmaz

    func testAnswersAreNotTypedIntoAShell() async throws {
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"touch demo.txt"}"#)
        terminals.apply(.awaitingDecisionChanged(id, true))
        show(ClaudeScreens.permission())
        store.refreshDecision(id)
        service.claudeForeground[id] = false
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.first), in: id)
        XCTAssertEqual(written, [])
        XCTAssertFalse(composer.isAnswering)
        XCTAssertNotNil(composer.notice)

        hook(.preToolUse, tool: "AskUserQuestion", input: #"{"questions":[{"question":"Meyve?","options":[{"label":"A"},{"label":"B"}]}]}"#)
        composer.pendingDecisions.removeFirst()
        store.refreshDecision(id)
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 0, multiSelect: false)
        await store.answerQuestions(id)
        XCTAssertEqual(written, [])
    }

    // MARK: - 10–12

    func testASideThreadDoesNotStopTheQueue() {
        start(.codex)
        queueCard("bir")
        hook(.interrupt, provider: .codex, isPathNull: true)
        XCTAssertNil(composer.queue.pause)
        hook(.interrupt, provider: .codex)
        XCTAssertEqual(composer.queue.pause, .stopped)
    }

    func testMessagesQueuedWhileStoppingKeepTheirOrder() {
        queueCard("eski")
        store.stop(id)
        for text in ["bir", "iki"] {
            composer.setDraft(text)
            store.enqueueDraft(id)
        }
        XCTAssertEqual(composer.queue.messages.map(\.text), ["bir", "iki", "eski"])
    }

    func testStopDoesNotOpenCodexsOldMessages() async {
        start(.codex)
        terminals.apply(.statusChanged(id, .working))
        show(CodexScreens.rewindArmed)
        store.stop(id)
        XCTAssertEqual(written, [], "ikinci Esc eski mesajları açardı")
        show(CodexScreens.idle)
        composer.isStopping = false
        store.stop(id)
        XCTAssertEqual(written, ["\u{1B}"])
    }
}
