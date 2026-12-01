import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Sağ panelin git / Plastic / Agent History okumalarının yarış kuralları:
/// geç dönen ESKİ yanıt yenisini ezmez, tab kapandıktan (`evict`) sonra dönen
/// yanıt cache'i yeniden doğurmaz, uçuştaki taramaya katılan istek kaybolmaz.
@MainActor
final class ProjectToolsLoadRaceTests: XCTestCase {
    private let repo = "/tmp/lumi-tools-race"
    private let slow = Duration.milliseconds(150)

    /// `condition` sağlanana dek (en çok 2 sn) ana aktörü bırakarak bekler.
    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await !condition() {
            if Date() > deadline { return XCTFail("koşul zamanında sağlanmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Git

    func testStaleGitStatusDoesNotOverwriteNewerResult() async throws {
        let git = FakeGitService()
        await git.setStatus([GitFileChange(path: "old.swift", status: .modified)])
        await git.setStatusDelays([slow])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))

        let stale = Task { await store.loadChanges(repo) }
        try await waitUntil { await git.statusCallCount == 1 }
        await git.setStatus([GitFileChange(path: "new.swift", status: .added)])
        await store.loadChanges(repo)
        await stale.value

        XCTAssertEqual(store.changes[repo]?.map(\.path), ["new.swift"], "geç dönen eski status yeniyi ezmemeli")
        XCTAssertEqual(store.selectedFiles[repo], ["new.swift"])
    }

    func testEvictDuringGitLoadDoesNotResurrectCaches() async throws {
        let git = FakeGitService()
        await git.setStatus([GitFileChange(path: "a.swift", status: .modified)])
        await git.setStatusDelays([slow])
        await git.setRemoteURL("git@github.com:lumi/lumi.git")
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))

        let load = Task { await store.loadAll(repo) }
        try await waitUntil { await git.statusCallCount == 1 }
        store.evict(repo)
        await load.value

        XCTAssertNil(store.changes[repo])
        XCTAssertNil(store.history[repo], "evict sonrası kalan adımlar koşmaz")
        XCTAssertNil(store.remoteURLs[repo])
        let historyCalls = await git.historyCalls
        XCTAssertTrue(historyCalls.isEmpty)
    }

    func testHeadStateDistinguishesLoadingDetachedAndUnborn() async {
        let git = FakeGitService()
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))
        XCTAssertEqual(store.headState(repo), .loading)

        await store.loadAll(repo)
        XCTAssertEqual(store.headState(repo), .unborn, "dal da commit de yok → ilk commit bekleniyor")

        await git.setBranches([GitBranch(name: "main", isCurrent: false)])
        await git.setHistoryContext(GitHistoryContext(currentBranch: nil, headHash: "0123456789abcdef"))
        await store.loadAll(repo)
        XCTAssertEqual(store.headState(repo), .detached(shortHash: "0123456"), "detached HEAD 'No commits yet' değildir")

        await git.setBranches([GitBranch(name: "main", isCurrent: true)])
        await store.loadAll(repo)
        XCTAssertEqual(store.headState(repo), .branch("main"))
    }

    func testLoadedFlagsSeparateEmptyFromNotLoaded() async {
        let store = GitStore(git: FakeGitService(), toasts: ToastStore(autoDismissAfter: 60))
        XCTAssertFalse(store.isChangesLoaded(repo))
        XCTAssertFalse(store.isHistoryLoaded(repo))

        await store.loadAll(repo)

        XCTAssertTrue(store.isChangesLoaded(repo), "boş durum = temiz çalışma ağacı, yükleniyor değil")
        XCTAssertTrue(store.isHistoryLoaded(repo))
        store.evict(repo)
        XCTAssertFalse(store.isChangesLoaded(repo))
    }

    // MARK: - Plastic

    private func makePlastic(_ service: FakePlasticService) -> PlasticStore {
        PlasticStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
    }

    func testStalePlasticStatusDoesNotOverwriteNewerResult() async throws {
        let service = FakePlasticService()
        await service.setStatus([PlasticFileChange(path: "old.cs", status: .modified)])
        await service.setStatusDelays([slow])
        let store = makePlastic(service)

        let stale = Task { await store.refreshStatus(repo) }
        try await waitUntil { await service.statusCalls.count == 1 }
        await service.setStatus([PlasticFileChange(path: "new.cs", status: .added)])
        await store.refreshStatus(repo)
        await stale.value

        XCTAssertEqual(store.changes[repo]?.map(\.path), ["new.cs"])
    }

    func testEvictDuringPlasticLoadSkipsRemainingSteps() async throws {
        let service = FakePlasticService()
        await service.setWorkspaceInfo(PlasticWorkspaceInfo(changesetID: 3, repository: "r", server: "s", branch: "/main"))
        await service.setStatusDelays([slow])
        let store = makePlastic(service)

        let load = Task { await store.loadAll(repo) }
        try await waitUntil { await service.statusCalls.count == 1 }
        store.evict(repo)
        await load.value

        XCTAssertNil(store.changes[repo])
        XCTAssertNil(store.history(repo))
        XCTAssertFalse(store.isLoading(repo))
        let changesetCalls = await service.changesetCalls
        XCTAssertTrue(changesetCalls.isEmpty, "kapanan çalışma alanı için sunucu sorgusu koşmaz")
    }

    func testOverlappingPlasticLoadsKeepLoadingUntilTheLastFinishes() async throws {
        let service = FakePlasticService()
        await service.setStatusDelays([slow, .zero])
        let store = makePlastic(service)

        let first = Task { await store.loadAll(repo) }
        try await waitUntil { await service.statusCalls.count == 1 }
        await store.loadAll(repo)
        XCTAssertTrue(store.isLoading(repo), "ilk yükleme sürerken gösterge düşmemeli")
        await first.value
        XCTAssertFalse(store.isLoading(repo))
    }

    func testPlasticHistoryIsBuiltOnceAtLoad() async {
        let service = FakePlasticService()
        let now = Date()
        await service.setWorkspaceInfo(PlasticWorkspaceInfo(changesetID: 2, repository: "r", server: "s", branch: "/main"))
        await service.setChangesets([
            PlasticChangeset(changesetID: 2, branch: "/main", owner: "me", date: now, comment: "two", parentID: 1),
            PlasticChangeset(changesetID: 1, branch: "/main", owner: "me", date: now, comment: "one"),
        ])
        let store = makePlastic(service)
        XCTAssertNil(store.history(repo), "yüklenmeden önce history yok (yükleniyor)")

        await store.loadAll(repo)

        let history = store.history(repo)
        XCTAssertEqual(history?.rows.map(\.commit.shortHash), ["cs:2", "cs:1"])
        XCTAssertEqual(history?.recent.items.count, 2)
        XCTAssertGreaterThanOrEqual(history?.laneCount ?? 0, 1)
        XCTAssertEqual(store.recentChangesets(repo).items.map(\.changesetID), [2, 1])
    }

    // MARK: - Agent History

    private func entry(_ id: String, provider: AgentProvider = .claude, title: String? = nil) -> AgentHistoryEntry {
        AgentHistoryEntry(provider: provider, sessionID: id, title: title ?? id, updatedAt: .now, logPath: "/tmp/\(id)")
    }

    /// Silme, işlemden önce başlamış bir taramanın üstüne denk gelirse:
    /// eskiden silme sonrası yenileme düşürülüyor, bayat tarama silinen
    /// oturumu listeye geri yazıyordu.
    func testRefreshDuringInFlightScanRunsFollowUpAndDropsStaleResult() async throws {
        let service = FakeAgentHistoryService(result: [entry("a"), entry("b")])
        await service.setDelay(slow)
        let store = AgentHistoryStore(service: service, transfer: FakeAgentSessionTransferService(), toasts: ToastStore(autoDismissAfter: 60))

        let scan = Task { await store.refresh(repo) }
        try await waitUntil { await service.entriesCallCount == 1 }
        await service.setDelay(.zero)
        let deleted = await store.deleteSession(entry("a"), projectPath: repo)
        await scan.value

        XCTAssertTrue(deleted)
        XCTAssertEqual(store.entries[repo]?.map(\.sessionID), ["b"], "silinen oturum bayat taramayla geri gelmemeli")
        let calls = await service.entriesCallCount
        XCTAssertEqual(calls, 2, "uçuştaki taramaya katılan istek bir takip taraması doğurur")
        XCTAssertFalse(store.loading.contains(repo))
    }

    func testFilteredEntriesMatchProviderQueryAndOrder() async {
        let service = FakeAgentHistoryService(result: [
            entry("1", title: "Fix flaky tests"),
            entry("2", provider: .codex, title: "Refactor explorer"),
            entry("3", title: "Explorer search"),
        ])
        let store = AgentHistoryStore(service: service, transfer: FakeAgentSessionTransferService(), toasts: ToastStore(autoDismissAfter: 60))
        await store.refresh(repo)

        XCTAssertEqual(store.entries(repo, matching: "  explorer ", provider: nil, newestFirst: true).map(\.sessionID), ["2", "3"])
        XCTAssertEqual(store.entries(repo, matching: "explorer", provider: .claude, newestFirst: true).map(\.sessionID), ["3"])
        XCTAssertEqual(store.entries(repo, matching: "", provider: nil, newestFirst: false).map(\.sessionID), ["3", "2", "1"])
        XCTAssertEqual(store.entries(repo, matching: "2", provider: nil, newestFirst: true).map(\.sessionID), ["2"], "oturum kimliği de aranır")
    }
}
