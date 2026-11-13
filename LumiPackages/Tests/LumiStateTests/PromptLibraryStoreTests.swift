import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 152: prompt kütüphanesi — birleştirme, yakalama, toplu yükleme, silme
/// ve etiketleme.
@MainActor
final class PromptLibraryStoreTests: XCTestCase {
    private var file: FakePromptLibraryFile!
    private var source: FakePromptSource!
    private var tagger: FakePromptTagger!
    private var toasts: ToastStore!

    override func setUp() async throws {
        file = FakePromptLibraryFile()
        source = FakePromptSource()
        tagger = FakePromptTagger()
        toasts = ToastStore(autoDismissAfter: 60)
    }

    private func makeStore(roots: [PromptProjectRoot] = []) -> PromptLibraryStore {
        PromptLibraryStore(
            persistence: file, source: source, tagger: tagger, toasts: toasts,
            roots: { roots }, settleDelay: .zero
        )
    }

    private func record(
        _ id: String,
        _ text: String = "prompt",
        at seconds: TimeInterval = 0,
        project: String = "Lumi",
        model: String? = "claude-opus-5-5",
        session: String? = "s1",
        tags: [String]? = nil
    ) -> PromptRecord {
        PromptRecord(
            id: id, text: text, date: Date(timeIntervalSince1970: seconds), cwd: "/p/\(project)",
            project: project, model: model, sessionID: session, tags: tags
        )
    }

    /// Yakalama taramaları ve yazımlar arka plan Task'lerinde koşar.
    private func settle(_ store: PromptLibraryStore, until condition: @MainActor () -> Bool = { true }) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        await store.flush()
    }

    private func hook(
        _ kind: AgentHookEventKind,
        session: String? = "s1",
        provider: AgentProvider = .claude,
        agentID: String? = nil,
        promptHead: String? = nil
    ) -> AgentHookEvent {
        AgentHookEvent(
            provider: provider, terminalID: TerminalID(raw: UUID()), kind: kind,
            sessionID: session, agentID: agentID, promptHead: promptHead
        )
    }

    // MARK: - Yükleme ve sıra

    func testLoadSortsNewestFirstAndBuildsFilterOptions() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: [
                record("old", at: 10, project: "word-puzzle", model: nil),
                record("new", at: 30, project: "Lumi"),
                record("mid", at: 20, project: "Lumi", model: "claude-haiku-4-5-20251001"),
            ],
            settings: PromptLibrarySettings(captureEnabled: true, tags: [PromptTag(name: "bugfix")])
        ))
        let store = makeStore()
        XCTAssertFalse(store.isLoaded)

        await store.load()

        XCTAssertTrue(store.isLoaded)
        XCTAssertEqual(store.records.map(\.id), ["new", "mid", "old"])
        XCTAssertEqual(store.visible.map(\.id), ["new", "mid", "old"])
        XCTAssertEqual(store.projects, ["Lumi", "word-puzzle"])
        XCTAssertEqual(store.models, ["haiku-4-5", "opus-5-5", "unknown"])
        XCTAssertTrue(store.settings.captureEnabled)
        XCTAssertEqual(store.settings.tags.map(\.name), ["bugfix"])
    }

    // MARK: - Filtre

    func testFilterNarrowsVisibleAndClearsWhenItsOptionDisappears() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [
            record("a", "fix the grid", at: 3, project: "Lumi"),
            record("b", "commit at pushla", at: 2, project: "word-puzzle"),
            record("c", "grid layout", at: 1, project: "word-puzzle"),
        ]))
        let store = makeStore()
        await store.load()

        store.filter.query = "GRID"
        XCTAssertEqual(store.visible.map(\.id), ["a", "c"])
        store.filter.project = "word-puzzle"
        XCTAssertEqual(store.visible.map(\.id), ["c"])

        // Projenin son kayıtları silinince filtre boş listeye kilitlenmez.
        store.filter.query = ""
        store.requestDeleteVisible()
        XCTAssertEqual(store.pendingDeletion, .visible(count: 2))
        store.confirmDeletion()
        XCTAssertNil(store.filter.project)
        XCTAssertEqual(store.visible.map(\.id), ["a"])
    }

    // MARK: - Toplu yükleme

    func testImportAddsNewRecordsOnceAndReportsKnownSessions() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [
            record("t1", at: 1, session: "live"),
            record("h:old:5", at: 2, session: "old"),
        ]))
        source.stubImport([record("t1", at: 1, session: "live"), record("t2", at: 5, session: "other")])
        let roots = [PromptProjectRoot(path: "/p/Lumi", name: "Lumi")]
        let store = makeStore(roots: roots)

        store.importAll()
        XCTAssertTrue(store.isImporting)
        await settle(store) { !store.isImporting }

        XCTAssertEqual(store.records.map(\.id), ["t2", "h:old:5", "t1"])
        // Yalnız transcript kaynaklı oturumlar "bilinen"dir; history kimlikli kayıt sayılmaz.
        XCTAssertEqual(source.importCalls, [["live"]])
        XCTAssertEqual(source.lastRoots, roots)
        XCTAssertEqual(file.appended, [[.upsert(record("t2", at: 5, session: "other"))]])
        XCTAssertEqual(toasts.toasts.last?.kind, .success)
    }

    func testImportFillsMissingModelButKeepsTagsAndText() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [
            record("t1", "edited locally", model: nil, tags: ["bugfix"]),
            record("t2", model: "claude-opus-5-5"),
        ]))
        source.stubImport([
            record("t1", "from transcript", model: "claude-fable-5-2"),
            record("t2", model: "claude-haiku-4-5"),
        ])
        let store = makeStore()

        store.importAll()
        await settle(store) { !store.isImporting }

        let first = store.records.first { $0.id == "t1" }
        XCTAssertEqual(first?.model, "claude-fable-5-2")
        XCTAssertEqual(first?.text, "edited locally")
        XCTAssertEqual(first?.tags, ["bugfix"])
        XCTAssertEqual(store.records.first { $0.id == "t2" }?.model, "claude-opus-5-5", "bilinen model ezilmez")
        XCTAssertEqual(file.appended.count, 1)
    }

    // MARK: - Yakalama

    func testCaptureIsOffByDefaultAndIgnoresHooks() async {
        source.stubSession("s1", [record("p1")])
        let store = makeStore()
        await store.load()

        store.handleHook(hook(.userPromptSubmit))
        await settle(store)

        XCTAssertTrue(source.scannedSessions.isEmpty)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testCaptureScansTheSessionOnPromptAndOnStop() async {
        let store = makeStore()
        await store.load()
        store.setCaptureEnabled(true)
        source.stubSession("s1", [record("p1", model: nil)])

        store.handleHook(hook(.userPromptSubmit))
        await settle(store) { store.records.count == 1 }
        XCTAssertEqual(store.records.first?.model, nil)

        // Tur bitince aynı prompt modeliyle yeniden okunur.
        source.stubSession("s1", [record("p1", model: "claude-opus-5-5")])
        store.handleHook(hook(.stop))
        await settle(store) { store.records.first?.model != nil }

        XCTAssertEqual(store.records.map(\.id), ["p1"])
        XCTAssertEqual(store.records.first?.model, "claude-opus-5-5")
        XCTAssertEqual(source.scannedSessions, ["s1", "s1"])
        XCTAssertEqual(file.savedSettings.last?.captureEnabled, true)
    }

    func testCaptureIgnoresNonLeadCodexAndCompactContinuation() async {
        let store = makeStore()
        await store.load()
        store.setCaptureEnabled(true)

        store.handleHook(hook(.userPromptSubmit, provider: .codex))
        store.handleHook(hook(.userPromptSubmit, agentID: "sub-1"))
        store.handleHook(hook(.userPromptSubmit, session: nil))
        store.handleHook(hook(
            .userPromptSubmit,
            promptHead: "This session is being continued from a previous conversation that ran out"
        ))
        store.handleHook(hook(.preToolUse))
        await settle(store)

        XCTAssertTrue(source.scannedSessions.isEmpty)
    }

    // MARK: - Silme

    func testDeletedPromptStaysOutOfLaterImports() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [record("a", at: 2), record("b", at: 1)]))
        source.stubImport([record("a", at: 2), record("b", at: 1)])
        let store = makeStore()
        await store.load()

        store.delete("a")
        await store.flush()
        XCTAssertEqual(store.records.map(\.id), ["b"])
        XCTAssertEqual(file.appended.last, [.delete(id: "a")])

        store.importAll()
        await settle(store) { !store.isImporting }
        XCTAssertEqual(store.records.map(\.id), ["b"], "silinen prompt yeniden yüklemede geri gelmez")
    }

    func testDeleteAllResetsTheLibraryIncludingDeletionMemory() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [record("a", at: 2), record("b", at: 1)]))
        source.stubImport([record("a", at: 2), record("b", at: 1)])
        let store = makeStore()
        await store.load()
        store.delete("a")

        store.requestDeleteAll()
        XCTAssertEqual(store.pendingDeletion, .all(count: 1))
        store.confirmDeletion()
        await store.flush()
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(file.resetCount, 1)

        // Sıfırlamadan sonra Load All her şeyi — daha önce silineni de — getirir.
        store.importAll()
        await settle(store) { !store.isImporting }
        XCTAssertEqual(store.records.map(\.id), ["a", "b"])
    }

    func testUnfilteredDeleteShownAsksForDeleteAll() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [record("a")]))
        let store = makeStore()
        await store.load()

        store.requestDeleteVisible()
        XCTAssertEqual(store.pendingDeletion, .all(count: 1))
        store.pendingDeletion = nil
        XCTAssertEqual(store.records.count, 1, "onaysız silme yok")
    }

    func testWriteFailureSurfacesAsToast() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [record("a")]))
        let store = makeStore()
        await store.load()
        file.failWrites(with: .configIOFailed(file: "prompts/prompts.jsonl", detail: "disk full"))

        store.delete("a")
        await store.flush()

        XCTAssertEqual(toasts.toasts.last?.kind, .error)
        XCTAssertTrue(toasts.toasts.last?.message.contains("disk full") == true)
    }

    // MARK: - Etiket kümesi

    func testSavingTagsRenamesAndRemovesThemOnRecords() async {
        let bugfix = PromptTag(id: "1", name: "bugfix")
        let ui = PromptTag(id: "2", name: "ui")
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: [
                record("a", at: 3, tags: ["bugfix", "ui"]),
                record("b", at: 2, tags: ["ui"]),
                record("c", at: 1, tags: []),
            ],
            settings: PromptLibrarySettings(tags: [bugfix, ui])
        ))
        let store = makeStore()
        await store.load()
        store.filter.tag = .tag("bugfix")

        store.saveTags([PromptTag(id: "1", name: "bug-fix"), PromptTag(name: "refactor")])
        await store.flush()

        XCTAssertEqual(store.settings.tags.map(\.name), ["bug-fix", "refactor"])
        XCTAssertEqual(store.records.first { $0.id == "a" }?.tags, ["bug-fix"])
        // Hiç etiketi kalmayan kayıt "etiketlenmemiş"e döner; hiç dokunulmayan aynen kalır.
        XCTAssertNil(store.records.first { $0.id == "b" }?.tags)
        XCTAssertEqual(store.records.first { $0.id == "c" }?.tags, [])
        XCTAssertEqual(store.filter.tag, .tag("bug-fix"), "seçili etiket filtresi yeni adı izler")
        XCTAssertEqual(file.savedSettings.last?.tags.map(\.name), ["bug-fix", "refactor"])
    }

    func testSuggestTagsSamplesVisiblePromptsAndKeepsExistingTagIdentity() async throws {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: [record("a", "lumi prompt", at: 2, project: "Lumi"), record("b", "game prompt", at: 1, project: "word-puzzle")],
            settings: PromptLibrarySettings(tags: [PromptTag(id: "keep", name: "Bugfix")])
        ))
        tagger.stubSuggestion(.success([PromptTag(name: "bugfix", detail: "hata"), PromptTag(name: "level-design")]))
        let store = makeStore()
        await store.load()
        store.filter.project = "word-puzzle"

        let draft = try await store.suggestTags(focus: "blockers")

        XCTAssertEqual(tagger.suggestCalls.first?.samples, ["game prompt"])
        XCTAssertEqual(tagger.suggestCalls.first?.focus, "blockers")
        XCTAssertEqual(draft.map(\.name), ["bugfix", "level-design"])
        XCTAssertEqual(draft.first?.id, "keep", "aynı adlı etiketin kimliği korunur")
        XCTAssertEqual(store.settings.tags.map(\.name), ["Bugfix"], "öneri kaydetmez")
    }

    // MARK: - Etiketleme

    func testTagUntaggedOnlyTouchesNeverTaggedPromptsInTheFilter() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: [
                record("a", at: 4, project: "Lumi"),
                record("b", at: 3, project: "Lumi", tags: []),
                record("c", at: 2, project: "Lumi", tags: ["ui"]),
                record("d", at: 1, project: "word-puzzle"),
            ],
            settings: PromptLibrarySettings(tags: [PromptTag(name: "bugfix"), PromptTag(name: "ui")])
        ))
        tagger.stubAssignment { prompts, _ in
            Dictionary(uniqueKeysWithValues: prompts.map { ($0.id, ["bugfix"]) })
        }
        let store = makeStore()
        await store.load()
        store.filter.project = "Lumi"
        XCTAssertEqual(store.untaggedVisibleCount, 1)

        store.tagUntagged()
        await settle(store) { !store.isTagging }

        XCTAssertEqual(tagger.assignCalls.flatMap { $0 }.map(\.id), ["a"])
        XCTAssertEqual(store.records.first { $0.id == "a" }?.tags, ["bugfix"])
        XCTAssertEqual(store.records.first { $0.id == "b" }?.tags, [])
        XCTAssertEqual(store.records.first { $0.id == "c" }?.tags, ["ui"])
        XCTAssertNil(store.records.first { $0.id == "d" }?.tags)
        XCTAssertEqual(toasts.toasts.last?.kind, .success)
    }

    func testRetagRunsInBatchesAndOverwritesTags() async {
        let count = PromptLibraryStore.tagBatchSize * 2 + 5
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: (0..<count).map { record("p\($0)", at: TimeInterval($0), tags: ["old"]) },
            settings: PromptLibrarySettings(tags: [PromptTag(name: "new")])
        ))
        let store = makeStore()
        await store.load()

        store.retagVisible()
        XCTAssertEqual(store.tagging, .init(done: 0, total: count))
        await settle(store) { !store.isTagging }

        XCTAssertEqual(tagger.assignCalls.map(\.count).sorted(), [5, PromptLibraryStore.tagBatchSize, PromptLibraryStore.tagBatchSize])
        XCTAssertTrue(store.records.allSatisfy { $0.tags == ["new"] })
    }

    func testTaggingWithoutTagsOpensTheEditorInstead() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [record("a")]))
        let store = makeStore()
        await store.load()

        store.tagUntagged()

        XCTAssertTrue(store.isTagEditorPresented)
        XCTAssertFalse(store.isTagging)
        XCTAssertTrue(tagger.assignCalls.isEmpty)
    }

    func testTaggingFailureStopsAndReportsTheError() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(
            records: [record("a")],
            settings: PromptLibrarySettings(tags: [PromptTag(name: "bugfix")])
        ))
        tagger.stubAssignment { _, _ in throw LumiError.cliNotFound(binary: "claude") }
        let store = makeStore()
        await store.load()

        store.tagUntagged()
        await settle(store) { !store.isTagging }

        XCTAssertNil(store.records.first?.tags)
        XCTAssertEqual(toasts.toasts.last?.kind, .error)
        XCTAssertTrue(toasts.toasts.last?.message.contains("claude") == true)
    }
}
