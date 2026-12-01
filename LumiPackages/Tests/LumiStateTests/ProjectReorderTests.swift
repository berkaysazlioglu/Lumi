import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 163: Projects panelinde sürükle-bırakla proje sıralama — telefonun
/// `reorder_projects` kuralıyla (karar 132) aynı yazım, ⌃1–⌃9 yeni sırayı izler.
@MainActor
final class ProjectReorderTests: XCTestCase {
    private let alpha = Repo(name: "Alpha", path: "/p/alpha", isGitRepo: true, source: .standalone)
    private let beta = Repo(name: "Beta", path: "/p/beta", isGitRepo: true, source: .standalone)
    private let gamma = Repo(name: "Gamma", path: "/p/gamma", isGitRepo: true, source: .standalone)
    /// Favorilerde duran ama diski kaybolmuş (repo listesinde olmayan) proje.
    private let lost = "/p/lost"

    private var config: FakeConfigService!
    private var toasts: ToastStore!
    private var store: ProjectWorkspaceStore!

    override func setUp() async throws {
        config = FakeConfigService()
        toasts = ToastStore()
        let repoService = FakeRepoService()
        await repoService.setRepos([alpha, beta, gamma])
        let repos = RepoStore(service: repoService)
        await repos.reload()
        store = ProjectWorkspaceStore(service: FakeWorkspaceService(), config: config, repos: repos, toasts: toasts)
        let saved = [alpha.path, lost, beta.path, gamma.path]
        try await config.updateConfig { $0.sidebarProjectPaths = saved }
        await store.load()
    }

    private var visible: [String] { store.addedProjects.map(\.path) }

    func testMovingDownPlacesProjectAfterTargetAndPersists() async {
        await store.moveProject(alpha.path, onto: gamma.path)

        XCTAssertEqual(visible, [beta.path, gamma.path, alpha.path])
        let saved = await config.config().sidebarProjectPaths
        XCTAssertEqual(saved, [beta.path, lost, gamma.path, alpha.path], "görünmeyen favori yuvasında kalır")
    }

    func testMovingUpPlacesProjectBeforeTarget() async {
        await store.moveProject(gamma.path, onto: alpha.path)

        XCTAssertEqual(visible, [gamma.path, alpha.path, beta.path])
    }

    func testMatchesPhoneReorderRule() async {
        await store.moveProject(gamma.path, onto: beta.path)

        let phone = ProjectOrder.applying(
            ProjectOrder.moving(gamma.path, onto: beta.path, in: [alpha.path, beta.path, gamma.path]),
            to: [alpha.path, lost, beta.path, gamma.path]
        )
        let saved = await config.config().sidebarProjectPaths
        XCTAssertEqual(saved, phone, "Mac ve telefon aynı kuralla yazar (tek kaynak: ProjectOrder)")
    }

    func testNoOpMoveDoesNotWrite() async {
        let writesBefore = await config.configUpdateCount
        await store.moveProject(alpha.path, onto: alpha.path)
        await store.moveProject("/p/unknown", onto: beta.path)

        let writesAfter = await config.configUpdateCount
        XCTAssertEqual(writesAfter, writesBefore)
        XCTAssertEqual(visible, [alpha.path, beta.path, gamma.path])
    }

    func testSaveFailureRestoresOrderAndWarns() async {
        await config.setUpdateConfigError(.configIOFailed(file: "config", detail: "disk full"))

        await store.moveProject(alpha.path, onto: gamma.path)

        XCTAssertEqual(visible, [alpha.path, beta.path, gamma.path])
        XCTAssertEqual(toasts.toasts.last?.title, "Projects could not be reordered")
    }

    /// Karar 65: ⌃1–⌃9 projeleri `addedProjects` sırasıyla gezer — sürükleme
    /// sonrası ⌃1 yeni ilk projeyi açar.
    func testIndexShortcutFollowsNewOrder() async {
        let navigation = NavigationStore(config: config, terminals: SpyTerminalFocusCoordinator())
        navigation.projectOrder = { [store] in store?.addedProjects.map(\.path) ?? [] }

        await store.moveProject(gamma.path, onto: alpha.path)
        navigation.openProject(at: 0)

        XCTAssertEqual(navigation.activeRepoPath, gamma.path)
    }
}
