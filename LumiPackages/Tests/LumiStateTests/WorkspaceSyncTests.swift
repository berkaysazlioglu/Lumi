import Foundation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Karar 115: worktree senkronunun saf kuralı ve store/koordinatör akışı.
@MainActor
final class WorkspaceSyncTests: XCTestCase {
    private var root: URL!
    private var project: Repo!
    private var config: FakeConfigService!
    private var discovery: FakeWorktreeDiscovery!
    private var store: ProjectWorkspaceStore!
    private var livePaths = Set<String>()
    private var coordinator: WorkspaceSyncCoordinator!

    override func setUp() async throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumi-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: CanonicalPath.of(root.path))
        let projectURL = try makeDirectory("projects/game")
        project = Repo(name: "game", path: projectURL.path, isGitRepo: true, source: .standalone)
        let repoService = FakeRepoService()
        await repoService.setRepos([project])
        let repos = RepoStore(service: repoService)
        await repos.reload()
        config = FakeConfigService()
        discovery = FakeWorktreeDiscovery()
        store = ProjectWorkspaceStore(service: FakeWorkspaceService(), config: config, repos: repos, toasts: ToastStore())
        _ = await store.addProject(project)
        coordinator = WorkspaceSyncCoordinator(discovery: discovery, workspaces: store) { [unowned self] in livePaths }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Saf kural

    func testMissingRecordIsRemovedUnlessATerminalIsLive() {
        let gone = record("gone")
        let kept = record("kept")
        let plan = WorktreeReconciler.plan(
            records: [state(gone, exists: false), state(kept, exists: false)],
            listings: [:], liveCheckoutPaths: [kept.path]
        )
        XCTAssertEqual(plan.removals, [gone.path])
        XCTAssertEqual(plan.missingPaths, [kept.path])
    }

    func testOnlyManagedListableWorktreesAreAdded() {
        let entries = [
            GitWorktreeEntry(path: "/p", branch: "main", isMain: true),
            GitWorktreeEntry(path: "/ws/p/new", branch: "feature", isInsideManagedRoot: true),
            GitWorktreeEntry(path: "/ws/p/stale", branch: "old", isPrunable: true, isInsideManagedRoot: true),
            GitWorktreeEntry(path: "/elsewhere/hotfix", branch: "hotfix"),
        ]
        let plan = WorktreeReconciler.plan(records: [], listings: ["/p": entries], liveCheckoutPaths: [])
        XCTAssertEqual(plan.additions, [
            ProjectWorkspace(projectPath: "/p", path: "/ws/p/new", name: "new", branch: "feature", scm: .git),
        ])
    }

    func testBranchOfKnownWorktreeFollowsGit() {
        let known = record("review")
        let plan = WorktreeReconciler.plan(
            records: [state(known, exists: true)],
            listings: [known.projectPath: [GitWorktreeEntry(path: known.path, branch: "renamed", isInsideManagedRoot: true)]],
            liveCheckoutPaths: []
        )
        XCTAssertEqual(plan.branchUpdates, [known.path: "renamed"])
        XCTAssertTrue(plan.additions.isEmpty)
    }

    /// Karar 185: worktree detached olunca kaydın dalı boşalır, zaten
    /// detached kayıt her turda yeniden yazılmaz.
    func testDetachedWorktreeClearsTheRecordedBranchOnce() {
        let known = record("review")
        let detachedEntry = GitWorktreeEntry(path: known.path, branch: nil, isInsideManagedRoot: true)
        let plan = WorktreeReconciler.plan(
            records: [state(known, exists: true)],
            listings: [known.projectPath: [detachedEntry]],
            liveCheckoutPaths: []
        )
        XCTAssertEqual(plan.branchUpdates, [known.path: ""])

        let detached = ProjectWorkspace(
            projectPath: known.projectPath, path: known.path, name: known.name, branch: "", scm: .git
        )
        let settled = WorktreeReconciler.plan(
            records: [state(detached, exists: true)],
            listings: [known.projectPath: [detachedEntry]],
            liveCheckoutPaths: []
        )
        XCTAssertFalse(settled.changesRecords)
    }

    func testProtectedAndSidebarPathsAreLeftAlone() {
        let creating = record("creating")
        let plan = WorktreeReconciler.plan(
            records: [state(creating, exists: false)],
            listings: ["/p": [GitWorktreeEntry(path: "/ws/p/also-project", branch: "x", isInsideManagedRoot: true)]],
            liveCheckoutPaths: [],
            protectedPaths: [creating.path],
            sidebarProjectPaths: ["/ws/p/also-project"]
        )
        XCTAssertEqual(plan, WorktreeSyncPlan())
    }

    // MARK: - Koordinatör + store

    func testSyncAddsManagedWorktreeAndHidesExternalOne() async throws {
        let managed = try makeDirectory("workspaces/game/review")
        let external = try makeDirectory("elsewhere/hotfix")
        await discovery.setWorktrees([
            GitWorktreeEntry(path: project.path, branch: "main", isMain: true),
            GitWorktreeEntry(path: managed.path, branch: "review", isInsideManagedRoot: true),
            GitWorktreeEntry(path: external.path, branch: "hotfix"),
        ], for: project.path)

        await coordinator.sync()

        XCTAssertEqual(store.records.map(\.path), [managed.path])
        let saved = await config.config()
        XCTAssertEqual(saved.workspaces.map(\.name), ["review"])
        XCTAssertEqual(store.hiddenWorktrees(for: project.path).map(\.path), [external.path])

        await store.showHiddenWorktrees(for: project.path)
        XCTAssertEqual(Set(store.records.map(\.path)), [managed.path, external.path])
        XCTAssertTrue(store.hiddenWorktrees(for: project.path).isEmpty)
        let shown = try XCTUnwrap(store.records.first { $0.path == external.path })
        XCTAssertTrue(store.isExternal(shown))
        XCTAssertFalse(store.isExternal(try XCTUnwrap(store.records.first { $0.path == managed.path })))

        await store.forgetWorkspace(shown)
        XCTAssertEqual(store.hiddenWorktrees(for: project.path).map(\.path), [external.path])
    }

    func testDeletedWorktreeIsDroppedOnceItsTerminalsAreGone() async throws {
        let folder = try makeDirectory("workspaces/game/old")
        let old = ProjectWorkspace(projectPath: project.path, path: folder.path, name: "old", branch: "old", scm: .git)
        try await config.updateConfig { $0.workspaces = [old] }
        await store.load()
        var dropped: [String] = []
        store.onWorkspacesDropped = { dropped += $0 }
        try FileManager.default.removeItem(at: folder)
        livePaths = [old.path]

        await coordinator.sync()
        XCTAssertEqual(store.records, [old], "A live terminal keeps the row")
        XCTAssertTrue(store.isMissing(old))
        XCTAssertTrue(dropped.isEmpty)

        livePaths = []
        await coordinator.sync()
        XCTAssertTrue(store.records.isEmpty)
        let saved = await config.config()
        XCTAssertTrue(saved.workspaces.isEmpty)
        XCTAssertEqual(dropped, [old.path])
    }

    func testGitFailureNeverDropsOrAddsRows() async throws {
        let folder = try makeDirectory("workspaces/game/keep")
        let keep = ProjectWorkspace(projectPath: project.path, path: folder.path, name: "keep", branch: "keep", scm: .git)
        try await config.updateConfig { $0.workspaces = [keep] }
        await store.load()
        await discovery.setFailure(WorkspaceFailure("git exploded"), for: project.path)

        await coordinator.sync()

        XCTAssertEqual(store.records, [keep])
        XCTAssertTrue(store.worktreeListings.isEmpty)
    }

    func testSyncWatchesGitProjectsAndCheckoutFolders() async throws {
        let folder = try makeDirectory("workspaces/game/w")
        await discovery.setWorktrees([
            GitWorktreeEntry(path: folder.path, branch: "w", isInsideManagedRoot: true),
        ], for: project.path)

        await coordinator.sync()

        let watch = await discovery.watchCalls.last
        XCTAssertEqual(watch?.projects, [project.path])
        XCTAssertEqual(watch?.checkouts, [folder.path])
    }

    func testChangeSignalTriggersSync() async throws {
        let folder = try makeDirectory("workspaces/game/late")
        coordinator.start()
        defer { coordinator.stop() }
        await discovery.setWorktrees([
            GitWorktreeEntry(path: folder.path, branch: "late", isInsideManagedRoot: true),
        ], for: project.path)
        discovery.emitChange()

        let deadline = Date().addingTimeInterval(5)
        while store.records.isEmpty, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(store.records.map(\.path), [folder.path])
    }

    // MARK: - Tetikleyici kapıları (karar 207)

    @MainActor
    private final class TestUptime {
        var value: TimeInterval = 1000
    }

    /// Bir turun bütün adımları bitene kadar bekler (son adım `watch`'tır).
    private func waitForSyncs(_ count: Int) async throws {
        let deadline = Date().addingTimeInterval(5)
        while await discovery.watchCalls.count < count, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        // `lastSyncFinishedAt` turun dönüşünde yazılır.
        try await Task.sleep(for: .milliseconds(30))
    }

    func testActivationSoonAfterASyncIsSkipped() async throws {
        let uptime = TestUptime()
        coordinator = WorkspaceSyncCoordinator(
            discovery: discovery, workspaces: store, now: { uptime.value }
        ) { [unowned self] in livePaths }
        defer { coordinator.stop() }

        coordinator.applicationDidBecomeActive()
        try await waitForSyncs(1)
        let afterFirst = await discovery.listCalls.count
        XCTAssertEqual(afterFirst, 1, "ilk öne gelme tur koşar")

        uptime.value += 5
        coordinator.applicationDidBecomeActive()
        try await Task.sleep(for: .milliseconds(80))
        let afterQuickSwitch = await discovery.listCalls.count
        XCTAssertEqual(afterQuickSwitch, 1, "kısa süre içindeki öne gelme git çağırmaz")

        uptime.value += WorkspaceSyncCoordinator.activationMinimumInterval
        coordinator.applicationDidBecomeActive()
        try await waitForSyncs(2)
        let afterInterval = await discovery.listCalls.count
        XCTAssertEqual(afterInterval, 2, "aralık dolunca yeniden koşar")
    }

    /// Dizin izleyicisi ve açık istekler aralıktan etkilenmez.
    func testExplicitRequestIgnoresTheActivationInterval() async throws {
        let uptime = TestUptime()
        coordinator = WorkspaceSyncCoordinator(
            discovery: discovery, workspaces: store, now: { uptime.value }
        ) { [unowned self] in livePaths }
        defer { coordinator.stop() }

        coordinator.applicationDidBecomeActive()
        try await waitForSyncs(1)
        coordinator.requestSync()
        try await waitForSyncs(2)
        let calls = await discovery.listCalls.count
        XCTAssertEqual(calls, 2)
    }

    /// Durum / başlık değişimi terminal YOLLARINI değiştirmez: `Missing` kayıt
    /// dururken bile yeni tur istenmez; yol kümesi değişince istenir.
    func testTerminalChangeSyncsOnlyWhenThePathSetChanges() async throws {
        let folder = try makeDirectory("workspaces/game/old")
        let old = ProjectWorkspace(projectPath: project.path, path: folder.path, name: "old", branch: "old", scm: .git)
        try await config.updateConfig { $0.workspaces = [old] }
        await store.load()
        try FileManager.default.removeItem(at: folder)
        livePaths = [old.path]
        await coordinator.sync()
        XCTAssertTrue(store.isMissing(old))
        defer { coordinator.stop() }
        let baseline = await discovery.watchCalls.count

        coordinator.terminalsChanged()
        try await waitForSyncs(baseline + 1)
        coordinator.terminalsChanged()
        coordinator.terminalsChanged()
        try await Task.sleep(for: .milliseconds(80))
        let unchanged = await discovery.watchCalls.count
        XCTAssertEqual(unchanged, baseline + 1, "aynı yollar: tek tur")

        livePaths = []
        coordinator.terminalsChanged()
        try await waitForSyncs(baseline + 2)
        XCTAssertTrue(store.records.isEmpty, "son terminal kapanınca Missing kayıt düşer")
    }

    // MARK: - Yardımcılar

    private func makeDirectory(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func record(_ name: String) -> ProjectWorkspace {
        ProjectWorkspace(projectPath: "/p", path: "/ws/p/\(name)", name: name, branch: name, scm: .git)
    }

    private func state(_ record: ProjectWorkspace, exists: Bool) -> WorktreeReconciler.RecordState {
        WorktreeReconciler.RecordState(record: record, canonicalPath: record.path, exists: exists)
    }
}
