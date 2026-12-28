import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Bağımsız incelemenin küçük bulguları: yazılamayan seçimin bildirimi, bırakılan
/// alt ajan konuşmasının geç gelen çağrıları ve Codex model seçicisinin terminale
/// dönerken seçimi almaması.
@MainActor
final class TerminalChatStoreFollowUpTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    /// Modeli olmayan katalog: seçim Codex'in kendi ekranında tamamlanır.
    private struct EmptyCatalog: CodexChatCataloging {
        func models(codexHome: String?) async -> [CodexModel] { [] }
        func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill] { [] }
    }

    private func start(_ provider: AgentProvider, screens: FakeTerminalScreens? = nil) {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        id = spawn(provider)
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), screens: screens, codexCatalog: EmptyCatalog()
        )
        store.toggle(id)
    }

    private func spawn(_ provider: AgentProvider) -> TerminalID {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: provider == .claude ? UUID().uuidString : nil,
            codexSessionID: provider == .codex ? UUID().uuidString : nil,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        return meta.id
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }

    // MARK: - Yazılamayan seçimin bildirimi

    /// Gönderim eski bildirimi silip neden yazmadan dönebilir; seçim yine sessiz kalmaz.
    func testAClearedOldNoticeStillGetsTheReason() {
        start(.claude)
        composer.notice = nil

        store.notePickNotSent("model", in: id, unless: "eski bir bildirim")

        XCTAssertEqual(composer.notice, "Claude wasn't ready, so the model wasn't changed — pick it again when it's idle.")
    }

    func testAnUntouchedOldNoticeIsReplacedByTheReason() {
        start(.claude)
        composer.notice = "eski bir bildirim"

        store.notePickNotSent("effort", in: id, unless: "eski bir bildirim")

        XCTAssertEqual(composer.notice, "Claude wasn't ready, so the effort wasn't changed — pick it again when it's idle.")
    }

    func testTheSendersOwnReasonIsNotOverwritten() {
        start(.claude)
        composer.notice = "Claude isn't running in this terminal — the command wasn't sent."

        store.notePickNotSent("model", in: id, unless: "eski bir bildirim")

        XCTAssertEqual(composer.notice, "Claude isn't running in this terminal — the command wasn't sent.")
    }

    // MARK: - Bırakılan alt ajan konuşması

    /// Kaybolan alt ajan görünümünün geç gelen çağrıları kayıt açmaz;
    /// `pruneClosedTerminals` bu kimlikleri budamadığı için kalıcı olurlardı.
    func testLateCallsDoNotReopenRecordsForADroppedSubagentConversation() throws {
        start(.claude)
        store.openSubagent("agent-1", in: id)
        let thread = try XCTUnwrap(store.reader(for: id).subagentPath.last)
        store.setPinnedToBottom(false, for: thread.id)
        _ = store.disclosures(for: thread.id)

        store.toggle(id)

        XCTAssertNil(store.session(for: thread.id))
        store.setPinnedToBottom(false, for: thread.id)
        store.setWatching(false, by: UUID(), in: thread.id)
        let disclosures = store.disclosures(for: thread.id)
        let documents = store.documents(for: thread.id)

        XCTAssertNil(store.pinnedToBottom[thread.id])
        XCTAssertNil(store.readers[thread.id])
        XCTAssertNil(store.disclosureStates[thread.id])
        XCTAssertFalse(disclosures === store.disclosures(for: thread.id))
        XCTAssertFalse(documents === store.documents(for: thread.id))
    }

    /// Aynı ajan yeniden açılınca yeni bir konuşma (yeni kimlik) kurulur ve çalışır.
    func testReopeningTheSameSubagentStartsAFreshConversation() throws {
        start(.claude)
        store.openSubagent("agent-1", in: id)
        let first = try XCTUnwrap(store.reader(for: id).subagentPath.last)
        store.toggle(id)
        store.toggle(id)

        store.openSubagent("agent-1", in: id)

        let second = try XCTUnwrap(store.reader(for: id).subagentPath.last)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertNotNil(store.session(for: second.id))
        store.setPinnedToBottom(false, for: second.id)
        XCTAssertEqual(store.pinnedToBottom[second.id], false)
    }

    // MARK: - Codex model seçicisi terminale dönerken

    private func startCodexWithTUI() async -> FakeCodexTUI {
        let tui = FakeCodexTUI()
        let screens = FakeTerminalScreens()
        screens.onReadStyled = { _ in tui.screen() }
        start(.codex, screens: screens)
        service.onWrite = { _, keys in tui.receive(keys) }
        for _ in 0..<50 { await Task.yield() }
        return tui
    }

    /// Komut yazılırken kullanıcı başka karta geçtiyse seçim ve klavye ondan alınmaz.
    func testOpeningCodexsOwnPickerDoesNotStealTheSelection() async {
        let tui = await startCodexWithTUI()
        let other = spawn(.claude)
        XCTAssertEqual(terminals.activeTerminalID, other)

        let isSent = await store.pickModel("gpt-6-sol", in: id)

        XCTAssertTrue(isSent)
        XCTAssertEqual(tui.surface, .models, "seçici Codex'in ekranında açıldı")
        XCTAssertFalse(store.isOpen(id), "seçim terminalde tamamlanır")
        XCTAssertEqual(terminals.activeTerminalID, other, "seçim kullanıcının olduğu kartta kalır")
        XCTAssertEqual(service.focusCalls.last, other)
    }

    func testOpeningCodexsOwnPickerOnTheSelectedCardFocusesItsTerminal() async {
        _ = await startCodexWithTUI()

        let isSent = await store.pickModel("gpt-6-sol", in: id)

        XCTAssertTrue(isSent)
        XCTAssertFalse(store.isOpen(id))
        XCTAssertEqual(terminals.activeTerminalID, id)
        XCTAssertEqual(service.focusCalls.last, id)
    }
}
