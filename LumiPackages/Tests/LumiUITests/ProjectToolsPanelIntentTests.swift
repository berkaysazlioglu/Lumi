import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Sağ proje panelinin dosya eylemleri hedef checkout'u AÇIKÇA taşır.
///
/// Karar 136'dan beri panel All Terminals / Custom View'da da açılır ve
/// seçili terminalin checkout'unu gösterir; orada `activeRepoPath` nil olduğu
/// için `presentFile(_:)` ailesi Explorer tıklamalarını sessizce yutuyordu.
@MainActor
final class ProjectToolsPanelIntentTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private let checkout = "/projects/game"

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private func waitForViewer() async throws {
        let deadline = Date().addingTimeInterval(2)
        while !shell.fileViewer.isPresented, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testPresentFileWorksWithoutARepoRoute() async throws {
        shell.navigation.setRoute(AllTerminalsRoute.route)
        XCTAssertNil(shell.activeRepoPath, "All Terminals'ta repo route'u yok")

        shell.presentFile("README.md", in: checkout)
        try await waitForViewer()

        XCTAssertTrue(shell.fileViewer.isPresented)
        XCTAssertEqual(shell.fileViewer.repoPath, checkout)
    }

    func testPresentDiffUsesTheGivenCheckoutNotTheActiveRepo() async throws {
        shell.navigation.openTab("/projects/other")

        shell.presentDiff("Sources/main.swift", in: checkout)
        try await waitForViewer()

        XCTAssertEqual(shell.fileViewer.repoPath, checkout, "panelin checkout'u aktif repo'yu ezer")
    }

    func testPresentCommitOpensTheGivenCheckout() async throws {
        fixture.stop()
        let git = FakeGitService()
        await git.setCommitFiles([CommitFile(path: "Sources/main.swift", status: .modified)])
        fixture = await ShellContextFixture.make(git: git)
        shell.navigation.setRoute(AllTerminalsRoute.route)
        let commit = GitCommit(hash: "abc1234567", shortHash: "abc1234", message: "Fix", author: "me", date: .now)

        shell.presentCommit(commit, in: checkout)
        try await waitForViewer()

        XCTAssertTrue(shell.fileViewer.isPresented)
        XCTAssertEqual(shell.fileViewer.repoPath, checkout)
    }

    /// Explorer'ın ↻'u ağacı ve checkout'un git durumunu birlikte tazeler;
    /// git olmayan checkout'ta git komutu koşmaz (karar 84).
    func testRefreshProjectToolsReloadsTreeAndGitOnlyForGitCheckouts() async {
        fixture.stop()
        let repos = FakeRepoService()
        await repos.setCapabilities(ProjectCapabilities(isGitRepo: true), for: checkout)
        await repos.setCapabilities(ProjectCapabilities(), for: "/projects/plain")
        let git = FakeGitService()
        fixture = await ShellContextFixture.make(repo: repos, git: git)

        await shell.refreshProjectTools(checkout)
        await shell.refreshProjectTools("/projects/plain")

        let treeCalls = await repos.fileTreeCalls
        let statusCalls = await git.statusCallCount
        XCTAssertEqual(treeCalls, [checkout, "/projects/plain"])
        XCTAssertEqual(statusCalls, 1, "git olmayan checkout'ta git sorulmaz")
        XCTAssertTrue(shell.git.isChangesLoaded(checkout))
    }

    func testHeaderTitleNamesEveryHeadState() {
        XCTAssertEqual(SourceControlHeader.title(for: .loading), "Loading…")
        XCTAssertEqual(SourceControlHeader.title(for: .branch("main")), "main")
        XCTAssertEqual(SourceControlHeader.title(for: .detached(shortHash: "0123456")), "HEAD detached at 0123456")
        XCTAssertEqual(SourceControlHeader.title(for: .unborn), "No commits yet")
    }
}
