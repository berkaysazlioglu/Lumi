import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 153: Chats sekmesi — liste, filtre, silme ve sekme belleği.
@MainActor
final class PromptChatStoreTests: XCTestCase {
    private var service: FakePromptChats!
    private var file: FakePromptLibraryFile!
    private var toasts: ToastStore!

    override func setUp() async throws {
        service = FakePromptChats()
        file = FakePromptLibraryFile()
        toasts = ToastStore(autoDismissAfter: 60)
    }

    private func chat(_ id: String, _ title: String = "chat", project: String = "Lumi", size: Int64 = 10, running: Bool = false) -> PromptChat {
        PromptChat(
            id: id, title: title, project: project, cwd: "/p/\(project)", transcriptPath: "/c/\(id).jsonl",
            lastActivity: Date(timeIntervalSince1970: 0), promptCount: 1, sizeBytes: size, isRunning: running
        )
    }

    private func prompt(_ id: String, session: String) -> PromptRecord {
        PromptRecord(id: id, text: "p", date: Date(timeIntervalSince1970: 0), cwd: "/p", project: "Lumi", sessionID: session)
    }

    private func makeStores() async -> (chats: PromptChatStore, library: PromptLibraryStore) {
        let library = PromptLibraryStore(
            persistence: file, source: FakePromptSource(), tagger: FakePromptTagger(), toasts: toasts
        )
        await library.load()
        return (PromptChatStore(service: service, library: library, toasts: toasts), library)
    }

    func testLoadsOnceAndFiltersByTitleAndProject() async {
        service.stub([
            chat("a", "Grid düzeni", project: "Lumi", size: 100),
            chat("b", "Blocker metinleri", project: "word-puzzle", size: 50),
            chat("c", "grid bug", project: "word-puzzle", size: 5),
        ])
        let (store, _) = await makeStores()

        await store.loadIfNeeded()
        await store.loadIfNeeded()

        XCTAssertEqual(service.listCount, 1)
        XCTAssertEqual(store.projects, ["Lumi", "word-puzzle"])
        XCTAssertEqual(store.visibleSizeBytes, 155)
        store.filter.query = "GRID"
        XCTAssertEqual(store.visible.map(\.id), ["a", "c"])
        store.filter.project = "word-puzzle"
        XCTAssertEqual(store.visible.map(\.id), ["c"])
        XCTAssertEqual(store.visibleSizeBytes, 5)
    }

    func testDeleteEverythingRemovesTheChatAndItsLibraryPrompts() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [
            prompt("p1", session: "a"), prompt("p2", session: "a"), prompt("p3", session: "b"),
        ]))
        service.stub([chat("a"), chat("b")])
        let (store, library) = await makeStores()
        await store.loadIfNeeded()
        let target = store.chats[0]
        XCTAssertEqual(store.libraryPromptCount(of: target), 2)

        store.requestDelete(target)
        XCTAssertEqual(store.pendingDeletion, target)
        await store.confirmDeletion(removingPrompts: true)
        await library.flush()

        XCTAssertNil(store.pendingDeletion)
        XCTAssertEqual(service.deleted, ["a"])
        XCTAssertEqual(store.chats.map(\.id), ["b"])
        XCTAssertEqual(library.records.map(\.id), ["p3"])
        XCTAssertEqual(file.appended.last, [.delete(id: "p1"), .delete(id: "p2")])
        XCTAssertEqual(toasts.toasts.last?.kind, .success)
    }

    func testKeepingPromptsDeletesOnlyTheChat() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [prompt("p1", session: "a")]))
        service.stub([chat("a")])
        let (store, library) = await makeStores()
        await store.loadIfNeeded()

        store.requestDelete(store.chats[0])
        await store.confirmDeletion(removingPrompts: false)

        XCTAssertEqual(service.deleted, ["a"])
        XCTAssertTrue(store.chats.isEmpty)
        XCTAssertEqual(library.records.map(\.id), ["p1"], "prompt'lar Lumi'de kalır")
    }

    func testRunningChatNeverReachesTheConfirmation() async {
        service.stub([chat("a", running: true)])
        let (store, _) = await makeStores()
        await store.loadIfNeeded()

        store.requestDelete(store.chats[0])

        XCTAssertNil(store.pendingDeletion)
        XCTAssertEqual(toasts.toasts.last?.kind, .info)
    }

    func testFailedDeleteKeepsTheChatAndItsPrompts() async {
        file = FakePromptLibraryFile(snapshot: PromptLibrarySnapshot(records: [prompt("p1", session: "a")]))
        service.stub([chat("a")])
        service.failDeletes(with: .chatDeletionFailed(detail: "still running (pid 7)"))
        let (store, library) = await makeStores()
        await store.loadIfNeeded()

        store.requestDelete(store.chats[0])
        await store.confirmDeletion(removingPrompts: true)

        XCTAssertEqual(store.chats.map(\.id), ["a"])
        XCTAssertEqual(library.records.map(\.id), ["p1"])
        XCTAssertEqual(toasts.toasts.last?.kind, .error)
        XCTAssertTrue(toasts.toasts.last?.message.contains("pid 7") == true)
        XCTAssertEqual(service.listCount, 2, "hata sonrası liste diskten tazelenir")
    }

    func testDeletingTheLastChatOfAProjectClearsThatFilter() async {
        service.stub([chat("a", project: "Lumi"), chat("b", project: "word-puzzle")])
        let (store, _) = await makeStores()
        await store.loadIfNeeded()
        store.filter.project = "word-puzzle"

        store.requestDelete(store.visible[0])
        await store.confirmDeletion(removingPrompts: true)

        XCTAssertNil(store.filter.project)
        XCTAssertEqual(store.visible.map(\.id), ["a"])
    }

    // MARK: - Sekme belleği

    func testSelectedTabIsPersistedAndRestored() async {
        let (_, library) = await makeStores()
        XCTAssertEqual(library.settings.selectedTab, .prompts)

        library.selectTab(.chats)
        library.selectTab(.chats)
        await library.flush()
        XCTAssertEqual(file.savedSettings.map(\.selectedTab), [.chats], "aynı sekme yeniden yazılmaz")

        let reopened = PromptLibraryStore(
            persistence: file, source: FakePromptSource(), tagger: FakePromptTagger(), toasts: toasts
        )
        await reopened.load()
        XCTAssertEqual(reopened.settings.selectedTab, .chats)
    }
}
