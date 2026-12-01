import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// `release`: sağ panel hedefi açık tab'ı olmayan bir checkout'tan ayrılınca
/// okunan veri bırakılır, kullanıcının taslakları (commit / checkin mesajı,
/// seçim, açık klasörler, Explorer seçenekleri) kalır; uçuştaki yanıt
/// bırakılan önbelleği yeniden doğurmaz. `evict` (tab kapanışı) taslakları da
/// siler.
@MainActor
final class ProjectToolsReleaseTests: XCTestCase {
    private let repo = "/tmp/lumi-tools-release"
    private let slow = Duration.milliseconds(150)

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while await !condition() {
            if Date() > deadline { return XCTFail("koşul zamanında sağlanmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Git

    func testGitReleaseDropsDataButKeepsDrafts() async {
        let git = FakeGitService()
        await git.setStatus([
            GitFileChange(path: "a.swift", status: .modified),
            GitFileChange(path: "b.swift", status: .modified),
        ])
        await git.setBranches([GitBranch(name: "main", isCurrent: true)])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))
        await store.loadAll(repo)
        store.setCommitMessage("wip", for: repo)
        store.toggleFile(repo, path: "b.swift")

        store.release(repo)

        XCTAssertNil(store.changes[repo])
        XCTAssertNil(store.branches[repo])
        XCTAssertNil(store.history[repo])
        XCTAssertEqual(store.commitMessage(for: repo), "wip", "taslak kalır")
        XCTAssertEqual(store.selectedFiles[repo], ["a.swift"], "elle seçim kalır")

        await store.loadAll(repo)
        XCTAssertEqual(store.selectedFiles[repo], ["a.swift"], "yeniden yüklemede elle seçim ezilmez")

        store.evict(repo)
        XCTAssertEqual(store.commitMessage(for: repo), "", "tab kapanışı taslağı da siler")
        XCTAssertNil(store.selectedFiles[repo])
    }

    func testGitReleaseDuringLoadDoesNotResurrectCaches() async throws {
        let git = FakeGitService()
        await git.setStatus([GitFileChange(path: "a.swift", status: .modified)])
        await git.setStatusDelays([slow])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))

        let load = Task { await store.loadAll(repo) }
        try await waitUntil { await git.statusCallCount == 1 }
        store.release(repo)
        await load.value

        XCTAssertNil(store.changes[repo])
        XCTAssertNil(store.history[repo], "bırakma sonrası kalan adımlar koşmaz")
        let historyCalls = await git.historyCalls
        XCTAssertTrue(historyCalls.isEmpty)
    }

    // MARK: - Plastic

    func testPlasticReleaseKeepsCheckinDraftAndDropsLateStatus() async throws {
        let plastic = FakePlasticService()
        await plastic.setStatus([PlasticFileChange(path: "a.cs", status: .modified)])
        let store = PlasticStore(service: plastic, toasts: ToastStore(autoDismissAfter: 60))
        await store.refreshStatus(repo)
        store.setCheckinMessage("fix", for: repo)

        await plastic.setStatusDelays([slow])
        let refresh = Task { await store.refreshStatus(repo) }
        try await waitUntil { await plastic.statusCalls.count == 2 }
        store.release(repo)
        await refresh.value

        XCTAssertNil(store.changes[repo], "geç dönen durum bırakılan önbelleği doğurmaz")
        XCTAssertEqual(store.checkinMessage(for: repo), "fix")
    }

    // MARK: - Dosya ağacı

    func testRepoReleaseDropsTreeButKeepsExpansionAndOptions() async {
        let service = FakeRepoService()
        await service.setDefaultFileTree([
            FileTreeNode(name: "Sources", path: "Sources", type: .folder, isIgnored: false, children: []),
        ])
        let store = RepoStore(service: service)
        await store.loadFileTree(repo)
        store.toggleNode(repo, path: "Sources") // auto-expand'i kapatır
        var options = ExplorerOptions()
        options.showIgnoredFiles = true
        store.setExplorerOptions(options, for: repo)

        store.release(repo)

        XCTAssertNil(store.fileTrees[repo])
        XCTAssertNil(store.explorerTrees[repo])
        XCTAssertNotNil(store.capabilities[repo], "yetenek bilgisi kalır — Source Control sekmesi titremez")
        XCTAssertEqual(store.explorerOptions[repo], options, "Explorer seçenekleri kalır")

        await store.loadFileTree(repo)
        XCTAssertNotNil(store.fileTrees[repo])
        XCTAssertFalse(store.expandedNodes.contains("Sources", in: repo), "kullanıcının kapattığı klasör yeniden açılmaz")

        store.evict(repo)
        XCTAssertNil(store.explorerOptions[repo], "tab kapanışı görünümü de siler")
        XCTAssertNil(store.capabilities[repo])
    }

    func testRepoReleaseDuringScanDoesNotResurrectTree() async throws {
        let service = FakeRepoService()
        await service.setFileTreeDelays([slow])
        let store = RepoStore(service: service)

        let scan = Task { await store.loadFileTree(repo) }
        try await waitUntil { await service.fileTreeCalls.count == 1 }
        store.release(repo)
        await scan.value

        XCTAssertNil(store.fileTrees[repo], "geç dönen tarama ağacı yeniden doğurmaz")
        XCTAssertNil(store.capabilities[repo])
    }

    func testRepoEvictDuringScanDoesNotResurrectTree() async throws {
        let service = FakeRepoService()
        await service.setFileTreeDelays([slow])
        let store = RepoStore(service: service)

        let scan = Task { await store.loadFileTree(repo) }
        try await waitUntil { await service.fileTreeCalls.count == 1 }
        store.evict(repo)
        await scan.value

        XCTAssertNil(store.fileTrees[repo], "tab kapandıktan sonra dönen tarama yazmaz")
    }
}
