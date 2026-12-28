import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Karar 214: chat'in Codex TUI'sine yazması — gönderim sırası, kutudaki yarım
/// metin, kararlar, seçiciler ve geri sarma.
@MainActor
final class TerminalChatCodexTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var tui: FakeCodexTUI!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    private struct Catalog: CodexChatCataloging {
        func models(codexHome: String?) async -> [CodexModel] {
            [CodexModel(id: "gpt-6-astra", displayName: "GPT-6-Astra", efforts: ["low", "medium", "high"]),
             CodexModel(id: "gpt-6-sol", displayName: "GPT-6-Sol", efforts: ["low", "medium", "high"])]
        }
        func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill] { [.init(name: "imagegen", summary: "Images")] }
    }

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), codexSessionID: "t1", provider: .codex
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        tui = FakeCodexTUI()
        let screens = FakeTerminalScreens()
        screens.onReadStyled = { [tui] _ in tui!.screen() }
        service.onWrite = { [tui] _, keys in tui!.receive(keys) }
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), screens: screens, codexCatalog: Catalog()
        )
        store.toggle(id)
        await settle()
    }

    private var written: [String] { service.writtenTexts.map(\.1) }
    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private func send(_ text: String) async {
        composer.draft = text
        await store.send(id)
    }

    private func hook(_ kind: AgentHookEventKind, tool: String? = nil, input: String? = nil, useID: String? = nil,
                      path: String? = "/rollout.jsonl", isPathNull: Bool = false, source: String? = nil, session: String = "t1", auto: Bool = false) {
        store.noteHook(AgentHookEvent(
            provider: .codex, terminalID: id, kind: kind, sessionID: session, toolName: tool, source: source, toolInput: input,
            toolUseID: useID, transcriptPath: isPathNull ? nil : path, isTranscriptPathNull: isPathNull, isApprovalAutoReviewed: auto
        ))
    }

    // MARK: - Gönderim

    func testMessageIsPastedAndSubmittedWithASeparateEnter() async {
        await send("fix it")
        XCTAssertEqual(written, [PromptInjection.encodePaste("fix it"), "\r"])
        XCTAssertEqual(tui.submitted, ["fix it"])
        XCTAssertEqual(service.foregroundQueries, [.codex])
        XCTAssertNil(composer.notice)
    }

    func testCommandNameIsTypedKeyByKeyAndItsArgumentIsPasted() async {
        await send("/plan rename the parser")
        XCTAssertEqual(written, "/plan ".map(String.init) + [PromptInjection.encodePaste("rename the parser"), "\r"])
        XCTAssertEqual(tui.submitted, ["/plan rename the parser"])
        XCTAssertTrue(store.isOpen(id))
    }

    func testCommandWithAScreenFlipsToTheTerminal() async {
        await send("/status")
        XCTAssertFalse(store.isOpen(id))
    }

    func testRejectedCommandReturnsToTheDraft() async {
        tui.unknownCommands = ["/nope"]
        await send("/nope")
        XCTAssertEqual(composer.draft, "/nope")
        XCTAssertEqual(composer.notice, "Codex doesn't know /nope.")
        XCTAssertEqual(tui.typed, "", "terminalde artık kalmaz")
    }

    func testAMissingAgentIsNamed() async {
        service.claudeForeground[id] = false
        await send("ls")
        XCTAssertEqual(written, [])
        XCTAssertEqual(composer.notice, "Codex isn't running in this terminal — the message wasn't sent.")
        XCTAssertEqual(composer.draft, "ls")
        XCTAssertEqual(store.session(for: id)?.pending, [])
    }

    /// Menüye yazılan Enter bir seçimi onaylardı.
    func testNothingIsWrittenIntoAMenuOrPager() async {
        for screen in [CodexScreens.approval(), CodexScreens.folderTrust, CodexScreens.resumePicker, CodexScreens.sideChat] {
            tui.surface = .other(screen)
            await send("yes")
            XCTAssertEqual(written, [])
            XCTAssertEqual(composer.draft, "yes")
            XCTAssertNotNil(composer.notice)
        }
    }

    func testAMenuOpeningBeforeTheEnterWithholdsIt() async {
        let tui = self.tui!
        let scheduler = RecordingScheduler()
        scheduler.onSleep = { await MainActor.run { tui.surface = .other(CodexScreens.approval()) } }
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler, screens: styledScreens(), codexCatalog: nil
        )
        await send("go on")
        XCTAssertEqual(written, [PromptInjection.encodePaste("go on")], "Enter izni onaylardı")
        XCTAssertEqual(composer.draft, "go on")

        // Yeniden denemede yarım kalan metin önce silinir: mesaj ikilenmez.
        scheduler.onSleep = nil
        tui.surface = .composer
        await store.send(id)
        XCTAssertEqual(tui.submitted, ["go on"])
        XCTAssertEqual(composer.draft, "")
    }

    private func styledScreens() -> FakeTerminalScreens {
        let screens = FakeTerminalScreens()
        screens.onReadStyled = { [tui] _ in tui!.screen() }
        return screens
    }

    func testSwallowedEnterReturnsTheMessageWithoutDuplicatingIt() async {
        tui.ignoresEnter = true
        await send("hello")
        XCTAssertEqual(composer.draft, "hello")
        tui.ignoresEnter = false
        await store.send(id)
        XCTAssertEqual(tui.submitted, ["hello"])
    }

    /// İkinci gönderim ilkinin Enter'ını bekler; kopan ya da yapışan metin olmaz.
    func testConcurrentSendsAreSerialized() async {
        let (store, id) = (self.store!, self.id!)
        let sends = ["one", "two", "three"].map { text in
            Task { await store.deliverMessage(text: text, attachments: [], to: id) }
        }
        var results: [Bool] = []
        for send in sends { results.append(await send.value) }
        XCTAssertEqual(results, [true, true, true])
        XCTAssertEqual(tui.submitted, ["one", "two", "three"])
        XCTAssertFalse(composer.lane.isBusy)
    }

    // MARK: - Terminaldeki yarım metin

    func testUnknownTerminalTextMovesToTheDraftBeforeItIsCleared() async {
        tui.typed = "half typed"
        await send("real message")
        XCTAssertEqual(tui.submitted, ["real message"])
        XCTAssertEqual(composer.draft, "half typed")
        XCTAssertNotNil(composer.notice)
    }

    func testUnreadableTerminalTextBlocksTheSend() async {
        tui.typed = "[Pasted Content 1400 chars] and more"
        await send("real message")
        XCTAssertEqual(written, [])
        XCTAssertEqual(tui.typed, "[Pasted Content 1400 chars] and more")
        XCTAssertEqual(composer.draft, "real message")
    }

    func testOpeningCopiesTheTerminalDraftWithoutWriting() async {
        store.toggle(id)
        tui.typed = "typed in terminal"
        store.toggle(id)
        XCTAssertEqual(composer.draft, "typed in terminal")
        store.toggle(id)
        XCTAssertEqual(composer.draft, "", "değişmeden kapanınca metin terminalde kalır")
        store.toggle(id)
        XCTAssertEqual(written, [])
        composer.draft += " and chat"
        await store.send(id)
        XCTAssertEqual(tui.submitted, ["typed in terminal and chat"])
        XCTAssertEqual(composer.draft, "")
    }

    // MARK: - Stop

    func testStopIsOneEscapeWhileWorkingAndNoneWhenIdle() async {
        store.stop(id)
        XCTAssertEqual(written, [])
        terminals.apply(.statusChanged(id, .working))
        store.stop(id)
        store.stop(id)
        XCTAssertEqual(written, ["\u{1B}"])
        XCTAssertTrue(composer.isStopping)
        terminals.apply(.statusChanged(id, .idle))
        await settle()
        XCTAssertFalse(composer.isStopping)
    }

    // MARK: - Hook'lar

    func testTranscriptPathFollowsTheLeadThreadOnly() throws {
        hook(.userPromptSubmit, path: "/a.jsonl")
        let meta = try XCTUnwrap(terminals.meta(for: id))
        XCTAssertEqual(store.transcript(for: meta)?.transcriptPath, "/a.jsonl")
        hook(.userPromptSubmit, path: "/a_b.jsonl")
        XCTAssertEqual(store.transcript(for: meta)?.transcriptPath, "/a_b.jsonl", "geri sarılan konuşma yeni dosyada sürer")
        hook(.userPromptSubmit, isPathNull: true, session: "side")
        XCTAssertEqual(store.transcript(for: meta)?.transcriptPath, "/a_b.jsonl")
    }

    func testApprovalIsAnsweredWithTheMenusDigit() async throws {
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"touch demo.txt","sandbox_permissions":"x"}"#)
        terminals.apply(.awaitingDecisionChanged(id, true))
        tui.surface = .other(CodexScreens.approval())
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        let menu = try XCTUnwrap(composer.decisionMenu)
        await store.answer(menu.options[2], in: id)
        XCTAssertEqual(written, ["3"], "ret, ret satırının rakamıdır; Esc değil")
    }

    /// Üst üste yığılan izinlerde kart ekrandakini anlatır.
    func testStackedApprovalsFollowTheScreen() async throws {
        for name in ["one", "two"] {
            hook(.permissionRequest, tool: "Bash", input: #"{"command":"touch \#(name).txt","sandbox_permissions":"x"}"#)
        }
        terminals.apply(.awaitingDecisionChanged(id, true))
        tui.surface = .other(CodexScreens.approval(command: "touch two.txt"))
        store.refreshDecision(id)
        XCTAssertEqual(composer.decision?.approvalDetail, "touch two.txt")
        let yes = try XCTUnwrap(composer.decisionMenu?.options.first)
        tui.surface = .other(CodexScreens.approval(command: "touch one.txt"))
        await store.answer(yes, in: id)
        XCTAssertEqual(written, [], "ekran ilerledi: öteki izin onaylanmaz")
        XCTAssertEqual(composer.decision?.approvalDetail, "touch one.txt")
        XCTAssertNotNil(composer.notice)
    }

    func testAutoReviewedApprovalShowsNoCard() {
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"x"}"#, auto: true)
        XCTAssertEqual(composer.pendingDecisions, [])
    }

    func testInterruptForgetsEveryStackedApproval() {
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"a"}"#)
        hook(.permissionRequest, tool: "Bash", input: #"{"command":"b"}"#)
        XCTAssertEqual(composer.pendingDecisions.count, 2)
        hook(.interrupt)
        XCTAssertEqual(composer.pendingDecisions, [])
    }

    // MARK: - Sorular

    private func askQuestions() {
        hook(.preToolUse, tool: "request_user_input", input: #"{"questions":[{"question":"Which scope should I use?","options":[{"label":"Small"},{"label":"Large"}]},{"question":"Which name fits?","options":[{"label":"Alpha"},{"label":"Beta"}]}]}"#)
        terminals.apply(.awaitingDecisionChanged(id, true))
        tui.surface = .question(0)
        store.refreshDecision(id)
    }

    func testQuestionsAreAnsweredScreenByScreen() async {
        askQuestions()
        XCTAssertNil(composer.decisionMenu, "seçenekleri sorudan çizilir")
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 1, multiSelect: false).withText("Gamma", question: 1)
        await store.answerQuestions(id)
        XCTAssertEqual(written, ["2", "\u{1B}[A", "\t", PromptInjection.encodePaste("Gamma"), "\r"])
        XCTAssertEqual(tui.surface, .composer)
        XCTAssertNil(composer.notice)
    }

    func testSkippedQuestionIsConfirmed() async {
        askQuestions()
        composer.questionDraft = PromptDraft().toggling(question: 1, option: 0, multiSelect: false)
        await store.answerQuestions(id)
        XCTAssertEqual(written, ["\u{7F}", "\u{1B}[C", "1", "\r"])
        XCTAssertEqual(tui.surface, .composer)
    }

    /// Soru bu arada terminalden cevaplandı: tuşlar kutuya düşmez.
    func testAnswerStopsWhenTheQuestionIsGone() async {
        askQuestions()
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 1, multiSelect: false)
        tui.surface = .composer
        await store.answerQuestions(id)
        XCTAssertEqual(written, [])
        XCTAssertEqual(tui.typed, "")
        XCTAssertNotNil(composer.notice)
    }

    func testAsyncQuestionIsAnsweredWithAMessageAndDismissedWithoutKeys() async {
        let ask = { [self] in
            hook(.postToolUse, tool: "request_user_input_async", input: #"{"questions":[{"title":"Which color?","options":["Red","Blue"]}]}"#, useID: UUID().uuidString)
            terminals.apply(.awaitingDecisionChanged(id, true))
            store.refreshDecision(id)
        }
        ask()
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        store.dismissDecision(id)
        XCTAssertEqual(written, [], "ajan çalışıyor: Esc onu keserdi")
        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
        ask()
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 1, multiSelect: false)
        await store.answerQuestions(id)
        XCTAssertEqual(tui.submitted, ["> Which color?\n\nBlue"])
    }

    // MARK: - Plan menüsü

    func testPlanMenuBecomesACardAfterTheTurn() async throws {
        hook(.stop)
        XCTAssertTrue(store.followsDecision(id))
        tui.surface = .other(CodexScreens.planMenu)
        store.refreshDecision(id)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision)
        let menu = try XCTUnwrap(composer.decisionMenu)
        XCTAssertEqual(menu.title, "Implement this plan?")
        service.onWrite = { [tui] _, _ in tui!.surface = .composer }
        await store.answer(menu.options[2], in: id)
        XCTAssertEqual(written, ["3"])
        XCTAssertTrue(store.composerAvailability(id).acceptsInput)
        XCTAssertFalse(store.followsDecision(id))
    }

    func testTurnWithoutAPlanStopsWatchingTheScreen() {
        hook(.stop)
        for _ in 0..<10 { store.refreshDecision(id) }
        XCTAssertFalse(store.followsDecision(id))
        XCTAssertEqual(written, [])
    }

    // MARK: - Seçiciler

    func testPermissionIsPickedByItsName() async {
        XCTAssertEqual(store.permissionState(for: id)?.current.title, "Permissions", "henüz bilinmiyor")
        await store.pickPermission(CodexPermissionMode.autoReview.rawValue, in: id)
        XCTAssertEqual(tui.permission, "Approve for me")
        XCTAssertEqual(store.permissionState(for: id)?.current.id, CodexPermissionMode.autoReview.rawValue)
        XCTAssertNil(composer.notice)
    }

    func testFullAccessNeedsTheUsersOwnConfirmation() async throws {
        await store.pickPermission(CodexPermissionMode.fullAccess.rawValue, in: id)
        XCTAssertEqual(tui.surface, .fullAccessWarning, "uyarı kendiliğinden onaylanmaz")
        XCTAssertEqual(composer.decisionMenu?.title, "Enable full access?")
        let menu = try XCTUnwrap(composer.decisionMenu)
        await store.answer(menu.options[1], in: id)
        XCTAssertEqual(tui.surface, .composer, "izin ekranı da kapanır")
        XCTAssertEqual(tui.permission, "Ask for approval")
        XCTAssertNotEqual(store.permissionState(for: id)?.current.id, CodexPermissionMode.fullAccess.rawValue)

        await store.pickPermission(CodexPermissionMode.fullAccess.rawValue, in: id)
        await store.answer(try XCTUnwrap(composer.decisionMenu).options[0], in: id)
        XCTAssertEqual(tui.permission, "Full Access")
        XCTAssertEqual(store.permissionState(for: id)?.current.isWarning, true)
    }

    func testModelAndEffortArePickedForThisSessionOnly() async {
        let state = store.modelState(for: id)
        XCTAssertEqual(state?.modelTitle, "GPT-6 Astra")
        XCTAssertEqual(state?.currentModelID, "gpt-6-astra")
        XCTAssertEqual(state?.efforts.map(\.id), ["low", "medium", "high"])
        XCTAssertEqual(state?.opensTerminal, false)

        await store.pickModel("gpt-6-sol", in: id)
        XCTAssertEqual([tui.model, tui.effort], ["GPT-6 Sol", "low"], "seviye korunur")
        XCTAssertEqual(tui.picks, ["s"], "Enter kullanıcının varsayılanını değiştirirdi")
        XCTAssertEqual(store.modelState(for: id)?.currentModelID, "gpt-6-sol")

        await store.pickEffort("high", in: id)
        XCTAssertEqual([tui.model, tui.effort], ["GPT-6 Sol", "high"])
        XCTAssertEqual(store.modelState(for: id)?.currentEffortID, "high")
        XCTAssertNil(composer.notice)
    }

    func testUnknownRowLeavesTheTerminalAtItsPrompt() async {
        await store.pickEffort("ultra", in: id)
        XCTAssertEqual(tui.surface, .composer, "açılan ekranlar kapatıldı")
        XCTAssertEqual(tui.idleEscapes, 0, "boş kutuda Esc basılmadı")
        XCTAssertEqual(tui.model, "GPT-6 Astra")
        XCTAssertNotNil(composer.notice)
        XCTAssertFalse(composer.isSwitchingMode)
    }

    func testPickersWaitForAnIdleAgent() async {
        terminals.apply(.statusChanged(id, .working))
        await store.pickModel("gpt-6-sol", in: id)
        await store.pickPermission(CodexPermissionMode.ask.rawValue, in: id)
        XCTAssertEqual(written, [])
    }

    func testPlanModeIsLeftWithBackTab() async {
        tui.receive("\u{1B}[Z")
        store.refreshPermissionMode(id)
        XCTAssertEqual(store.permissionState(for: id)?.isPlanMode, true)
        await store.leavePlanMode(id)
        XCTAssertEqual(written, ["\u{1B}[Z"])
        XCTAssertEqual(store.permissionState(for: id)?.isPlanMode, false)
    }

    // MARK: - Geri sarma

    private func loadChat(_ prompts: [String]) {
        tui.history = prompts
        store.apply(.snapshot(prompts.enumerated().map { index, text in
            TerminalTranscriptRecord(id: "u\(index)", role: .user, timestamp: nil, parts: [.text(text)])
        }), to: id)
    }

    func testRewindFindsTheRightCopyAndReturnsTheMessage() async throws {
        loadChat(["one", "repeat", "two", "repeat", "three"])
        await store.beginRewind(to: "u1", in: id)
        XCTAssertEqual(composer.rewind?.prompt, "repeat")
        XCTAssertEqual(tui.surface, .browsing(1))
        await store.applyRewind(try XCTUnwrap(composer.rewind?.menu.options.first), in: id)
        XCTAssertEqual(tui.history, ["one"])
        XCTAssertEqual(store.session(for: id)?.entries.map(\.id), ["u0"])
        XCTAssertEqual(composer.draft, "repeat")
        XCTAssertEqual(tui.typed, "", "terminaldeki kopya silinir")
    }

    func testClosingTheChatDuringARewindRestoresTheTerminal() async {
        loadChat(["one", "two"])
        await store.beginRewind(to: "u0", in: id)
        store.toggle(id)
        await settle()
        XCTAssertEqual(tui.surface, .composer)
        XCTAssertNil(composer.rewind)
    }

    func testMissingMessageLeavesTheTerminalAtItsPrompt() async {
        loadChat(["one", "two"])
        tui.history = ["other"]
        await store.beginRewind(to: "u0", in: id)
        XCTAssertNil(composer.rewind)
        XCTAssertNotNil(composer.notice)
        XCTAssertEqual(tui.surface, .composer)
    }

    // MARK: - Yeni konuşma ve menüler

    /// Codex yeni thread'i ancak ilk mesajda bildirir.
    func testClearHidesTheOldThreadUntilTheNewOneAppears() async throws {
        loadChat(["old"])
        await send("/clear")
        XCTAssertEqual(store.session(for: id)?.entries.count, 0)
        XCTAssertEqual(store.session(for: id)?.isLoaded, true)
        XCTAssertNil(store.transcript(for: try XCTUnwrap(terminals.meta(for: id))))
        await send("first")
        terminals.apply(.codexSessionIDChanged(id, "t2"))
        let next = try XCTUnwrap(store.transcript(for: try XCTUnwrap(terminals.meta(for: id))))
        XCTAssertEqual(next.sessionID, "t2")
        await store.follow(id, next)
        XCTAssertEqual(store.session(for: id)?.pending.map(\.text), ["first"], "yeni sohbetin mesajı düşmez")
    }

    func testResumingTheClearedThreadShowsItAgain() async throws {
        loadChat(["old"])
        await send("/clear")
        let meta = try XCTUnwrap(terminals.meta(for: id))
        hook(.sessionStart, source: "resume")
        XCTAssertEqual(store.transcript(for: meta)?.sessionID, "t1")
    }

    func testSkillsAreMentionedInsideTheMessage() async throws {
        composer.draft = "please use $ima"
        let skill = try XCTUnwrap(store.slashMenu(for: id)?.selected)
        XCTAssertEqual(skill.typed, "$imagegen")
        let sent = await store.acceptSlashCommand(skill, in: id)
        XCTAssertFalse(sent)
        XCTAssertEqual(composer.draft, "please use $imagegen ")
        XCTAssertEqual(written, [])
    }

    /// Enter'ı satır sonuna bağlayan kullanıcıda `\r` mesajı göndermezdi.
    func testClaudeSubmitsWithTheReboundKey() async {
        struct Keys: ClaudeSubmitKeyReading {
            func submitSequence(configDirectory: String?) async -> String { "\u{1B}[13;5u" }
        }
        let meta = TerminalMeta(
            id: TerminalID(), name: "c", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid", provider: .claude
        )
        terminals.apply(.spawned(meta))
        service.onWrite = nil
        let store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), submitKeys: Keys()
        )
        store.toggle(meta.id)
        store.composer(for: meta.id).draft = "hi"
        await store.send(meta.id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("hi"), "\u{1B}[13;5u"])
    }

    func testClaudeOnlyFeaturesAreNotOffered() {
        XCTAssertFalse(store.canSwitchModel(id))
        XCTAssertFalse(store.canAskSideQuestions(id))
    }
}

private extension TerminalChatDecision {
    var approvalDetail: String? {
        guard case .approval(let approval) = content else { return nil }
        return approval.detail
    }
}
