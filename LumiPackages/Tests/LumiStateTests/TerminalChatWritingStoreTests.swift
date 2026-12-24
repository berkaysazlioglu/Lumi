import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 211: `@dosya` menüsü, ↑ geçmişi, referans ekleme, dosya ekleri ve
/// `/btw` paneli.
@MainActor
final class TerminalChatWritingStoreTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var side: FakeClaudeSideQuestions!
    private var store: TerminalChatStore!
    private var id: TerminalID!
    private var treeLoads = 0

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
        side = FakeClaudeSideQuestions()
        treeLoads = 0
        store = makeStore(searchable: true)
        id = spawn(direct: true)
    }

    private func makeStore(searchable: Bool) -> TerminalChatStore {
        TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            scheduler: RecordingScheduler(), sideQuestions: side,
            files: TerminalChatFileIndex(isSearchable: { _ in searchable }, tree: { [unowned self] _ in
                self.treeLoads += 1
                return ["README.md", "Sources/perm.swift", "Sources/other.swift"].map {
                    FileTreeNode(name: ($0 as NSString).lastPathComponent, path: $0, type: .file, isIgnored: false)
                }
            })
        )
    }

    private func spawn(direct: Bool) -> TerminalID {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(),
            claudeSessionID: "sid", claudeConfigDir: "/profil", launchedClaudeDirectly: direct, provider: .claude
        )
        terminals.apply(.spawned(meta))
        store.toggle(meta.id)
        return meta.id
    }

    private var written: [String] { service.writtenTexts.map(\.1) }
    private var composer: TerminalChatComposer { store.composer(for: id) }

    private func type(_ text: String) async {
        composer.setDraft(text)
        store.updateMentions(id)
        await composer.mentionTask?.value
    }

    // MARK: - @dosya

    func testMentionMenuSearchesAndCompletes() async throws {
        await type("bak @per")
        XCTAssertEqual(composer.mentionMenu?.paths, ["Sources/perm.swift"])
        store.acceptMention("Sources/perm.swift", in: id)
        XCTAssertEqual(composer.draft, "bak @Sources/perm.swift ")
        XCTAssertNil(composer.mentionMenu)
        await type("bak @other")
        XCTAssertEqual(treeLoads, 1, "ağaç her harfte yeniden okunmaz")
    }

    func testMentionSelectionWrapsAndEscapeClosesTheMenuForThatWord() async {
        await type("@")
        XCTAssertEqual(composer.mentionMenu?.paths.count, 3)
        store.moveMentionSelection(by: -1, in: id)
        XCTAssertEqual(composer.mentionMenu?.selection, 2)
        store.dismissMentions(id)
        store.updateMentions(id)
        await composer.mentionTask?.value
        XCTAssertNil(composer.mentionMenu)
        await type("@o")
        XCTAssertNotNil(composer.mentionMenu, "yazmaya devam edince yeniden açılır")
    }

    /// Serbest terminalin dizini (ev dizini olabilir) taranmaz.
    func testLooseTerminalsAreNotScanned() async {
        store = makeStore(searchable: false)
        store.toggle(id)
        await type("@")
        XCTAssertNil(composer.mentionMenu)
        XCTAssertEqual(treeLoads, 0)
    }

    // MARK: - Geçmiş ve referans

    func testUpArrowWalksThroughPreviousPromptsAndDownReturns() {
        store.apply(.snapshot(["bir", "iki"].map {
            TerminalTranscriptRecord(id: $0, role: .user, timestamp: nil, parts: [.text($0)], parentID: "p" + $0)
        }), to: id)
        XCTAssertTrue(store.showOlderPrompt(id))
        XCTAssertEqual(composer.draft, "iki")
        XCTAssertTrue(store.showOlderPrompt(id))
        XCTAssertEqual(composer.draft, "bir")
        XCTAssertTrue(store.showNewerPrompt(id))
        XCTAssertTrue(store.showNewerPrompt(id))
        XCTAssertEqual(composer.draft, "")
        composer.draft = "yazdığım"
        XCTAssertFalse(store.showOlderPrompt(id), "tuş metin alanına kalır")
        XCTAssertEqual(composer.draft, "yazdığım")
    }

    func testReferenceIsAppendedToTheDraftNotTheTerminal() {
        composer.draft = "şuna bak:"
        store.insertReference("@a.swift#L1-3 ", into: id)
        XCTAssertEqual(composer.draft, "şuna bak: @a.swift#L1-3 ")
        XCTAssertEqual(written, [])
    }

    // MARK: - Dosya ekleri

    func testFilesAreSentAsReferencesAndImagesAsAttachments() async {
        store.addAttachments(paths: ["/repo/a.txt", "/tmp/b c.pdf", "/x.png"], to: id)
        composer.draft = "özetle"
        await store.send(id)
        XCTAssertEqual(written, ["/x.png", PromptInjection.encodePaste("@a.txt @\"/tmp/b c.pdf\" özetle"), "\r"])
    }

    func testFilesFollowASlashCommand() async {
        store.addAttachments(paths: ["/repo/a.txt"], to: id)
        composer.draft = "/review"
        await store.send(id)
        XCTAssertEqual(written.first, PromptInjection.encodePaste("/review @a.txt"))
    }

    // MARK: - /btw

    func testSideQuestionIsAnsweredInItsPanelWithoutTouchingTheTerminal() async {
        terminals.apply(.statusChanged(id, .working))
        store.sessions[id]?.modelID = "claude-opus-5-6"
        store.sessions[id]?.effort = .high
        await side.setAnswer(.success("PAPATYA"))
        composer.draft = "/btw hangi kelime?"
        await store.send(id)

        XCTAssertEqual(written, [])
        XCTAssertEqual(composer.draft, "")
        XCTAssertTrue(composer.sideThread.isOpen)
        XCTAssertEqual(composer.sideThread.exchanges.map(\.state), [.answered("PAPATYA")])

        await store.askSideQuestion("çiçek mi?", in: id)
        let requests = await side.requests
        XCTAssertEqual(requests.first, ClaudeSideQuestionRequest(
            sessionID: "sid", workingDirectory: "/repo", configDirectory: "/profil",
            modelID: "claude-opus-5-6", effort: .high, question: "hangi kelime?"
        ))
        XCTAssertEqual(requests.last?.previous, [.init(question: "hangi kelime?", answer: "PAPATYA")])
    }

    func testBareCommandOnlyOpensThePanel() async {
        composer.draft = "/btw"
        await store.send(id)
        XCTAssertTrue(composer.sideThread.isOpen)
        XCTAssertEqual(composer.sideThread.exchanges, [])
        store.closeSideThread(id)
        XCTAssertFalse(composer.sideThread.isOpen)
    }

    func testFailureIsShownAndNotCarriedIntoTheNextQuestion() async {
        await side.setAnswer(.failure(.sideQuestionFailed(detail: "x")))
        await store.askSideQuestion("a?", in: id)
        guard case .failed? = composer.sideThread.exchanges.first?.state else { return XCTFail("hata bekleniyordu") }
        await side.setAnswer(.success("b"))
        await store.askSideQuestion("c?", in: id)
        let last = await side.requests.last
        XCTAssertEqual(last?.previous, [])
        store.clearSideThread(id)
        XCTAssertEqual(composer.sideThread.exchanges, [])
    }

    /// Özel model kaydıyla açılan claude başka sunucuya konuşur: soru TUI'ye
    /// gider ve görünüm cevabın çıkacağı terminale döner.
    func testWrappedLaunchFallsBackToTheTerminal() async {
        id = spawn(direct: false)
        composer.draft = "/btw soru"
        await store.send(id)
        XCTAssertEqual(written, [PromptInjection.encodePaste("/btw soru"), "\r"])
        XCTAssertFalse(store.isOpen(id))
        let requests = await side.requests
        XCTAssertEqual(requests, [])
    }
}
