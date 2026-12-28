import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Sohbetin yaşam döngüsü: terminal kapanınca bırakılanlar, konuşma değişince
/// sıfırlananlar ve chat'in kendi kararıyla terminale dönüşünün seçime dokunmaması.
@MainActor
final class TerminalChatLifecycleTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        scheduler = RecordingScheduler()
        scheduler.held = TerminalChatStore.turnStartTimeout
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: [.snapshot([text("u1", .user, "merhaba"), text("a1", .assistant, "selam")])]),
            terminals: terminals, images: FakeTerminalChatImages(), scheduler: scheduler
        )
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        id = spawn("sid").id
        store.toggle(id)
    }

    private func spawn(_ sessionID: String, provider: AgentProvider = .claude) -> TerminalMeta {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: provider == .claude ? sessionID : nil, codexSessionID: provider == .codex ? sessionID : nil,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        return meta
    }

    private func text(_ id: String, _ role: TerminalTranscriptRecord.Role, _ text: String) -> TerminalTranscriptRecord {
        TerminalTranscriptRecord(id: id, role: role, timestamp: nil, parts: [.text(text)])
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var sent: [String] {
        service.writtenTexts.map(\.1).filter { $0.hasPrefix(PromptInjection.pasteStart) }
            .map { String($0.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)) }
    }

    private func settle() async {
        while !scheduler.isHolding,
              composer.queueTask != nil || composer.isSending || composer.queue.messages.contains(where: { $0.state == .sending }) {
            await Task.yield()
        }
    }

    private func queueWhileWorking(_ text: String) async {
        terminals.apply(.statusChanged(id, .working))
        composer.setDraft(text)
        await store.send(id)
    }

    // MARK: - Chat'in kendi kararıyla terminale dönüş

    /// Kuyruktan giden `/config` chat'i terminale çevirir ama kullanıcı başka
    /// bir kartta yazıyorsa seçimi ve klavyeyi ondan almaz.
    func testAQueuedScreenCommandDoesNotStealTheSelection() async {
        await queueWhileWorking("/config")
        let other = spawn("other")
        XCTAssertEqual(terminals.activeTerminalID, other.id)

        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()

        XCTAssertEqual(sent, ["/config"])
        XCTAssertFalse(store.isOpen(id), "ekran terminalde sürer")
        XCTAssertEqual(terminals.activeTerminalID, other.id, "seçim kullanıcının olduğu kartta kalır")
        XCTAssertEqual(service.focusCalls.last, other.id, "klavye de")
    }

    func testTheSameCommandOnTheSelectedCardHandsTheKeyboardToItsTerminal() async {
        await queueWhileWorking("/config")
        let focusesBefore = service.focusCalls.count

        terminals.apply(.statusChanged(id, .waitingUnseen))
        await settle()

        XCTAssertFalse(store.isOpen(id))
        XCTAssertEqual(terminals.activeTerminalID, id)
        XCTAssertGreaterThan(service.focusCalls.count, focusesBefore, "klavye terminale döner")
        XCTAssertEqual(service.focusCalls.last, id)
    }

    /// Header düğmesi kullanıcının kararıdır: kartı seçmeye devam eder.
    func testTheHeaderButtonStillSelectsTheCard() {
        let other = spawn("other")
        XCTAssertEqual(terminals.activeTerminalID, other.id)

        store.toggle(id)

        XCTAssertFalse(store.isOpen(id))
        XCTAssertEqual(terminals.activeTerminalID, id)
    }

    // MARK: - Terminal kapanınca

    func testClosingTheTerminalReleasesEveryTrace() async {
        await store.follow(id, .claude("sid", in: "/repo"))
        _ = store.documents(for: id)
        _ = store.disclosures(for: id)
        store.setPinnedToBottom(false, for: id)
        store.openSubagent("agent-1", in: id)
        let thread = try? XCTUnwrap(store.reader(for: id).subagentPath.last)
        composer.setDraft("yarım")
        XCTAssertEqual(store.session(for: id)?.rawEntries.count, 2)

        terminals.apply(.exited(id, code: 0))

        XCTAssertNil(store.session(for: id))
        XCTAssertNil(store.transcripts[id])
        XCTAssertNil(store.composers[id])
        XCTAssertNil(store.readers[id])
        XCTAssertNil(store.disclosureStates[id])
        XCTAssertNil(store.pinnedToBottom[id])
        if let thread {
            XCTAssertNil(store.session(for: thread.id), "alt ajan oturumu da bırakılır")
            XCTAssertNil(store.subagentOwners[thread.id])
        }
    }

    func testClosingACodexTerminalDropsItsRolloutPath() {
        let codex = spawn("tid", provider: .codex)
        store.noteHook(AgentHookEvent(
            provider: .codex, terminalID: codex.id, kind: .sessionStart, sessionID: "tid", transcriptPath: "/r.jsonl"
        ))
        XCTAssertNotNil(store.codexTranscriptPaths[codex.id])

        terminals.apply(.exited(codex.id, code: 0))

        XCTAssertNil(store.codexTranscriptPaths[codex.id])
    }

    /// Süren bir gönderim ya da kapanan görünüm, ölü kimliğe yeniden kayıt açmaz.
    func testLateCallsDoNotReopenRecordsForAClosedTerminal() {
        terminals.apply(.exited(id, code: 0))

        composer.setDraft("geç kalan akış")
        store.setWatching(false, by: UUID(), in: id)
        store.setPinnedToBottom(true, for: id)
        let documents = store.documents(for: id)
        let disclosures = store.disclosures(for: id)

        XCTAssertNil(store.composers[id])
        XCTAssertNil(store.readers[id])
        XCTAssertNil(store.pinnedToBottom[id])
        XCTAssertNil(store.disclosureStates[id])
        XCTAssertFalse(documents === store.documents(for: id), "önbellek saklanmaz")
        XCTAssertFalse(disclosures === store.disclosures(for: id))
    }

    func testOtherTerminalsKeepTheirChatWhenOneCloses() async {
        let other = spawn("other")
        store.toggle(other.id)
        store.composer(for: other.id).setDraft("dokunma")

        terminals.apply(.exited(id, code: 0))

        XCTAssertTrue(store.isOpen(other.id))
        XCTAssertEqual(store.composers[other.id]?.draft, "dokunma")
    }

    // MARK: - Konuşma değişince

    private func fillConversationBoundState() async {
        await store.follow(id, .claude("sid", in: "/repo"))
        store.reply(to: "a1", in: id)
        composer.sideThread.exchanges = [.init(id: UUID(), question: "bu ne?", state: .answered("şu"))]
        composer.rewind = .init(
            entryID: "u1", prompt: "merhaba",
            menu: TerminalScreenMenu(title: "Rewind", options: [.init(number: 1, label: "Restore conversation")]), detail: ""
        )
        store.openSubagent("agent-1", in: id)
        store.setPinnedToBottom(false, for: id)
        composer.setDraft("yarım")
    }

    /// `/clear`, `/branch`, yeni oturum: görünüm yeni kimlikle izlemeye başlar.
    func testANewConversationDropsWhatBelongedToTheOldOne() async {
        await fillConversationBoundState()
        XCTAssertNotNil(composer.reply)
        XCTAssertFalse(store.reader(for: id).subagentPath.isEmpty)

        await store.follow(id, .claude("yeni", in: "/repo"))

        XCTAssertNil(composer.reply)
        XCTAssertTrue(composer.sideThread.exchanges.isEmpty, "eski yan sorular yeni konuşmaya bağlam olmaz")
        XCTAssertNil(composer.rewind)
        XCTAssertTrue(store.reader(for: id).subagentPath.isEmpty)
        XCTAssertNil(store.pinnedToBottom[id], "yeni liste dipte açılır")
        XCTAssertEqual(composer.draft, "yarım", "taslak kullanıcınındır")
    }

    func testReopeningTheSameConversationKeepsItsState() async {
        await fillConversationBoundState()
        composer.rewind = nil

        store.toggle(id)
        store.toggle(id)
        await store.follow(id, .claude("sid", in: "/repo"))

        XCTAssertNotNil(composer.reply)
        XCTAssertEqual(composer.sideThread.exchanges.count, 1)
        XCTAssertEqual(composer.draft, "yarım")
    }

    /// Satırlar boşalınca liste yeniden kurulur; eski "yukarıdayım" bildirimi kalmaz.
    func testRestartingTheTranscriptForgetsThePinReport() async {
        await store.follow(id, .claude("sid", in: "/repo"))
        store.setPinnedToBottom(false, for: id)

        store.restartTranscript(id, .claude("sid", in: "/repo"))

        XCTAssertNil(store.pinnedToBottom[id])
    }
}
