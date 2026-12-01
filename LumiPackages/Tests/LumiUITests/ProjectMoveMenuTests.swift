import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Karar 162: proje menüsündeki `Move` alt menüsü — sürükle-bırakın klavye /
/// VoiceOver karşılığı; uçlardaki eylemler kapalıdır.
@MainActor
final class ProjectMoveMenuTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private let paths = ["/p/a", "/p/b", "/p/c"]

    override func setUp() async throws {
        let repos = FakeRepoService()
        await repos.setRepos(paths.map { Repo(name: ($0 as NSString).lastPathComponent, path: $0, isGitRepo: true, source: .standalone) })
        fixture = await ShellContextFixture.make(repo: repos)
        await shell.repos.reload()
        let saved = paths
        try await fixture.config.updateConfig { $0.sidebarProjectPaths = saved }
        await shell.workspaces.load()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    func testEdgesDisableTheirDirection() throws {
        XCTAssertEqual(enabledMoves(for: "/p/a"), ["Move Down", "Move to Bottom"])
        XCTAssertEqual(enabledMoves(for: "/p/b"), ["Move Up", "Move Down", "Move to Top", "Move to Bottom"])
        XCTAssertEqual(enabledMoves(for: "/p/c"), ["Move Up", "Move to Top"])
    }

    func testMoveToTopReordersProjects() async throws {
        try perform("Move to Top", for: "/p/c")
        try await waitForOrder(["/p/c", "/p/a", "/p/b"])

        try perform("Move Down", for: "/p/c")
        try await waitForOrder(["/p/a", "/p/c", "/p/b"])
    }

    func testSingleProjectHasNoMoveMenu() async throws {
        try await fixture.config.updateConfig { $0.sidebarProjectPaths = ["/p/a"] }
        await shell.workspaces.load()
        let project = try XCTUnwrap(shell.repos.repo(at: "/p/a"))

        XCTAssertTrue(ProjectsPanel.moveItems(project, shell: shell).isEmpty)
    }

    // MARK: - Yardımcılar

    private func moveSubmenu(for path: String) throws -> [PopoverMenu.Item] {
        let project = try XCTUnwrap(shell.repos.repo(at: path))
        for case .submenu("Move", _, _, let items) in ProjectsPanel.moveItems(project, shell: shell) {
            return items
        }
        XCTFail("Move alt menüsü yok")
        return []
    }

    private func enabledMoves(for path: String) -> [String] {
        let items = (try? moveSubmenu(for: path)) ?? []
        return items.compactMap { item in
            guard case .action(let title, _, _, let isEnabled, _) = item, isEnabled else { return nil }
            return title
        }
    }

    private func perform(_ title: String, for path: String) throws {
        for case .action(title, _, _, true, let action) in try moveSubmenu(for: path) {
            return action()
        }
        XCTFail("\(title) etkin değil")
    }

    private func waitForOrder(_ expected: [String]) async throws {
        let deadline = Date().addingTimeInterval(2)
        while shell.workspaces.addedProjects.map(\.path) != expected {
            if Date() > deadline { return XCTFail("sıra \(expected) olmadı") }
            try await Task.sleep(for: .milliseconds(5))
        }
        let saved = await fixture.config.config().sidebarProjectPaths
        XCTAssertEqual(saved, expected)
    }
}
