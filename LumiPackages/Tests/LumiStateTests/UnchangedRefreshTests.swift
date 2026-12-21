import Observation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 199: dosya izleyicisi tazelemelerinin çoğu hiçbir şeyi değiştirmez.
/// `@Observable` eşit değer atanınca da gözlemcileri uyandırdığı için store'lar
/// yalnız GERÇEK değişimi yazar — aksi halde dalı okuyan top bar ve sağ panel
/// her tik'te baştan kurulur.
@MainActor
final class UnchangedRefreshTests: XCTestCase {
    private let repo = "/tmp/lumi-unchanged-refresh"

    private final class Flag: @unchecked Sendable {
        var didFire = false
    }

    private func node(_ name: String) -> FileTreeNode {
        FileTreeNode(name: name, path: name, type: .file, isIgnored: false)
    }

    func testReloadingIdenticalFileTreeDoesNotNotifyObservers() async {
        let service = FakeRepoService()
        await service.setDefaultFileTree([node("a.swift")])
        let store = RepoStore(service: service)
        await store.loadFileTree(repo)

        let flag = Flag()
        withObservationTracking {
            _ = store.fileTrees
            _ = store.explorerTrees
            _ = store.capabilities
        } onChange: { flag.didFire = true }
        let revision = store.fileTreeRevisions[repo]

        await store.loadFileTree(repo)

        XCTAssertFalse(flag.didFire, "aynı ağaç yeniden yazılmamalı")
        XCTAssertEqual(store.fileTreeRevisions[repo], (revision ?? 0) + 1, "revizyon 'dosyalar değişti' sinyalidir, yine artar")
    }

    func testChangedFileTreeNotifiesObservers() async {
        let service = FakeRepoService()
        await service.setDefaultFileTree([node("a.swift")])
        let store = RepoStore(service: service)
        await store.loadFileTree(repo)

        let flag = Flag()
        withObservationTracking { _ = store.explorerTrees } onChange: { flag.didFire = true }
        await service.setDefaultFileTree([node("a.swift"), node("b.swift")])
        await store.loadFileTree(repo)

        XCTAssertTrue(flag.didFire)
        XCTAssertEqual(store.explorerTrees[repo]?.map(\.name), ["a.swift", "b.swift"])
    }

    func testFirstLoadOfEmptyDirectoryStillPublishes() async {
        let store = RepoStore(service: FakeRepoService())
        XCTAssertNil(store.fileTrees[repo])
        await store.loadFileTree(repo)
        XCTAssertEqual(store.fileTrees[repo], [], "boş dizin 'yüklendi'dir, 'yükleniyor' değil")
    }

    func testReloadingIdenticalGitDataDoesNotNotifyObservers() async {
        let git = FakeGitService()
        await git.setBranches([GitBranch(name: "main", isCurrent: true)])
        await git.setStatus([GitFileChange(path: "a.swift", status: .modified)])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))
        await store.loadAll(repo)

        let flag = Flag()
        withObservationTracking {
            _ = store.branches
            _ = store.changes
            _ = store.explorerStatuses
            _ = store.branchSummaries
            _ = store.history
            _ = store.historyHasMore
            _ = store.historyContexts
            _ = store.headHash
            _ = store.remoteURLs
            _ = store.selectedFiles
        } onChange: { flag.didFire = true }

        await store.loadAll(repo, rescanRemote: false)

        XCTAssertFalse(flag.didFire, "değişmeyen git verisi gözlemcileri uyandırmamalı")
    }

    /// Karar 202: okunamayan durum "temiz ağaç" değildir — geçici bir git
    /// hatası listeyi boşaltıp kullanıcının seçimini kalıcı olarak siliyordu.
    func testFailedStatusKeepsChangesAndSelection() async {
        let git = FakeGitService()
        await git.setStatus([
            GitFileChange(path: "a.swift", status: .modified), GitFileChange(path: "b.swift", status: .modified),
        ])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))
        await store.loadChanges(repo)
        store.toggleFile(repo, path: "b.swift") // kullanıcı b'yi seçimden çıkardı

        await git.setStatusFailing(true)
        await store.loadChanges(repo)

        XCTAssertEqual(store.changes[repo]?.map(\.path), ["a.swift", "b.swift"])
        XCTAssertEqual(store.selectedFiles[repo], ["a.swift"], "seçim korunur")
    }

    func testFailedFirstStatusStillLeavesTheLoadingState() async {
        let git = FakeGitService()
        await git.setStatusFailing(true)
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))

        await store.loadChanges(repo)

        XCTAssertTrue(store.isChangesLoaded(repo), "panel süresiz 'yükleniyor'da kalmamalı")
    }

    func testChangedBranchNotifiesObservers() async {
        let git = FakeGitService()
        await git.setBranches([GitBranch(name: "main", isCurrent: true)])
        let store = GitStore(git: git, toasts: ToastStore(autoDismissAfter: 60))
        await store.loadAll(repo)

        let flag = Flag()
        withObservationTracking { _ = store.branches } onChange: { flag.didFire = true }
        await git.setBranches([GitBranch(name: "feature", isCurrent: true)])
        await store.loadAll(repo, rescanRemote: false)

        XCTAssertTrue(flag.didFire)
        XCTAssertEqual(store.headState(repo), .branch("feature"))
    }
}
