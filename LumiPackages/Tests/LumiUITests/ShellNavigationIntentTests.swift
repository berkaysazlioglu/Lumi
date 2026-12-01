import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Orta alan / kabuk koordinasyonu: sağ panel intent'lerinin hedefi (karar
/// 136), terminale gitme ve close-tab onayının metni.
@MainActor
final class ShellNavigationIntentTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    /// All Terminals'ta alpha'nın kartı seçili: sağ panelin hedefi alpha'dır.
    private func selectAlphaOnAllTerminals() async throws {
        shell.navigation.openTab("/r/alpha")
        let alpha = try await fixture.spawnTerminal(in: "/r/alpha")
        shell.navigation.setRoute(AllTerminalsRoute.route)
        shell.terminals.focus(alpha.id)
        XCTAssertEqual(shell.toolsRepoPath, "/r/alpha")
        XCTAssertNil(shell.activeRepoPath)
    }

    private func waitForViewer() async throws {
        let deadline = Date().addingTimeInterval(2)
        while !shell.fileViewer.isPresented, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Sağ panel intent'leri (karar 136)

    /// Karar 136 sağ paneli All Terminals'a açtı ama Explorer'daki tık
    /// `activeRepoPath`'e (nil) bakıp sessizce hiçbir şey yapmıyordu.
    func testPresentFileOnAllTerminalsOpensTheSelectedTerminalsCheckout() async throws {
        try await selectAlphaOnAllTerminals()

        shell.presentFile("README.md")
        try await waitForViewer()

        XCTAssertTrue(shell.fileViewer.isPresented)
        XCTAssertEqual(shell.fileViewer.repoPath, "/r/alpha")
    }

    func testPresentDiffOnAllTerminalsUsesThePanelTarget() async throws {
        try await selectAlphaOnAllTerminals()

        shell.presentDiff("README.md")
        try await waitForViewer()

        XCTAssertEqual(shell.fileViewer.repoPath, "/r/alpha")
    }

    func testRevealAndTrashOnAllTerminalsCarryThePanelTarget() async throws {
        var revealed: [String] = []
        var trashed: [String] = []
        let probe = Self.probe(
            from: shell,
            reveal: { revealed.append($0 + "|" + $1) },
            trash: { trashed.append($0 + "|" + $1) }
        )
        probe.navigation.openTab("/r/alpha")
        let alpha = try await fixture.spawnTerminal(in: "/r/alpha")
        probe.navigation.setRoute(AllTerminalsRoute.route)
        probe.terminals.focus(alpha.id)

        probe.reveal("Sources/main.swift")
        probe.trash("Sources/old.swift")

        XCTAssertEqual(revealed, ["/r/alpha|Sources/main.swift"])
        XCTAssertEqual(trashed, ["/r/alpha|Sources/old.swift"])
    }

    /// Serbest terminal seçiliyken panel hedefi yoktur (karar 108 kapısı) —
    /// dosya intent'leri ev dizinine düşmez.
    func testPanelIntentsAreInertForALooseTerminal() async throws {
        let home = try await fixture.spawnTerminal(in: "/Users/me")
        shell.navigation.setRoute(AllTerminalsRoute.route)
        shell.terminals.focus(home.id)

        shell.presentFile("README.md")
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertNil(shell.toolsRepoPath)
        XCTAssertFalse(shell.fileViewer.isPresented)
    }

    // MARK: - Terminale gitme

    func testSwitchToTerminalBringsAnotherCheckoutsCardOnScreen() async throws {
        shell.navigation.openTab("/r/beta")
        let beta = try await fixture.spawnTerminal(named: "b", in: "/r/beta")
        shell.navigation.openTab("/r/alpha")
        shell.navigation.setRoute(.content(TasksPanelSection.tasks.routeID))

        shell.switchToTerminal(beta.id)

        XCTAssertEqual(shell.navigation.activeRoute, .repo("/r/beta"))
        XCTAssertEqual(shell.terminals.activeTerminalID, beta.id)
    }

    /// Son checkout kapanınca orta alan Welcome çıkmazına değil All
    /// Terminals'a döner (karar 119'un evi).
    func testClosingTheLastCheckoutLandsOnAllTerminals() {
        shell.navigation.openTab("/r/alpha")

        shell.requestCloseTab("/r/alpha", repoName: "alpha")

        XCTAssertEqual(shell.navigation.activeRoute, AllTerminalsRoute.route)
        XCTAssertEqual(shell.activeTerminalScope, .all)
    }

    // MARK: - Close-tab onayı

    func testCloseTabDialogPluralizesAndNamesTheScope() {
        let single = CloseTabDialogState(repoPath: "/r/alpha", repoName: "alpha", minimizedCount: 1)
        let project = CloseTabDialogState(repoPath: "/r/alpha", repoName: "alpha", minimizedCount: 3, isProject: true)

        XCTAssertEqual(CloseTabDialogOverlay.title(single), "Close alpha?")
        XCTAssertEqual(
            CloseTabDialogOverlay.message(single),
            "1 minimized terminal will be closed and anything running in it will be stopped."
        )
        XCTAssertEqual(CloseTabDialogOverlay.title(project), "Remove alpha from Projects?")
        XCTAssertEqual(
            CloseTabDialogOverlay.message(project),
            "3 minimized terminals across this project's checkouts will be closed and anything running in them will be stopped."
        )
    }

    // MARK: - Yardımcı

    /// Aynı store'larla, kayıt tutan `reveal`/`trash` aksiyonlu ikinci bağlam.
    private static func probe(
        from context: ShellContext,
        reveal: @escaping @MainActor (String, String) -> Void,
        trash: @escaping @MainActor (String, String) -> Void
    ) -> ShellContext {
        ShellContext(
            navigation: context.navigation,
            layout: context.layout,
            dialogs: context.dialogs,
            terminals: context.terminals,
            repos: context.repos,
            workspaces: context.workspaces,
            quickCommands: context.quickCommands,
            favoriteFiles: context.favoriteFiles,
            git: context.git,
            plastic: context.plastic,
            commitAssistant: context.commitAssistant,
            agentHistory: context.agentHistory,
            fileViewer: context.fileViewer,
            settings: context.settings,
            remote: context.remote,
            sessionSchedule: context.sessionSchedule,
            promptQueue: context.promptQueue,
            looseTerminals: context.looseTerminals,
            toasts: context.toasts,
            onboarding: context.onboarding,
            usage: context.usage,
            deepSeek: context.deepSeek,
            deepSeekBalance: context.deepSeekBalance,
            claudeAccounts: context.claudeAccounts,
            codexAccounts: context.codexAccounts,
            terminalLinks: context.terminalLinks,
            computerAwake: context.computerAwake,
            resourceUsage: context.resourceUsage,
            appUpdate: context.appUpdate,
            orchestrator: context.orchestrator,
            viewProvider: context.viewProvider,
            highlighter: context.highlighter,
            markdownParser: context.markdownParser,
            actions: ShellActions(chooseFolder: { nil }, reveal: reveal, trash: trash)
        )
    }
}
