import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Karar 155: Projects paneli araçları — arayüzün kurallarıyla (karar 65/119)
/// ekler/kaldırır; açık terminali olan proje açık izin olmadan kaldırılmaz.
@MainActor
final class LumiProjectToolboxTests: XCTestCase {
    private var service: FakeTerminalService!
    private var repoService: FakeRepoService!
    private var shared: SharedStores!
    private var repos: RepoStore!
    private var workspaces: ProjectWorkspaceStore!
    private var toolbox: LumiProjectToolbox!
    private var folders: Set<String> = []

    private let api = Repo(name: "api", path: "/p/api", isGitRepo: true, source: .standalone)
    private let ios = Repo(name: "ios", path: "/p/ios", isGitRepo: true, source: .standalone)

    override func setUp() async throws {
        let config = FakeConfigService()
        service = FakeTerminalService()
        shared = SharedStores.make(config: config, terminal: service, toastAutoDismissAfter: 60)
        repoService = FakeRepoService(repos: [api, ios])
        repos = RepoStore(service: repoService)
        await repos.reload()
        workspaces = ProjectWorkspaceStore(
            service: FakeWorkspaceService(), config: config, repos: repos, toasts: shared.toasts
        )
        try await config.updateConfig { $0.sidebarProjectPaths = ["/p/api"] }
        await workspaces.load()
        workspaces.updateRecords([ProjectWorkspace(
            projectPath: api.path, path: "/p/api-wt", name: "api-wt", branch: "feature/login", scm: .git
        )])
        folders = ["/p", "/p/api", "/p/ios", "/q/web", "/roots"]
        toolbox = LumiProjectToolbox(
            settings: shared.settings, workspaces: workspaces, repos: repos,
            terminals: shared.terminals, navigation: shared.navigation,
            directoryExists: { [unowned self] in self.folders.contains($0) }
        )
    }

    private func run(_ tool: String, _ args: [String: Any] = [:]) async -> OrchestratorToolResult {
        await toolbox.call(name: tool, arguments: try! JSONSerialization.data(withJSONObject: args))
    }

    private func object(_ result: OrchestratorToolResult) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
    }

    @discardableResult
    private func terminal(in path: String, provider: AgentProvider? = .claude) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: path, createdAt: Date(), status: .idle, provider: provider)
        shared.terminals.apply(.spawned(meta))
        return meta
    }

    func testListShowsTheTreeEveryAgentKindAndWhatCanBeAdded() async throws {
        terminal(in: "/p/api-wt", provider: .codex)
        terminal(in: "/tmp/scratch", provider: nil)
        shared.settings.addAdditionalPath("/p", type: .root)

        let payload = try object(await run(LumiProjectTools.listProjects))

        let projects = try XCTUnwrap(payload["projects"] as? [[String: Any]])
        XCTAssertEqual(projects.map { $0["name"] as? String }, ["api"])
        let checkouts = try XCTUnwrap(projects.first?["checkouts"] as? [[String: Any]])
        XCTAssertEqual(checkouts.map { $0["path"] as? String }, ["/p/api", "/p/api-wt"])
        let agents = (checkouts.last?["terminals"] as? [[String: Any]])?.map { $0["agent"] as? String }
        XCTAssertEqual(agents, ["codex"], "orchestrator'ın aksine her sağlayıcı görünür")
        XCTAssertEqual((payload["other"] as? [[String: Any]])?.first?["path"] as? String, "/tmp/scratch")
        XCTAssertEqual(payload["roots"] as? [String], ["/p"])
        XCTAssertEqual((payload["available"] as? [[String: Any]])?.map { $0["path"] as? String }, ["/p/ios"])
    }

    func testAddProjectAddsAKnownFolderAndIsIdempotent() async {
        let added = await run(LumiProjectTools.addProject, ["path": "/p/ios/"])
        XCTAssertFalse(added.isError, added.text)
        XCTAssertEqual(workspaces.sidebarProjectPaths, ["/p/api", "/p/ios"])

        let again = await run(LumiProjectTools.addProject, ["path": "/p/ios"])
        XCTAssertTrue(again.text.contains("already"), again.text)
        XCTAssertEqual(workspaces.sidebarProjectPaths, ["/p/api", "/p/ios"])
    }

    func testAddProjectRegistersAFolderLumiDoesNotScanYet() async {
        await repoService.setRepos([api, ios, Repo(name: "web", path: "/q/web", isGitRepo: true, source: .standalone)])

        let result = await run(LumiProjectTools.addProject, ["path": "/q/web"])

        XCTAssertFalse(result.isError, result.text)
        XCTAssertEqual(shared.settings.current.additionalPaths.map(\.path), ["/q/web"])
        XCTAssertEqual(shared.settings.current.additionalPaths.first?.type, .repo)
        XCTAssertTrue(workspaces.sidebarProjectPaths.contains("/q/web"))
    }

    func testAddProjectRefusesMissingFoldersAndWorkspaces() async {
        let missing = await run(LumiProjectTools.addProject, ["path": "/nope"])
        XCTAssertTrue(missing.isError)
        let workspace = await run(LumiProjectTools.addProject, ["path": "/p/api-wt"])
        XCTAssertTrue(workspace.text.contains("workspace of /p/api"), workspace.text)
        let empty = await run(LumiProjectTools.addProject, ["path": " "])
        XCTAssertTrue(empty.isError)
        XCTAssertEqual(workspaces.sidebarProjectPaths, ["/p/api"])
    }

    func testRemoveProjectNeedsExplicitLeaveToKillOpenTerminals() async {
        let meta = terminal(in: "/p/api-wt")

        let refused = await run(LumiProjectTools.removeProject, ["path": "/p/api"])
        XCTAssertTrue(refused.isError)
        XCTAssertTrue(refused.text.contains("close_terminals"), refused.text)
        XCTAssertEqual(workspaces.sidebarProjectPaths, ["/p/api"])
        XCTAssertTrue(service.killedIDs.isEmpty)

        let removed = await run(LumiProjectTools.removeProject, ["path": "/p/api", "close_terminals": true])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertEqual(workspaces.sidebarProjectPaths, [])
        XCTAssertEqual(service.killedIDs, [meta.id], "workspace'teki terminal de kapanır")
    }

    func testRemoveProjectWithoutTerminalsAndUnknownPath() async {
        let unknown = await run(LumiProjectTools.removeProject, ["path": "/p/ios"])
        XCTAssertTrue(unknown.isError, "Projects'te olmayan klasör")
        let removed = await run(LumiProjectTools.removeProject, ["path": "/p/api"])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertEqual(workspaces.sidebarProjectPaths, [])
    }

    func testRootIsAddedOnceRescannedAndRemoved() async throws {
        let added = try object(await run(LumiProjectTools.addProjectRoot, ["path": "/p/"]))
        XCTAssertEqual((added["found"] as? [[String: Any]])?.map { $0["path"] as? String }, ["/p/api", "/p/ios"])
        XCTAssertEqual(shared.settings.current.additionalPaths.map(\.type), [.root])
        let roots = await repoService.setRootsCalls
        XCTAssertEqual(roots.last?.additionalPaths.map(\.path), ["/p"])

        let again = await run(LumiProjectTools.addProjectRoot, ["path": "/p"])
        XCTAssertTrue(again.text.contains("already a project root"))
        XCTAssertEqual(shared.settings.current.additionalPaths.count, 1)

        let removed = await run(LumiProjectTools.removeProjectRoot, ["path": "/p"])
        XCTAssertFalse(removed.isError, removed.text)
        XCTAssertEqual(shared.settings.current.additionalPaths, [])
    }

    func testRootRefusesMissingFolderSingleProjectPathAndUnknownRoot() async {
        let missing = await run(LumiProjectTools.addProjectRoot, ["path": "/nope"])
        XCTAssertTrue(missing.isError)
        shared.settings.addAdditionalPath("/q/web", type: .repo)
        let single = await run(LumiProjectTools.addProjectRoot, ["path": "/q/web"])
        XCTAssertTrue(single.isError)
        let notRoot = await run(LumiProjectTools.removeProjectRoot, ["path": "/q/web"])
        XCTAssertTrue(notRoot.isError, "tek proje yolu kök değildir")
        XCTAssertEqual(shared.settings.current.additionalPaths.map(\.path), ["/q/web"])
    }
}
