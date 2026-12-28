import Foundation
import LumiKit
import LumiTestSupport
import LumiWire
import XCTest
@testable import LumiState

/// Karar 214: cevap / alıntı, soru kartının durumu, rakam tuşlarının uykusu,
/// model / effort seçimlerinin toplanması ve Codex'in chat'te açılması.
@MainActor
final class TerminalChatComposerStateTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler()
        )
        terminals.onSpawned = { [weak store] in store?.terminalSpawned($0) }
        id = spawn(.claude, sessionID: "sid")
        store.toggle(id)
    }

    private func spawn(_ provider: AgentProvider, sessionID: String? = nil) -> TerminalID {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: sessionID,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        return meta.id
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var written: [String] { service.writtenTexts.map(\.1) }

    // MARK: - Cevap ve alıntı

    private func loadConversation() {
        store.apply(.snapshot([
            TerminalTranscriptRecord(id: "u1", role: .user, timestamp: nil, parts: [.text("soru")], parentID: "p"),
            TerminalTranscriptRecord(id: "a1", role: .assistant, timestamp: nil, parts: [.text("**cevap**")]),
        ]), to: id)
    }

    func testReplyIsSentInFrontOfTheMessageOnce() async throws {
        loadConversation()
        let answer = try XCTUnwrap(store.session(for: id)?.rawEntries.first { $0.author == .assistant })
        store.reply(to: answer.id, in: id)
        XCTAssertEqual(composer.reply, TerminalChatReply(entryID: answer.id, isOwn: false, agentName: "Claude", excerpt: "cevap"))
        composer.draft = "neden?"
        await store.send(id)
        XCTAssertEqual(written.first, PromptInjection.encodePaste(
            "> Replying to the earlier message from Claude:\n> cevap\n\nneden?"
        ))
        XCTAssertNil(composer.reply)
    }

    func testSlashCommandsLeaveTheReplyForTheNextMessage() async throws {
        loadConversation()
        let question = try XCTUnwrap(store.session(for: id)?.rawEntries.first { $0.author == .user })
        store.reply(to: question.id, in: id)
        composer.draft = "/context"
        await store.send(id)
        XCTAssertEqual(written.first, PromptInjection.encodePaste("/context"))
        XCTAssertEqual(composer.reply?.isOwn, true)
        store.cancelReply(id)
        XCTAssertNil(composer.reply)
    }

    func testFailedSendRestoresTheDraftAndTheReplySeparately() async throws {
        loadConversation()
        let answer = try XCTUnwrap(store.session(for: id)?.rawEntries.first { $0.author == .assistant })
        store.reply(to: answer.id, in: id)
        service.claudeForeground[id] = false
        composer.draft = "neden?"
        await store.send(id)
        XCTAssertEqual(composer.draft, "neden?")
        XCTAssertEqual(composer.reply?.entryID, answer.id)
    }

    func testAddQuoteAppendsBelowTheDraftAndPlacesTheCaret() {
        composer.setDraft("bak")
        store.addQuote("bir\niki", to: id)
        XCTAssertEqual(composer.draft, "bak\n\n> bir\n> iki\n\n")
        XCTAssertEqual(composer.requestedCaret, (composer.draft as NSString).length)
        store.addQuote("  \n ", to: id)
        XCTAssertEqual(composer.draft, "bak\n\n> bir\n> iki\n\n")
    }

    func testDraftReplyAndQueueSurviveTheTerminal() async {
        loadConversation()
        terminals.apply(.statusChanged(id, .working))
        composer.draft = "sırada"
        await store.send(id)
        composer.draft = "yarım"
        store.addAttachments(paths: ["/x.png"], to: id)
        store.toggle(id)
        store.toggle(id)
        XCTAssertEqual(composer.draft, "yarım")
        XCTAssertEqual(composer.attachments.map(\.path), ["/x.png"])
        XCTAssertEqual(composer.queue.messages.map(\.text), ["sırada"])
        XCTAssertEqual(written, [], "görünüm değişimi terminale tek bayt yazmaz")
    }

    // MARK: - Soru kartı

    func testPickingAnOptionParksTheTypedAnswer() {
        composer.typeAnswer("başka", question: 0, multiSelect: false)
        XCTAssertTrue(composer.isAnswered(question: 0))
        composer.pickOption(1, question: 0, multiSelect: false)
        XCTAssertEqual(composer.questionDraft.selections[0], [1])
        XCTAssertEqual(composer.questionDraft.texts[0], "", "gönderilen yalnız şıktır")
        XCTAssertEqual(composer.answerText(question: 0), "başka", "metin alanda soluk durur")
        composer.pickOption(1, question: 0, multiSelect: false)
        XCTAssertFalse(composer.isAnswered(question: 0), "aynı şık seçimi kaldırır")
        composer.typeAnswer("başka!", question: 0, multiSelect: false)
        XCTAssertNil(composer.questionDraft.selections[0])
        XCTAssertEqual(composer.questionDraft.texts[0], "başka!")
    }

    func testMultiSelectKeepsOptionsAndText() {
        composer.pickOption(0, question: 0, multiSelect: true)
        composer.pickOption(2, question: 0, multiSelect: true)
        composer.typeAnswer("ek", question: 0, multiSelect: true)
        XCTAssertEqual(composer.questionDraft.selections[0], [0, 2])
        XCTAssertEqual(composer.questionDraft.texts[0], "ek")
        composer.pickOption(0, question: 0, multiSelect: true)
        XCTAssertEqual(composer.questionDraft.selections[0], [2])
    }

    func testCardStateBelongsToTheShownDecision() {
        composer.decisionMenu = TerminalScreenMenu(title: "a", options: [])
        composer.prompt.isCollapsed = true
        composer.prompt.step = 2
        XCTAssertTrue(composer.prompt.isCollapsed)
        composer.decisionMenu = TerminalScreenMenu(title: "b", options: [])
        XCTAssertFalse(composer.prompt.isCollapsed, "yeni karar açık gelir")
        XCTAssertEqual(composer.prompt.step, 0)
    }

    // MARK: - Rakam tuşları

    func testDigitsSleepAfterTypingUntilTheUserTurnsToTheCard() {
        var keys = TerminalChatPromptKeyGuard()
        let typed = Date()
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: nil))
        XCTAssertFalse(keys.allows(isRepeat: true, lastTypedAt: nil), "basılı tutulan tuş basmaz")
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: typed.addingTimeInterval(2.9)))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: typed.addingTimeInterval(3)))
        keys.engage(now: typed.addingTimeInterval(1))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: typed.addingTimeInterval(1.1)))
        XCTAssertFalse(
            keys.allows(isRepeat: false, lastTypedAt: typed.addingTimeInterval(2), now: typed.addingTimeInterval(2.5)),
            "sonradan yeniden yazıldı"
        )
    }

    func testOnlyUserTypingWakesTheGuard() {
        composer.setDraft("geri konan")
        XCTAssertNil(composer.lastTypedAt)
        composer.type("geri konan")
        XCTAssertNil(composer.lastTypedAt, "aynı metin yazım değildir")
        composer.type("geri konan.")
        XCTAssertNotNil(composer.lastTypedAt)
    }

    // MARK: - Model / effort

    func testEffortStepsCollapseIntoOneCommand() async {
        store.sessions[id]?.effort = .low
        XCTAssertTrue(store.stepEffort(by: 1, in: id))
        XCTAssertTrue(store.stepEffort(by: 1, in: id))
        XCTAssertEqual(store.shownEffortID(for: id), ClaudeEffortLevel.high.rawValue, "çubuk hemen gösterir")
        await composer.effortTask?.value
        XCTAssertEqual(written, [PromptInjection.encodePaste("/effort high"), "\r"])
        XCTAssertNil(composer.pickedEffortID)
    }

    func testEffortStopsAtTheEndsAndNeedsAnIdleAgent() async {
        store.sessions[id]?.effort = .low
        XCTAssertTrue(store.stepEffort(by: -1, in: id), "uçta tuş yine tüketilir")
        XCTAssertNil(composer.effortTask)
        terminals.apply(.statusChanged(id, .working))
        XCTAssertFalse(store.stepEffort(by: 1, in: id))
    }

    func testModelPickIsShownUntilTheAgentReportsIt() async {
        store.chooseModel("opus", in: id)
        XCTAssertEqual(store.shownModelID(for: id), "opus")
        await composer.modelTask?.value
        XCTAssertEqual(written, [PromptInjection.encodePaste("/model opus"), "\r"])
    }

    // MARK: - Varsayılan görünüm

    func testCodexOpensInChatOnlyWithItsOwnSetting() {
        store.applyOpensByDefault(true)
        XCTAssertFalse(store.isOpen(spawn(.codex)))
        var preferences = TerminalChatPreferences()
        preferences.opensCodexByDefault = true
        store.applyPreferences(preferences)
        store.applyOpensByDefault(false)
        XCTAssertTrue(store.isOpen(spawn(.codex)), "thread kimliği ilk turn'de gelir")
        XCTAssertFalse(store.isOpen(spawn(.claude, sessionID: "s2")))
    }
}
