import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Mesaj kutusunda Esc'in sırası: önce açık geçici katman (hap paneli, arama,
/// `/btw`), sonra menüler ve cevap şeridi, EN SON koşan tur. Panel kapatmak için
/// basılan Esc ajanı kesmez; kalıcı görev listesi katman sayılmaz.
@MainActor
final class TerminalChatEscapeChainTests: XCTestCase {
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
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        terminals.apply(.spawned(meta))
        id = meta.id
        store.toggle(id)
        terminals.apply(.statusChanged(id, .working))
    }

    private var composer: TerminalChatComposer { store.composer(for: id) }
    /// Terminale yazılan Esc'ler.
    private var escapes: Int { service.writtenTexts.filter { $0.1 == TerminalKey.esc.sequence }.count }

    private func runBackgroundCommand() {
        store.sessions[id]?.backgroundTasks = [TerminalChatBackgroundTask(id: "c1", kind: .shell, title: "make", entryID: "t")]
    }

    private func showTasks() {
        store.sessions[id]?.taskList = TerminalChatTaskList(items: [.init(id: "1", text: "bir", status: .inProgress)])
    }

    // MARK: - Katmanlar

    func testEscapeClosesTheBackgroundPanelWithoutStoppingTheTurn() {
        runBackgroundCommand()
        composer.isBackgroundPanelOpen = true

        XCTAssertTrue(store.escape(id), "tuş tüketilir")
        XCTAssertFalse(composer.isBackgroundPanelOpen)
        XCTAssertFalse(composer.isStopping, "panel kapatan Esc turu kesmez")
        XCTAssertEqual(escapes, 0)

        XCTAssertTrue(store.escape(id))
        XCTAssertTrue(composer.isStopping, "açık katman kalmayınca Esc turu durdurur")
        XCTAssertEqual(escapes, 1)
    }

    func testEachEscapeClosesOneLayerInOrder() {
        runBackgroundCommand()
        composer.isBackgroundPanelOpen = true
        store.openSearch(id)
        store.openSideThread(id)

        XCTAssertTrue(store.escape(id))
        XCTAssertEqual(layers, [false, true, true], "önce hap paneli")
        XCTAssertTrue(store.escape(id))
        XCTAssertEqual(layers, [false, false, true], "sonra arama")
        XCTAssertTrue(store.escape(id))
        XCTAssertEqual(layers, [false, false, false], "sonra /btw")
        XCTAssertEqual(escapes, 0)
        XCTAssertFalse(composer.isStopping)
    }

    private var layers: [Bool] {
        [composer.isBackgroundPanelOpen, store.session(for: id)?.search.isOpen == true, composer.sideThread.isOpen]
    }

    /// Görev listesi açık bırakılan kalıcı bir durumdur: turu durdurmak için
    /// basılan ilk Esc onu katlamakla yetinmez.
    func testOpenTaskListDoesNotDelayStop() {
        showTasks()
        composer.isTaskListOpen = true

        XCTAssertTrue(store.escape(id))
        XCTAssertTrue(composer.isStopping, "ilk Esc turu durdurur")
        XCTAssertEqual(escapes, 1)
        XCTAssertTrue(composer.isTaskListOpen, "Esc görev listesine dokunmaz")
    }

    /// Görev bitti, hap kalktı: bayrağı ekranda olmayan panel tuşu yutmaz.
    func testFlagOfALayerThatIsGoneDoesNotSwallowEscape() {
        composer.isBackgroundPanelOpen = true

        XCTAssertTrue(store.escape(id))
        XCTAssertTrue(composer.isStopping, "ekranda katman yok: Esc turu durdurur")
        XCTAssertFalse(composer.isBackgroundPanelOpen)
    }

    // MARK: - Katmandan sonrası

    func testLayerClosesBeforeTheSlashMenuAndTheReply() {
        runBackgroundCommand()
        composer.isBackgroundPanelOpen = true
        composer.setDraft("/mod")
        XCTAssertNotNil(store.slashMenu(for: id))

        XCTAssertTrue(store.escape(id))
        XCTAssertNotNil(store.slashMenu(for: id), "ilk Esc paneli kapatır, menü durur")
        XCTAssertTrue(store.escape(id))
        XCTAssertNil(store.slashMenu(for: id), "ikincisi menüyü")
        XCTAssertEqual(escapes, 0)
    }

    func testIdleEscapeIsLeftToTheSystem() {
        terminals.apply(.statusChanged(id, .waitingSeen))
        XCTAssertFalse(store.escape(id), "boştayken tuş sisteme kalır")
        XCTAssertEqual(escapes, 0)

        runBackgroundCommand()
        composer.isBackgroundPanelOpen = true
        XCTAssertTrue(store.escape(id), "boştayken de panel kapanır")
        XCTAssertFalse(composer.isBackgroundPanelOpen)
        XCTAssertEqual(escapes, 0)
    }
}
