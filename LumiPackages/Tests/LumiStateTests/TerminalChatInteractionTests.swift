import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Karar 211: chat'in Claude TUI'sini sürmesi — izin / soru cevabı, izin
/// modu, kuyruk ve geri sarma. TUI, yazılan tuşlara tepki veren bir senaryodur.
@MainActor
final class TerminalChatInteractionTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    private static let rule = String(repeating: "─", count: 40)
    private static let footer = "  ⏸ manual mode on"

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid", provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        screens = FakeTerminalScreens()
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), screens: screens
        )
        store.toggle(id)
    }

    private var written: [String] { service.writtenTexts.map(\.1) }
    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func menu(_ request: String, options: [String] = ["Yes", "Yes, always", "No"]) -> String {
        let rows = options.enumerated().map { "\($0 == 0 ? " ❯" : "  ") \($0 + 1). \($1)" }
        return ([Self.rule, " Bash command", " " + request, " Do you want to proceed?"] + rows + [" esc to cancel"]).joined(separator: "\n")
    }

    private func requestPermission(_ command: String, at seconds: TimeInterval = 0) {
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .permissionRequest, toolName: "Bash",
            toolInput: #"{"command":"\#(command)"}"#, receivedAt: Date(timeIntervalSinceReferenceDate: seconds)
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
    }

    // MARK: - İzin

    func testCardShowsTheRequestAndAnswersWithTheMenusDigit() async throws {
        requestPermission("ls -la")
        screens.show(menu("ls -la"), in: id)
        store.refreshDecision(id)
        guard case .approval(let approval)? = composer.decision?.content else { return XCTFail("kart yok") }
        XCTAssertEqual(approval.detail, "ls -la")
        let options = try XCTUnwrap(composer.decisionMenu?.options)
        XCTAssertEqual(options.map(\.label), ["Yes", "Yes, always", "No"])

        await store.answer(options[1], in: id)
        XCTAssertEqual(written, ["2"])
        XCTAssertTrue(composer.isAnswering, "ekran ilerleyene dek ikinci cevap yazılmaz")
        await store.answer(options[0], in: id)
        XCTAssertEqual(written, ["2"])
    }

    /// Kullanıcı A'ya bakarken ekrana B geldiyse tık B'yi onaylamamalı.
    func testAnswerIsNotWrittenWhenTheScreenMovedOn() async throws {
        requestPermission("ls")
        screens.show(menu("ls"), in: id)
        store.refreshDecision(id)
        let yes = try XCTUnwrap(composer.decisionMenu?.options.first)
        requestPermission("rm -rf build", at: 1)
        screens.show(menu("rm -rf build"), in: id)

        await store.answer(yes, in: id)

        XCTAssertEqual(written, [])
        XCTAssertNotNil(composer.notice)
        guard case .approval(let approval)? = composer.decision?.content else { return XCTFail("kart yok") }
        XCTAssertEqual(approval.detail, "rm -rf build", "kart ekrandakine döndü")
    }

    /// `No` hook doğurmaz; Esc aynı reddir ve kesme çıkarımı turu kapatır.
    func testRejectingPressesEscape() async throws {
        requestPermission("ls")
        screens.show(menu("ls"), in: id)
        store.refreshDecision(id)
        await store.answer(try XCTUnwrap(composer.decisionMenu?.options.last), in: id)
        XCTAssertEqual(written, ["\u{1B}"])
    }

    func testPlanFeedbackIsTypedIntoTheMenu() async throws {
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .permissionRequest, toolName: "ExitPlanMode", toolInput: ##"{"plan":"# P"}"##
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
        screens.show(menu("plan", options: ["Yes, and use auto mode", "Tell Claude what to change"]), in: id)
        store.refreshDecision(id)
        let option = try XCTUnwrap(composer.decisionMenu?.options.last)
        await store.answer(option, text: "  ", in: id)
        XCTAssertEqual(written, [], "boş geri bildirim gönderilmez")
        await store.answer(option, text: "y olsun", in: id)
        XCTAssertEqual(written, ["2", PromptInjection.encodePaste("y olsun"), "\r"])
    }

    /// İzin verilen araç koşarken karar sinyali düşmez; diyalog ekrandan
    /// kalktıysa yazmak serbesttir. Yeni izin yeniden kilitler.
    func testComposerReopensOnceTheDialogIsGone() async {
        requestPermission("sleep 60")
        screens.show(menu("sleep 60"), in: id)
        store.refreshDecision(id)
        XCTAssertFalse(store.composerAvailability(id).acceptsInput)

        screens.show("❯ \n" + Self.footer, in: id)
        store.refreshDecision(id)
        XCTAssertTrue(store.composerAvailability(id).acceptsInput)

        requestPermission("ls", at: 1)
        XCTAssertFalse(store.composerAvailability(id).acceptsInput)
    }

    /// Kart kapandı sanılırken ekrana yeni menü geldiyse mesaj yazılmaz.
    func testWritingRechecksTheScreenWhileADecisionIsPending() async {
        requestPermission("sleep 60")
        screens.show("❯ \n" + Self.footer, in: id)
        store.refreshDecision(id)
        screens.show(menu("ls"), in: id)
        composer.draft = "1"
        await store.send(id)
        XCTAssertEqual(written, [])
    }

    func testDecisionsAreForgottenWhenTheTurnEnds() {
        requestPermission("ls")
        XCTAssertEqual(composer.pendingDecisions.count, 1)
        store.noteHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stop))
        XCTAssertEqual(composer.pendingDecisions, [])
        terminals.apply(.awaitingDecisionChanged(id, false))
        store.refreshDecision(id)
        XCTAssertNil(composer.decision)
    }

    // MARK: - Sorular

    private func askQuestions() {
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .preToolUse, toolName: "AskUserQuestion",
            toolInput: #"{"questions":[{"question":"Meyve?","multiSelect":true,"options":[{"label":"A"},{"label":"B"}]},{"question":"Renk?","options":[{"label":"K"},{"label":"M"}]}]}"#
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
        store.refreshDecision(id)
    }

    func testQuestionAnswersAreTypedKeyByKey() async {
        askQuestions()
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 1, multiSelect: true).toggling(question: 0, option: 0, multiSelect: true)
            .withText("Mor", question: 1)
        await store.answerQuestions(id)
        XCTAssertEqual(written, ["1", "2", "\u{1B}[C", "3", PromptInjection.encodePaste("Mor"), "\r", "\r"])
    }

    /// TUI'nin prompt'unda yarım metin varken rakamlar ona yazılırdı.
    func testQuestionsAreNotTypedIntoABusyPrompt() async {
        askQuestions()
        screens.show("Meyve?\n Send or clear your message to answer\n❯ yarım", in: id)
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 0, multiSelect: true).withText("x", question: 1)
        await store.answerQuestions(id)
        XCTAssertEqual(written, [])
        XCTAssertTrue(composer.isTerminalPromptBusy)
    }

    // MARK: - İzin modu

    /// ⇧⇥ sıradaki moda geçen TUI.
    private func cycleModes(_ footers: [String]) {
        screens.onRead = { [service] _ in
            let presses = service!.writtenTexts.filter { $0.text == "\u{1B}[Z" }.count
            return ["❯ ", "  " + footers[presses % footers.count]]
        }
    }

    func testModeSwitchPressesBackTabUntilTheModeShows() async {
        cycleModes(["⏸ manual mode on", "⏵⏵ accept edits on", "⏸ plan mode on", "⏵⏵ auto mode on"])
        await store.switchPermissionMode(to: .plan, in: id)
        XCTAssertEqual(written, ["\u{1B}[Z", "\u{1B}[Z"])
        XCTAssertEqual(store.permissionMode(for: id), .plan)
        XCTAssertNil(composer.notice)
    }

    func testUnavailableModeStopsAfterOneRound() async {
        cycleModes(["⏸ manual mode on", "⏵⏵ accept edits on", "⏸ plan mode on"])
        await store.switchPermissionMode(to: .auto, in: id)
        XCTAssertEqual(written.count, 3, "bir tur")
        XCTAssertEqual(store.permissionMode(for: id), .manual, "başladığı modda kalır")
        XCTAssertNotNil(composer.notice)
    }

    func testModeComesFromHooksAndTheScreenOverTheTranscript() {
        store.noteHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stop, permissionMode: .auto, contextWindowSize: 200_000))
        XCTAssertEqual(store.permissionMode(for: id), .auto)
        XCTAssertEqual(composer.contextWindow, 200_000)
        store.noteHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .preToolUse, agentID: "alt", permissionMode: .plan))
        XCTAssertEqual(store.permissionMode(for: id), .auto, "alt ajanın modu oturumun modu değildir")
        screens.show("❯ \n" + Self.footer, in: id)
        store.refreshPermissionMode(id)
        XCTAssertEqual(store.permissionMode(for: id), .manual)
    }

    // MARK: - Kuyruk

    private func enqueue(_ texts: [String]) {
        store.apply(.append(texts.enumerated().map { index, text in
            TerminalTranscriptRecord(id: "q\(index)", role: .system, timestamp: .distantFuture, parts: [.queue(.enqueue(text))])
        }), to: id)
    }

    func testEditingTheQueueReturnsEveryMessageToTheComposer() async {
        terminals.apply(.statusChanged(id, .working))
        composer.draft = "bir"
        store.addAttachments(paths: ["/a.png"], to: id)
        // Karar 214: Claude'un kendi kuyruğuna yalnız yönlendirilen (⌘↩) mesaj düşer.
        await store.send(id, alternate: true)
        enqueue(["[Image #1] bir", "iki"])
        composer.draft = "yarım"
        let start = written.count
        screens.onRead = { [unowned self] _ in
            if self.written.dropFirst(start).contains("\u{1B}[A"), self.store.sessions[self.id]?.popped.isEmpty == true {
                self.store.apply(.append(["[Image #1] bir", "iki"].enumerated().map { index, text in
                    TerminalTranscriptRecord(id: "p\(index)", role: .system, timestamp: nil, parts: [.queue(.pop(text))])
                }), to: self.id)
            }
            return []
        }

        await store.editQueue(id)

        XCTAssertEqual(composer.draft, "bir\niki\nyarım", "yer tutucusuz özgün metin")
        XCTAssertEqual(composer.attachments.map(\.path), ["/a.png"])
        XCTAssertEqual(store.session(for: id)?.pending, [])
        XCTAssertEqual(store.session(for: id)?.queue, [])
        XCTAssertEqual(Set(written.last ?? ""), ["\u{15}"], "terminaldeki kopya silinir")
    }

    /// Mesaj bu arada teslim edildiyse taslağa hiçbir şey gelmez.
    func testEditingADeliveredQueueLeavesTheDraftAlone() async {
        terminals.apply(.statusChanged(id, .working))
        enqueue(["bir"])
        composer.draft = "taslak"
        await store.editQueue(id)
        XCTAssertEqual(composer.draft, "taslak")
        XCTAssertNotNil(composer.notice)
        XCTAssertEqual(Set(written.last ?? ""), ["\u{15}"], "↑ eski bir mesajı getirmiş olabilir")
    }

    // MARK: - Geri sarma

    /// `/rewind`'ı oynayan TUI: mesaj listesi → seçenekler → prompt.
    private func playRewind(_ prompts: [String], options: [String]) {
        screens.onRead = { [unowned self] _ in
            let keys = self.written
            guard let open = keys.lastIndex(of: PromptInjection.encodePaste("/rewind")) else { return ["❯ ", Self.footer] }
            let after = keys[(open + 1)...]
            let enters = after.filter { $0 == "\r" }.count
            if enters == 0 || after.contains("\u{1B}") || after.contains(where: { $0.count == 1 && $0.first!.isNumber }) {
                return ["❯ ", Self.footer]
            }
            if enters > 1 {
                return ["▔▔▔▔▔▔▔▔▔▔", "Rewind", "The code will be unchanged."]
                    + options.enumerated().map { "\($0 == 0 ? "❯" : " ") \($0 + 1). \($1)" } + ["esc to go back"]
            }
            let ups = after.filter { $0 == "\u{1B}[A" }.count
            let marked = prompts.count - ups
            return ["Rewind"] + prompts.enumerated().map { "\($0 == marked ? "❯" : " ") \($1)" }
                + ["\(marked == prompts.count ? "❯" : " ") (current)", "esc to cancel"]
        }
    }

    private func loadChat() {
        func user(_ id: String, _ text: String) -> TerminalTranscriptRecord {
            TerminalTranscriptRecord(id: id, role: .user, timestamp: nil, parts: [.text(text)], parentID: "p" + id)
        }
        func reply(_ id: String) -> TerminalTranscriptRecord {
            TerminalTranscriptRecord(id: id, role: .assistant, timestamp: nil, parts: [.text("cevap")])
        }
        store.apply(.snapshot([
            user("u1", "devam"), reply("a1"), user("u2", "düzelt\nikinci satır"), reply("a2"), user("u3", "devam"), reply("a3"),
        ]), to: id)
    }

    /// Aynı metin iki kez gönderilmiş: eski olan bulunmalı.
    func testRewindFindsTheRightCopyOfARepeatedMessage() async throws {
        loadChat()
        playRewind(["devam", "düzelt…", "devam"], options: ["Restore conversation", "Never mind"])
        await store.beginRewind(to: "u1", in: id)
        let rewind = try XCTUnwrap(composer.rewind)
        XCTAssertEqual(rewind.detail, "The code will be unchanged.")
        XCTAssertEqual(written.filter { $0 == "\u{1B}[A" }.count, 3, "en üstteki `devam`")
    }

    func testRestoringTheConversationDropsLaterRowsAndReturnsTheMessage() async throws {
        loadChat()
        playRewind(["devam", "düzelt…", "devam"], options: ["Restore code and conversation", "Restore conversation", "Restore code"])
        await store.beginRewind(to: "u2", in: id)
        let option = try XCTUnwrap(composer.rewind?.menu.options.first)
        await store.applyRewind(option, in: id)
        XCTAssertEqual(store.session(for: id)?.rawEntries.map(\.id), ["u1", "a1"])
        XCTAssertEqual(composer.draft, "düzelt\nikinci satır")
        XCTAssertNil(composer.rewind)
        XCTAssertEqual(Set(written.last ?? ""), ["\u{15}"])
    }

    func testRestoringOnlyTheCodeKeepsTheChat() async throws {
        loadChat()
        playRewind(["devam", "düzelt…", "devam"], options: ["Restore code and conversation", "Restore conversation", "Restore code"])
        await store.beginRewind(to: "u2", in: id)
        await store.applyRewind(try XCTUnwrap(composer.rewind?.menu.options.last), in: id)
        XCTAssertEqual(written.last, "3")
        XCTAssertEqual(store.session(for: id)?.rawEntries.count, 6)
        XCTAssertEqual(composer.draft, "")
    }

    func testMissingMessageClosesTheRewindScreen() async {
        loadChat()
        playRewind(["başka"], options: [])
        await store.beginRewind(to: "u2", in: id)
        XCTAssertNil(composer.rewind)
        XCTAssertNotNil(composer.notice)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(written.last, "\u{1B}")
    }

    func testRewindWaitsForClaudeToFinish() async {
        loadChat()
        terminals.apply(.statusChanged(id, .working))
        XCTAssertFalse(store.canRewind(id))
        await store.beginRewind(to: "u2", in: id)
        XCTAssertEqual(written, [])
        XCTAssertNotNil(composer.notice)
    }
}
