import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Yerel terminalde çok tuşlu soru cevabı (karar 211). Görünüm karar kartını 400 ms'de
/// bir ekranla eşitler, tuşlar 350 ms arayla yazılır: yoklama hep tuşların arasına
/// düşer. İlk tuşun değiştirdiği ekran "karttan cevaplandı" sayılıp karar düşüyor,
/// cevap ilk tuştan sonra sessizce duruyordu. Burada her bekleme bir yoklamadır.
@MainActor
final class TerminalChatQuestionTypingTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var screens: FakeTerminalScreens!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!
    private var tui: FakeClaudeQuestions!

    private static let fruit = FakeClaudeQuestions.Question(text: "Meyve?", options: ["A", "B"], isMulti: true)
    private static let color = FakeClaudeQuestions.Question(text: "Renk?", options: ["K", "M"], isMulti: false)

    private func start(_ provider: AgentProvider = .claude) {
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
        store.toggle(id)
    }

    private var written: [String] { service.writtenTexts.map(\.1) }
    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func show(_ screen: TerminalScreen) {
        screens.styled[id] = screen
        screens.lines[id] = screen.lines
    }

    private func onSleep(_ body: @escaping @MainActor () -> Void) {
        scheduler.onSleep = { await body() }
    }

    private func ask(_ questions: [FakeClaudeQuestions.Question]) {
        start()
        let tui = FakeClaudeQuestions(questions)
        self.tui = tui
        service.onWrite = { [self] _, keys in
            tui.receive(keys)
            show(tui.screen())
        }
        let items = questions.map { question in
            let options = question.options.map { #"{"label":"\#($0)"}"# }.joined(separator: ",")
            return #"{"question":"\#(question.text)","multiSelect":\#(question.isMulti),"options":[\#(options)]}"#
        }
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .preToolUse, toolName: "AskUserQuestion",
            toolInput: #"{"questions":[\#(items.joined(separator: ","))]}"#
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
        show(tui.screen())
        store.refreshDecision(id)
        onSleep { [self] in store.refreshDecision(id) }
    }

    private func requestPermission() {
        store.noteHook(AgentHookEvent(
            provider: .claude, terminalID: id, kind: .permissionRequest, toolName: "Bash", toolInput: #"{"command":"touch demo.txt"}"#
        ))
    }

    /// Cevap tamamlandı: bayrak indi ve sıradaki yoklama kartı bugünkü gibi kapatır.
    private func assertClosesAfterTheAnswer(line: UInt = #line) {
        XCTAssertFalse(composer.isTypingAnswer, line: line)
        store.refreshDecision(id)
        XCTAssertNil(composer.decision, "kart kapanır", line: line)
        XCTAssertEqual(composer.pendingDecisions, [], line: line)
        XCTAssertNil(composer.notice, line: line)
    }

    // MARK: - Yoklama tuşların arasında

    func testPollingDoesNotCutAMultiSelectAnswer() async {
        ask([Self.fruit])
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 0, multiSelect: true).toggling(question: 0, option: 1, multiSelect: true)

        await store.answerQuestions(id)

        XCTAssertEqual(tui.submitted, ["Meyve?": ["A", "B"]], "\(written)")
        assertClosesAfterTheAnswer()
    }

    func testPollingDoesNotCutAnswersToSeveralQuestions() async {
        ask([Self.color, Self.fruit])
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 1, multiSelect: false).toggling(question: 1, option: 0, multiSelect: true)

        await store.answerQuestions(id)

        XCTAssertEqual(tui.submitted, ["Renk?": ["M"], "Meyve?": ["A"]], "\(written)")
        assertClosesAfterTheAnswer()
    }

    func testPollingDoesNotCutATypedAnswer() async {
        for questions in [[Self.color], [Self.fruit], [Self.fruit, Self.color]] {
            ask(questions)
            var draft = PromptDraft()
            for index in questions.indices { draft = draft.withText("Mor", question: index) }
            composer.questionDraft = draft

            await store.answerQuestions(id)

            XCTAssertEqual(tui.submitted, Dictionary(uniqueKeysWithValues: questions.map { ($0.text, ["Mor"]) }), "\(written)")
            assertClosesAfterTheAnswer()
        }
    }

    /// Arka planda bekleyen başka bir izin ekrandaki sorunun cevabını kesmez.
    func testAnApprovalWaitingBehindTheQuestionDoesNotCutTheAnswer() async {
        ask([Self.fruit, Self.color])
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 0, multiSelect: true).toggling(question: 1, option: 0, multiSelect: false)
        requestPermission()

        await store.answerQuestions(id)

        XCTAssertEqual(tui.submitted, ["Meyve?": ["A"], "Renk?": ["K"]], "\(written)")
        XCTAssertFalse(composer.isTypingAnswer)
    }

    // MARK: - Soru ekrandan kalktıysa kalan tuşlar yazılmaz

    private func answerFruit(afterFirstKey change: @escaping @MainActor () -> Void) async {
        ask([Self.fruit])
        composer.questionDraft = PromptDraft()
            .toggling(question: 0, option: 0, multiSelect: true).toggling(question: 0, option: 1, multiSelect: true)
        onSleep { [self] in
            if written.count == 1 { change() }
            store.refreshDecision(id)
        }
        await store.answerQuestions(id)
    }

    /// Soru terminalden cevaplandı ama kapanış haberi daha gelmedi: tuşlar kutuya düşerdi.
    func testKeysStopWhenTheQuestionWasAnsweredInTheTerminal() async {
        await answerFruit { [self] in show(ClaudeScreens.prompt("")) }

        XCTAssertEqual(written, ["1"])
        XCTAssertFalse(composer.isTypingAnswer)
    }

    /// Yerine bir izin menüsü çizildi: Enter onu onaylardı.
    func testKeysStopWhenAnApprovalReplacesTheQuestion() async {
        await answerFruit { [self] in
            requestPermission()
            show(ClaudeScreens.permission())
        }

        XCTAssertEqual(written, ["1"])
        XCTAssertFalse(composer.isTypingAnswer)
        store.refreshDecision(id)
        guard case .approval(let approval)? = composer.decision?.content else { return XCTFail("izin kartı yok") }
        XCTAssertEqual(approval.detail, "touch demo.txt")
    }

    /// Kullanıcı terminalde yazmaya başladı: rakamlar onun metnine karışırdı.
    func testKeysStopWhenTheTerminalPromptGetsText() async {
        await answerFruit { [self] in
            screens.styled[id] = nil
            screens.lines[id] = tui.screen().lines + [" Send or clear your message to answer", "❯ yarım"]
        }

        XCTAssertEqual(written, ["1"])
        XCTAssertFalse(composer.isTypingAnswer)
    }

    func testTheFlagDropsWhenTheTurnEndsOrTheTerminalCloses() async {
        for event in [TerminalEvent.awaitingDecisionChanged(TerminalID(), false), .exited(TerminalID(), code: 0)] {
            var typing: TerminalChatComposer?
            await answerFruit { [self] in
                typing = composer
                if case .exited = event {
                    terminals.apply(.exited(id, code: 0))
                } else {
                    store.noteHook(AgentHookEvent(provider: .claude, terminalID: id, kind: .stop))
                    terminals.apply(.awaitingDecisionChanged(id, false))
                }
            }

            XCTAssertEqual(written, ["1"], "\(event)")
            XCTAssertEqual(typing?.isTypingAnswer, false, "\(event)")
        }
    }

    // MARK: - Codex

    /// Codex'te yarış yoktur: yazım boyunca kart ekranı izlemez ve her tuştan önce
    /// sorunun kendisi okunur.
    func testPollingDoesNotCutACodexAnswer() async {
        start(.codex)
        let codex = FakeCodexTUI()
        codex.surface = .question(0)
        screens.onReadStyled = { _ in codex.screen() }
        service.onWrite = { _, keys in codex.receive(keys) }
        store.noteHook(AgentHookEvent(
            provider: .codex, terminalID: id, kind: .preToolUse, sessionID: "tid", toolName: "request_user_input",
            toolInput: #"{"questions":[{"question":"Which scope should I use?","options":[{"label":"Small"},{"label":"Large"}]},{"question":"Which name fits?","options":[{"label":"Alpha"},{"label":"Beta"}]}]}"#,
            transcriptPath: "/r.jsonl"
        ))
        terminals.apply(.awaitingDecisionChanged(id, true))
        store.refreshDecision(id)
        onSleep { [self] in store.refreshDecision(id) }
        composer.questionDraft = PromptDraft().toggling(question: 0, option: 1, multiSelect: false).withText("Gamma", question: 1)

        await store.answerQuestions(id)

        XCTAssertEqual(written, ["2", "\u{1B}[A", "\t", PromptInjection.encodePaste("Gamma"), "\r"])
        XCTAssertEqual(codex.surface, .composer)
        XCTAssertFalse(composer.isTypingAnswer)
        XCTAssertNil(composer.notice)
    }
}

/// `AskUserQuestion` ekranının tuşlara tepkisi (`buildAskAnswerKeys`'in kuralları):
/// rakam seçer ya da işaretler, `→` sonraki sekme, son sekme gönderim onayı.
/// Ekranın yerleşimi uydurmadır; ayrıştırılan kısmı (`❯ 1.` menüsü, soru metni) gerçektir.
@MainActor
final class FakeClaudeQuestions {
    struct Question {
        let text: String
        let options: [String]
        let isMulti: Bool
    }

    private let questions: [Question]
    private var tab = 0
    private var picked: [Int: Set<Int>] = [:]
    private var typed: [Int: String] = [:]
    private var isTyping = false
    /// Serbest metinden sonra imleç `Next` satırında: ikinci Enter ilerletir.
    private var isOnNext = false
    private var mark = 1
    private(set) var submitted: [String: [String]]?

    init(_ questions: [Question]) { self.questions = questions }

    func receive(_ keys: String) {
        guard submitted == nil else { return }
        guard questions.indices.contains(tab) else {
            if keys == "\r" { submit() }
            return
        }
        let question = questions[tab]
        if keys.hasPrefix(PromptInjection.pasteStart) {
            guard isTyping else { return }
            typed[tab, default: ""] += keys.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)
        } else if let number = Int(keys), !isTyping {
            mark = number
            if number == question.options.count + 1 {
                isTyping = true
            } else if question.isMulti {
                picked[tab, default: []].formSymmetricDifference([number])
            } else {
                picked[tab] = [number]
                advance()
            }
        } else if keys == "\r", isTyping {
            isTyping = false
            if question.isMulti { isOnNext = true } else { advance() }
        } else if (keys == "\r" && isOnNext) || (keys == "\u{1B}[C" && !isTyping && !isOnNext) {
            advance()
        }
    }

    private func advance() {
        (isTyping, isOnNext, mark) = (false, false, 1)
        tab += 1
        if questions.count == 1, !questions[0].isMulti || typed[0] != nil { submit() }
    }

    private func submit() {
        submitted = Dictionary(uniqueKeysWithValues: questions.enumerated().map { ($1.text, answers($0)) })
    }

    private func answers(_ index: Int) -> [String] {
        (picked[index] ?? []).sorted().map { questions[index].options[$0 - 1] } + [typed[index]].compactMap { $0 }
    }

    func screen() -> TerminalScreen {
        guard submitted == nil else { return ClaudeScreens.prompt("") }
        let rule = String(repeating: "─", count: 100)
        guard questions.indices.contains(tab) else {
            let review = questions.enumerated().map { " ● \($1.text) → \(answers($0).joined(separator: ", "))" }
            return TerminalScreenFixture.screen(([rule, " Review your answers"] + review
                + [" Ready to submit your answers?", "❯ 1. Submit answers", "  2. Cancel", " esc to cancel‸"]).joined(separator: "\n"))
        }
        let question = questions[tab]
        let options = question.options.enumerated().map { index, label in
            question.isMulti ? "[\(picked[tab]?.contains(index + 1) == true ? "✔" : " ")] \(label)" : label
        } + [typed[tab] ?? "Type something"]
        let rows = options.enumerated().map { "\($0 + 1 == mark ? "❯" : " ") \($0 + 1). \($1)" }
        return TerminalScreenFixture.screen(
            ([rule, " ☐ Q\(tab + 1)  ✔ Submit", question.text] + rows + ["", " Enter to select · esc to cancel‸"]).joined(separator: "\n"))
    }
}
