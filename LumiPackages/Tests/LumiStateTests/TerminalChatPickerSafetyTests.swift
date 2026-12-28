import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Model / effort seçicileri: Codex'te seçim kullanıcının varsayılanına yazılmaz
/// (karar 214) ve yazılamayan seçim sessizce geri dönmez.
@MainActor
final class TerminalChatPickerSafetyTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var scheduler: RecordingScheduler!
    private var store: TerminalChatStore!
    private var id: TerminalID!

    private struct Catalog: CodexChatCataloging {
        func models(codexHome: String?) async -> [CodexModel] {
            [CodexModel(id: "gpt-6-astra", displayName: "GPT-6-Astra", efforts: ["low", "medium", "high"]),
             CodexModel(id: "gpt-6-sol", displayName: "GPT-6-Sol", efforts: ["low", "medium", "high"])]
        }
        func skills(codexHome: String?, repoPath: String) async -> [TerminalChatSkill] { [] }
    }

    private func start(_ provider: AgentProvider, screens: FakeTerminalScreens? = nil) {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        scheduler = RecordingScheduler()
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: provider == .claude ? "sid" : nil, codexSessionID: provider == .codex ? "t1" : nil,
            launchedClaudeDirectly: provider == .claude, provider: provider
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        store = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: scheduler, screens: screens, codexCatalog: Catalog()
        )
        store.toggle(id)
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    private var written: [String] { service.writtenTexts.map(\.1) }

    private func onSleep(_ body: @escaping @MainActor () -> Void) {
        scheduler.onSleep = { await body() }
    }

    // MARK: - Codex: yalnız bu oturum

    func testCodexModelIsNotSavedAsTheDefaultWhenSessionOnlyIsNotOffered() async {
        let tui = FakeCodexTUI()
        tui.offersSessionOnly = false
        let screens = FakeTerminalScreens()
        screens.onReadStyled = { _ in tui.screen() }
        start(.codex, screens: screens)
        service.onWrite = { _, keys in tui.receive(keys) }
        for _ in 0..<50 { await Task.yield() }

        let isPicked = await store.pickModel("gpt-6-sol", in: id)

        XCTAssertFalse(isPicked)
        XCTAssertEqual(tui.picks, [], "effort ekranında ne Enter ne `s` basıldı")
        XCTAssertEqual(tui.model, "GPT-6 Astra", "varsayılan değişmedi")
        XCTAssertEqual(tui.surface, .composer, "açılan seçiciler kapatıldı")
        XCTAssertEqual(composer.notice, TerminalChatStore.defaultOnlyNotice)
    }

    func testCodexModelIsPickedForTheSessionWhenOffered() async {
        let tui = FakeCodexTUI()
        let screens = FakeTerminalScreens()
        screens.onReadStyled = { _ in tui.screen() }
        start(.codex, screens: screens)
        service.onWrite = { _, keys in tui.receive(keys) }
        for _ in 0..<50 { await Task.yield() }

        let isPicked = await store.pickModel("gpt-6-sol", in: id)

        XCTAssertTrue(isPicked)
        XCTAssertEqual(tui.picks, ["s"])
        XCTAssertNil(composer.notice)
    }

    // MARK: - Yazılamayan seçim

    /// Seçim ile komutun yazılması arasındaki payda ajan çalışmaya başlarsa
    /// komut yazılmaz; eskiden seçim 5 sn gösterilip sessizce geri dönüyordu.
    func testAPickThatCannotBeSentSaysSo() async {
        start(.claude)
        onSleep { [self] in terminals.apply(.statusChanged(id, .working)) }

        store.chooseModel("opus", in: id)
        XCTAssertEqual(store.shownModelID(for: id), "opus")
        await composer.modelTask?.value

        XCTAssertEqual(written, [], "çalışan tura komut yazılmaz")
        XCTAssertNil(composer.pickedModelID, "seçim geri döner")
        XCTAssertEqual(composer.notice, "Claude wasn't ready, so the model wasn't changed — pick it again when it's idle.")
    }

    func testAnEffortPickThatCannotBeSentSaysSoToo() async {
        start(.claude)
        store.sessions[id]?.effort = .low
        onSleep { [self] in terminals.apply(.statusChanged(id, .working)) }

        store.chooseEffort("high", in: id)
        await composer.effortTask?.value

        XCTAssertEqual(written, [])
        XCTAssertEqual(composer.notice, "Claude wasn't ready, so the effort wasn't changed — pick it again when it's idle.")
    }

    /// Gönderimin kendi nedeni (ajan terminalde değil) genel cümleyle ezilmez.
    func testTheSendersOwnReasonIsKept() async {
        start(.claude)
        service.claudeForeground[id] = false

        store.chooseModel("opus", in: id)
        await composer.modelTask?.value

        XCTAssertEqual(composer.notice, "Claude isn't running in this terminal — the command wasn't sent.")
    }

    func testASentPickLeavesNoNotice() async {
        start(.claude)

        store.chooseModel("opus", in: id)
        await composer.modelTask?.value

        XCTAssertEqual(written, [PromptInjection.encodePaste("/model opus"), "\r"])
        XCTAssertNil(composer.notice)
    }
}
