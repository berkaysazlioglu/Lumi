import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// `start_terminal` ile açılan terminal, aracı çağıran ajanın çalıştığı (seçili)
/// terminalden seçimi ve klavyeyi almaz.
@MainActor
final class LumiTerminalToolboxSelectionTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!
    private var toolbox: LumiTerminalToolbox!

    override func setUp() async throws {
        let toasts = ToastStore(autoDismissAfter: 60)
        let api = Repo(name: "api", path: "/p/api", isGitRepo: true, source: .standalone)
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: toasts)
        let repos = RepoStore(service: FakeRepoService(repos: [api]))
        await repos.reload()
        let workspaces = ProjectWorkspaceStore(
            service: FakeWorkspaceService(), config: FakeConfigService(), repos: repos, toasts: toasts
        )
        workspaces.updateSidebarProjects([api.path])
        toolbox = LumiTerminalToolbox(
            terminals: terminals, workspaces: workspaces, repos: repos, transcripts: FakeTerminalTranscripts(),
            screenText: { _ in "" }, trust: FakeClaudeWorkspaceTrust(), customModels: { [] }, directoryExists: { _ in true }
        )
    }

    private func start() async throws -> TerminalMeta {
        let result = await toolbox.call(
            name: LumiTerminalTools.startTerminal, arguments: try JSONSerialization.data(withJSONObject: ["path": "/p/api"])
        )
        XCTAssertFalse(result.isError, result.text)
        let spawned = try XCTUnwrap(service.spawnedMetas.last)
        terminals.apply(.spawned(spawned))
        return spawned
    }

    func testStartedTerminalDoesNotTakeTheSelectionFromTheCallersTerminal() async throws {
        let caller = TerminalMeta(id: TerminalID(), name: "caller", repoPath: "/p/api", createdAt: Date(), provider: .claude)
        terminals.apply(.spawned(caller))

        let started = try await start()

        XCTAssertNotNil(terminals.meta(for: started.id))
        XCTAssertEqual(terminals.activeTerminalID, caller.id)
    }

    func testStartedTerminalIsSelectedWhenNothingElseIs() async throws {
        let started = try await start()

        XCTAssertEqual(terminals.activeTerminalID, started.id)
    }
}
