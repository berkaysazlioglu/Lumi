import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Karar 215 yazma güvenliği: hub'daki ajana karttan verilen çok adımlı cevap. Bir
/// adımı hub yazmadıysa ya da yazdığı bilinmiyorsa arkasındakiler gitmez — rakamı
/// almamış bir menüye giden Enter varsayılanı (`Yes`) seçerdi.
@MainActor
final class TerminalChatHubAnswerTests: XCTestCase {
    private var terminals: TerminalListStore!
    private var service: RemoteHubTerminalService!
    private var hub: FakeHubTerminal!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    private static let feedback = "önce testleri yaz"
    private static let paste = PromptInjection.encodePaste(feedback)

    override func setUp() async throws { start(.claude) }

    private func start(_ provider: AgentProvider) {
        let hub = FakeHubTerminal(provider == .claude ? ClaudeScreens.prompt("") : CodexScreens.idle, provider: provider)
        self.hub = hub
        service = RemoteHubTerminalService(
            write: { _, text in try hub.write(text) }, isAgentInForeground: { _, _ in true }, kill: { _ in })
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        scheduler = RecordingScheduler()
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler, screens: hub
        )
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: provider == .claude ? "sid" : nil, codexSessionID: provider == .codex ? "tid" : nil,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        store.toggle(id)
    }

    // MARK: - Yardımcılar

    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func onSleep(_ body: @escaping @MainActor () -> Void) {
        scheduler.onSleep = { await body() }
    }

    private func waitUntil(_ message: String, _ condition: () -> Bool) async {
        for _ in 0..<2_000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), message)
    }

    private func hook(_ tool: String, _ input: String, kind: AgentHookEventKind = .permissionRequest, provider: AgentProvider = .claude) {
        store.noteHook(AgentHookEvent(
            provider: provider, terminalID: id, kind: kind, sessionID: "tid", toolName: tool, toolInput: input,
            transcriptPath: "/r.jsonl"
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
    }

    private static func menu(_ command: String, marked: Int = 1) -> TerminalScreen {
        let options = ["Yes", "Yes, and always allow", "Tell Claude what to change"].enumerated().map { index, label in
            "\(index + 1 == marked ? " ❯" : "  ") \(index + 1). \(label)"
        }
        return TerminalScreenFixture.screen(
            ([String(repeating: "─", count: 100), " Bash command", " " + command, " Do you want to proceed?"]
                + options + [" esc to cancel‸"]).joined(separator: "\n"))
    }

    /// `ls` izni ekranda ve kartta.
    private func askPermission() {
        hook("Bash", #"{"command":"ls"}"#)
        hub.show(Self.menu("ls"))
        store.refreshDecision(id)
    }

    private func option(_ number: Int) throws -> TerminalScreenMenu.Option {
        try XCTUnwrap(composer.decisionMenu?.options.first { $0.number == number })
    }

    private func assertCardIsAnswerable(_ message: String = "", line: UInt = #line) {
        XCTAssertFalse(composer.isAnswering, "kart yeniden cevaplanabilir \(message)", line: line)
        XCTAssertFalse(composer.isTypingAnswer, "kart ekranı izliyor \(message)", line: line)
        XCTAssertEqual(store.composerAvailability(id), .awaitingDecision, "kart açık \(message)", line: line)
    }

    private var refusal: String {
        "The hub didn't type this — Claude's screen there isn't what Lumi was showing. Check it and answer again."
    }

    // MARK: - Metin isteyen seçenek (Claude)

    /// Bulgunun senaryosu: hub'ın menüsü ayna gecikmesi içinde değişti, rakam
    /// reddedildi; adım arası beklemede ayna yetişir ve sonraki yazımlar hub'ın yeni
    /// menüsüne UYAR. Eskiden yapıştırma ve Enter yazılıp `Yes` seçiliyordu.
    func testNothingFollowsADigitTheHubRefused() async throws {
        askPermission()
        hub.live = Self.menu("rm -rf build")
        onSleep { [self] in hub.sync() }

        await store.answer(try option(3), text: Self.feedback, in: id)

        XCTAssertEqual(hub.sent, ["3"], "yapıştırma ve Enter hiç yola çıkmadı")
        XCTAssertEqual(hub.written, [])
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()

        hub.sync()
        store.refreshDecision(id)
        await store.answer(try option(1), in: id)
        XCTAssertEqual(hub.written, ["1"], "kart yeni ekranla cevaplanır")
        XCTAssertNil(composer.notice)
    }

    func testAnAcceptedAnswerIsTypedAsBefore() async throws {
        askPermission()
        hub.onWritten = { [self] in if $0 == "3" { hub.show(Self.menu("ls", marked: 3)) } }

        await store.answer(try option(3), text: Self.feedback, in: id)

        XCTAssertEqual(hub.written, ["3", Self.paste, "\r"])
        XCTAssertEqual(scheduler.sleeps, [TerminalChatStore.answerStep, TerminalChatStore.answerStep], "adım araları değişmedi")
        XCTAssertNil(composer.notice)
        XCTAssertTrue(composer.isAnswering, "ekran ilerleyene dek ikinci cevap yazılmaz")
    }

    func testEnterDoesNotFollowARefusedPaste() async throws {
        askPermission()
        hub.verdict = { $0 == Self.paste ? .refused(RemoteChatError.screenChanged) : nil }

        await store.answer(try option(3), text: Self.feedback, in: id)

        XCTAssertEqual(hub.sent, ["3", Self.paste])
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()
    }

    /// Hükmü bilinmeyen rakamın arkasından da yazılmaz.
    func testNothingFollowsADigitWithoutAVerdict() async throws {
        askPermission()
        hub.verdict = { _ in .unanswered }

        await store.answer(try option(3), text: Self.feedback, in: id)

        XCTAssertEqual(hub.sent, ["3"])
        XCTAssertEqual(composer.notice, RemoteWriteVerdict.unconfirmedAnswerNotice)
        assertCardIsAnswerable()

        hub.verdict = nil
        await store.answer(try option(3), text: Self.feedback, in: id)
        XCTAssertEqual(hub.written, ["3", Self.paste, "\r"])
        XCTAssertNil(composer.notice)
    }

    /// Ayna hazır değil: yazım hiç yola çıkmaz, kart beş saniye asılı kalmaz.
    func testAnAnswerThatNeverLeftReopensTheCard() async throws {
        askPermission()
        hub.onSent = { [self] _ in hub.mirror = nil }

        await store.answer(try option(3), text: Self.feedback, in: id)

        XCTAssertEqual(hub.sent, ["3"], "bağlantı rakamdan sonra koptu")
        XCTAssertEqual(composer.notice, RemoteWriteVerdict.unseenNotice(agent: "Claude"))
        XCTAssertFalse(composer.isAnswering)
    }

    // MARK: - Tek adımlı cevap

    func testARefusedDigitReopensTheCardWithTheReason() async throws {
        askPermission()
        hub.live = Self.menu("rm -rf build")

        await store.answer(try option(1), in: id)

        XCTAssertEqual(hub.written, [])
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()
        XCTAssertEqual(composer.pendingDecisions.count, 1)
    }

    func testARefusedRejectionSaysSo() async throws {
        hook("Bash", #"{"command":"touch demo.txt"}"#)
        hub.show(ClaudeScreens.permission())
        store.refreshDecision(id)
        hub.live = ClaudeScreens.permission("rm -rf build")

        await store.answer(try option(3), in: id)

        XCTAssertEqual(hub.sent, ["\u{1B}"])
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()
    }

    /// Arkasından bir şey yazılmayacak: hükmü bildirmeyen hub'da sonucu ekran söyler.
    func testASingleDigitWithoutAVerdictIsLeftToTheScreen() async throws {
        askPermission()
        hub.verdict = { _ in .unanswered }

        await store.answer(try option(1), in: id)

        XCTAssertEqual(hub.sent, ["1"])
        XCTAssertNil(composer.notice)
        XCTAssertTrue(composer.isAnswering)
    }

    /// Görünüm hüküm beklenirken de ekranı okur: ilerlemiş ekran "karttan
    /// cevaplandı" sayılıp hâlâ bekleyen karar düşürülmez.
    func testTheDecisionSurvivesWhileTheVerdictIsPending() async throws {
        askPermission()
        hub.live = Self.menu("rm -rf build")
        hub.onSent = { [self] _ in
            hub.sync()
            store.refreshDecision(id)
        }

        await store.answer(try option(1), in: id)

        XCTAssertEqual(composer.pendingDecisions.count, 1, "reddedilen cevap kararı kapatmaz")
        XCTAssertEqual(composer.notice, refusal)
    }

    /// Önceki akışın (izin modu) reddi bu cevaba yazılmaz.
    func testAnEarlierRefusalIsNotBlamedOnTheAnswer() async throws {
        hub.verdict = { _ in .refused(RemoteChatError.screenChanged) }
        terminals.write(keys: TerminalChatStore.backTab, to: id)
        await waitUntil("yazım gitmedi") { hub.sent.count == 1 }
        hub.verdict = nil
        askPermission()

        await store.answer(try option(1), in: id)

        XCTAssertEqual(hub.written, ["1"])
        XCTAssertNil(composer.notice)
        XCTAssertTrue(composer.isAnswering)
    }

    func testARefusedDismissReopensTheCard() async {
        askQuestions()
        hub.live = Self.menu("rm -rf build")

        store.dismissDecision(id)
        XCTAssertTrue(composer.isAnswering)
        await waitUntil("kart açılmadı") { !composer.isAnswering }

        XCTAssertEqual(hub.sent, ["\u{1B}"])
        XCTAssertEqual(hub.written, [])
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()
    }

    // MARK: - Sorular (Claude)

    private static func question(checked: Set<Int> = [], marked: Int = 1) -> TerminalScreen {
        let options = ["A", "B", "Type something"].enumerated().map { index, label in
            "\(index + 1 == marked ? "❯" : " ") \(index + 1). [\(checked.contains(index + 1) ? "✔" : " ")] \(label)"
        }
        return TerminalScreenFixture.screen(
            ([String(repeating: "─", count: 100), " ☐ Meyve  ✔ Submit", "", "Meyve?", ""] + options
                + ["", "Enter to select · esc to cancel‸"]).joined(separator: "\n"))
    }

    private func askQuestions() {
        hook("AskUserQuestion", #"{"questions":[{"question":"Meyve?","multiSelect":true,"options":[{"label":"A"},{"label":"B"}]}]}"#, kind: .preToolUse)
        hub.show(Self.question())
        store.refreshDecision(id)
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 0, multiSelect: true).toggling(question: 0, option: 1, multiSelect: true)
    }

    private static let next = "\u{1B}[C"

    /// Basılan rakamın kutusunu işaretleyen soru ekranı.
    private func playQuestion() {
        var checked: Set<Int> = []
        hub.onWritten = { [self] keys in
            guard let number = Int(keys) else { return }
            checked.formSymmetricDifference([number])
            hub.show(Self.question(checked: checked, marked: number))
        }
    }

    func testAcceptedQuestionAnswersAreTypedToTheEnd() async {
        askQuestions()
        playQuestion()
        // Görünümün yoklaması tuşların arasına girer.
        onSleep { [self] in store.refreshDecision(id) }

        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, ["1", "2", Self.next, "\r"])
        XCTAssertNil(composer.notice)
    }

    func testQuestionKeysStopAtTheFirstRefusal() async {
        askQuestions()
        playQuestion()
        hub.verdict = { $0 == "2" ? .refused(RemoteChatError.screenChanged) : nil }

        await store.answerQuestions(id)

        XCTAssertEqual(hub.sent, ["1", "2"], "Enter yarım cevabı göndermez")
        XCTAssertEqual(composer.notice, refusal)
        assertCardIsAnswerable()
        XCTAssertEqual(composer.questionDraft.selections[0], [0, 1], "seçimler kartta durur")
    }

    /// `1` kutuyu işaretledi, sonra akış durdu. Baştan yazmak `1`'i geri alıp yanlış
    /// cevabı gönderirdi; ekran başladığı hâle dönmedikçe yazılmaz.
    func testAPartlyTypedAnswerIsNotTypedAgainOnTop() async {
        askQuestions()
        playQuestion()
        hub.verdict = { $0 == "2" ? .refused(RemoteChatError.screenChanged) : nil }
        await store.answerQuestions(id)
        hub.verdict = nil

        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, ["1"])
        XCTAssertEqual(composer.notice, TerminalChatStore.partlyAnsweredNotice)
        assertCardIsAnswerable()

        hub.show(Self.question())
        await store.answerQuestions(id)
        XCTAssertEqual(hub.written, ["1", "1", "2", Self.next, "\r"], "kutular temizlendi: baştan yazılır")
        XCTAssertNil(composer.notice)
    }

    /// İlk tuş reddedildiyse hiçbir şey yazılmamıştır: ekran değişmiş olsa da cevap baştan yazılır.
    func testARefusedFirstKeyLeavesTheQuestionAnswerable() async {
        askQuestions()
        hub.verdict = { _ in .refused(RemoteChatError.screenChanged) }
        await store.answerQuestions(id)
        XCTAssertEqual(hub.sent, ["1"])
        hub.verdict = nil
        hub.show(Self.question(marked: 2))
        playQuestion()

        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, ["1", "2", Self.next, "\r"])
        XCTAssertNil(composer.notice)
    }

    /// Aynı soru sonraki turda yeniden sorulursa eski deneme onu kilitlemez.
    func testTheSameQuestionAskedAgainStartsClean() async {
        askQuestions()
        playQuestion()
        hub.verdict = { $0 == "2" ? .refused(RemoteChatError.screenChanged) : nil }
        await store.answerQuestions(id)
        hub.verdict = nil
        store.noteHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stop))
        XCTAssertEqual(composer.pendingDecisions, [])

        askQuestions()
        hub.show(Self.question(marked: 2))
        playQuestion()
        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, ["1", "1", "2", Self.next, "\r"])
    }

    // MARK: - Codex

    private func openCodexApproval() {
        start(.codex)
        hook("Bash", #"{"command":"touch demo.txt","sandbox_permissions":"x"}"#, provider: .codex)
        hub.show(CodexScreens.approval())
        store.refreshDecision(id)
    }

    func testARefusedCodexApprovalReopensTheCard() async throws {
        openCodexApproval()
        hub.live = CodexScreens.approval(command: "rm -rf build")

        await store.answer(try option(1), in: id)

        XCTAssertEqual(hub.written, [])
        XCTAssertEqual(composer.notice, refusal.replacingOccurrences(of: "Claude", with: "Codex"))
        assertCardIsAnswerable()
    }

    /// Hook'suz menü (plan onayı): rakam tek adımdır, reddi kartta görünür.
    func testARefusedCodexPlanAnswerKeepsThePlanCard() async throws {
        start(.codex)
        store.noteHook(AgentHookEvent(provider: .codex, terminalID: id, kind: .stop, sessionID: "tid", transcriptPath: "/r.jsonl"))
        hub.show(CodexScreens.planMenu)
        store.refreshDecision(id)
        hub.verdict = { _ in .refused(RemoteChatError.screenChanged) }

        await store.answer(try option(1), in: id)

        XCTAssertEqual(hub.sent, ["1"])
        XCTAssertEqual(composer.notice, refusal.replacingOccurrences(of: "Claude", with: "Codex"))
        XCTAssertEqual(composer.decisionMenu?.title, "Implement this plan?")
        assertCardIsAnswerable()
    }

    /// Onayı hub'a yazılmamış tam erişim seçilmiş gibi gösterilmez, ekran da kapatılmaz.
    func testAnUnconfirmedFullAccessIsNotShownAsPicked() async throws {
        for verdict in [RemoteWriteVerdict.refused(RemoteChatError.screenChanged), .unanswered] {
            start(.codex)
            hub.show(CodexScreens.fullAccessWarning)
            composer.pendingPermission = .fullAccess
            store.setScreenMenuOpen(true, for: id)
            store.refreshDecision(id)
            hub.verdict = { _ in verdict }

            await store.answer(try option(1), in: id)

            XCTAssertEqual(hub.sent, ["1"], "Esc gitmedi: \(verdict)")
            XCTAssertNil(composer.pickedPermission, "\(verdict)")
            XCTAssertNotNil(composer.notice)
            XCTAssertFalse(composer.isAnswering)
        }
    }

    private func askCodexQuestions() -> FakeCodexTUI {
        start(.codex)
        let tui = FakeCodexTUI()
        tui.surface = .question(0)
        hook("request_user_input", #"{"questions":[{"question":"Which scope should I use?","options":[{"label":"Small"},{"label":"Large"}]},{"question":"Which name fits?","options":[{"label":"Alpha"},{"label":"Beta"}]}]}"#, kind: .preToolUse, provider: .codex)
        hub.show(tui.screen())
        hub.onWritten = { [self] in
            tui.receive($0)
            hub.show(tui.screen())
        }
        store.refreshDecision(id)
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 1, multiSelect: false).withText("Gamma", question: 1)
        return tui
    }

    func testAcceptedCodexAnswersAreTypedToTheEnd() async {
        let tui = askCodexQuestions()

        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, ["2", "\u{1B}[A", "\t", PromptInjection.encodePaste("Gamma"), "\r"])
        XCTAssertEqual(tui.surface, .composer)
        XCTAssertNil(composer.notice)
    }

    func testCodexQuestionKeysStopAtAStepTheHubDidNotConfirm() async {
        for verdict in [RemoteWriteVerdict.refused(RemoteChatError.screenChanged), .unanswered] {
            let tui = askCodexQuestions()
            hub.verdict = { $0 == PromptInjection.encodePaste("Gamma") ? verdict : nil }

            await store.answerQuestions(id)

            XCTAssertEqual(hub.written, ["2", "\u{1B}[A", "\t"], "\(verdict)")
            XCTAssertEqual(hub.sent.last, PromptInjection.encodePaste("Gamma"), "Enter gitmedi: \(verdict)")
            XCTAssertEqual(tui.surface, .question(1))
            XCTAssertNotNil(composer.notice)
            assertCardIsAnswerable("\(verdict)")
        }
    }

    /// Codex'te ok tuşları görelidir: kaymış işaretin üstüne baştan yazılan not
    /// yanlış şıkka düşerdi.
    func testAPartlyTypedCodexAnswerIsNotTypedAgainOnTop() async {
        _ = askCodexQuestions()
        composer.questionDraft = PromptDraft().withText("Gamma", question: 0).toggling(question: 1, option: 0, multiSelect: false)
        hub.verdict = { $0 == "\t" ? .refused(RemoteChatError.screenChanged) : nil }
        await store.answerQuestions(id)
        let typed = hub.written
        XCTAssertFalse(typed.isEmpty)
        hub.verdict = nil
        // Codex'in işareti ilk ↑ ile kaydı.
        hub.show(TerminalScreenFixture.screen(CodexScreens.question(1).lines.map {
            $0.replacingOccurrences(of: "› 1.", with: "  1.").replacingOccurrences(of: "  3.", with: "› 3.")
        }.joined(separator: "\n")))

        await store.answerQuestions(id)

        XCTAssertEqual(hub.written, typed)
        XCTAssertEqual(composer.notice, TerminalChatStore.partlyAnsweredNotice)
    }

    // MARK: - Stop

    private func startTurn(queued: String? = nil) {
        // "Stopping…"in kendi süresi dolmaz: kalkıyorsa hüküm kaldırmıştır.
        scheduler.held = TerminalChatStore.stopTimeout
        terminals.apply(.statusChanged(id, .working))
        guard let queued else { return }
        composer.setDraft(queued)
        store.enqueueDraft(id)
    }

    private var stopRefusal: String { refusal.replacingOccurrences(of: "answer again", with: "press Stop again") }

    /// Esc hub'da basılmadı: "Stopping…" kalkar, kuyruk eskisi gibi sürer.
    func testARefusedStopIsUndoneAndReported() async {
        startTurn(queued: "sıradaki")
        hub.live = ClaudeScreens.permission()

        store.stop(id)
        XCTAssertTrue(composer.isStopping)
        XCTAssertEqual(composer.queue.pause, .stopped)
        await waitUntil("Stop geri alınmadı") { !composer.isStopping }

        XCTAssertEqual(hub.sent, ["\u{1B}"])
        XCTAssertEqual(hub.written, [])
        XCTAssertNil(composer.queue.pause, "tur sürüyor: kuyruk onun bitişini bekler")
        XCTAssertEqual(composer.notice, stopRefusal)
    }

    /// Kuyruk Stop'tan önce başka bir nedenle duruyorduysa öyle kalır.
    func testARefusedStopKeepsAnEarlierPause() async {
        startTurn(queued: "sıradaki")
        store.pauseQueue(id, .failed)
        hub.live = ClaudeScreens.permission()

        store.stop(id)
        await waitUntil("Stop geri alınmadı") { !composer.isStopping }

        XCTAssertEqual(composer.queue.pause, .failed)
    }

    func testAnAcceptedOrUnansweredStopKeepsStopping() async {
        for verdict in [RemoteWriteVerdict.written, .unanswered] {
            start(.claude)
            startTurn(queued: "sıradaki")
            hub.verdict = { _ in verdict }

            store.stop(id)
            await waitUntil("Esc gitmedi") { !hub.sent.isEmpty }
            for _ in 0..<100 { await Task.yield() }

            XCTAssertTrue(composer.isStopping, "sonucu turun haberi söyler: \(verdict)")
            XCTAssertEqual(composer.queue.pause, .stopped)
            XCTAssertNil(composer.notice)
            composer.cancelTasks()
        }
    }

    /// Hüküm beklenirken tur kendi bitti: söylenecek bir şey yok, kuyruk durmuş kalır.
    func testARefusalAfterTheTurnEndedIsNotReported() async {
        startTurn(queued: "sıradaki")
        hub.onSent = { [self] _ in terminals.apply(.statusChanged(id, .waitingUnseen)) }
        hub.verdict = { _ in .refused(RemoteChatError.screenChanged) }

        store.stop(id)
        await waitUntil("Esc gitmedi") { !hub.sent.isEmpty }
        for _ in 0..<100 { await Task.yield() }

        XCTAssertFalse(composer.isStopping)
        XCTAssertEqual(composer.queue.pause, .stopped)
        XCTAssertNil(composer.notice)
    }

    /// Ayna hazır değil: Esc yola hiç çıkmadı.
    func testAStopThatNeverLeftIsUndone() async {
        startTurn()
        hub.mirror = nil

        store.stop(id)
        await waitUntil("Stop geri alınmadı") { !composer.isStopping }

        XCTAssertEqual(hub.sent, [])
        XCTAssertEqual(composer.notice, RemoteWriteVerdict.unseenNotice(agent: "Claude"))
    }

    // MARK: - Mesaj: yapıştırmadan sonra kopan bağlantı

    /// Yapıştırma yazıldı, sonra bağlantı koptu: "gönderiliyor" uzun süre asılı
    /// kalmaz; mesaj birkaç yoklamada taslağa döner.
    func testAMessageGivesUpSoonWhenTheMirrorIsGone() async {
        hub.onWritten = { [self] _ in hub.mirror = nil }
        composer.setDraft("selam")

        await store.send(id)

        XCTAssertEqual(hub.written, [PromptInjection.encodePaste("selam")])
        XCTAssertLessThanOrEqual(scheduler.sleeps.filter { $0 == TerminalChatStore.screenPoll }.count, 10)
        XCTAssertEqual(composer.draft, "selam")
        XCTAssertEqual(composer.notice, RemoteWriteVerdict.unseenNotice(agent: "Claude"))
        XCTAssertFalse(composer.isSending)
    }

    /// Kısa kesinti (yeniden abonelik) mesajı düşürmez.
    func testABriefMirrorGapDoesNotDropTheMessage() async {
        let paste = PromptInjection.encodePaste("selam")
        var polls = 0
        hub.onWritten = { [self] keys in
            hub.live = ClaudeScreens.prompt(keys == paste ? "selam" : "")
            hub.mirror = keys == paste ? nil : hub.live
        }
        onSleep { [self] in
            polls += 1
            if hub.mirror == nil, polls > 3 { hub.mirror = hub.live }
        }
        composer.setDraft("selam")

        await store.send(id)

        XCTAssertEqual(hub.written, [paste, "\r"])
        XCTAssertEqual(composer.draft, "")
        XCTAssertNil(composer.notice)
    }
}
