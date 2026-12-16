import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Karar 191 (+ eki) — hesap geçişi HER ZAMAN dialogdan geçer: devam / yeni
/// oturum; kimliksiz terminalde yalnız `Switch`; task'e bağlı terminalde yeni
/// oturum yok; turn sürüyorsa aynı dialogda uyarı. Projects ajan satırında
/// hesap glifi yoktur (yalnız kart header'ında).
@MainActor
final class TerminalAccountSwitchRequestTests: XCTestCase {
    private static let work = ClaudeAccount(
        id: "work", email: "me@company.dev",
        createdAt: .distantPast, updatedAt: .distantPast, lastAuthenticatedAt: .distantPast
    )

    private func makeShell() async -> ShellContextFixture {
        let service = FakeClaudeAccountService(snapshot: ClaudeAccountsSnapshot(
            accounts: [Self.work], selection: .systemDefault, configDirectories: ["work": "/w/home"]
        ))
        let fixture = await ShellContextFixture.make(claudeAccounts: service)
        await fixture.context.claudeAccounts.load()
        return fixture
    }

    func testIdleTerminalStillAsksContinueOrNewSession() async throws {
        let fixture = await makeShell()
        let shell = fixture.context
        let meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        let dialog = try XCTUnwrap(shell.dialogs.switchTerminalAccountDialog)
        XCTAssertEqual(SwitchTerminalAccountDialogOverlay.title(dialog), "Switch to me@company.dev?")
        XCTAssertEqual(SwitchTerminalAccountDialogOverlay.choices(dialog).map(\.title), ["New Session", "Continue Session"])
        XCTAssertEqual(SwitchTerminalAccountDialogOverlay.choices(dialog).last?.isPrimary, true)
        XCTAssertFalse(dialog.isBusy)
        XCTAssertTrue(fixture.terminalService.claudeRestarts.isEmpty, "seçimden önce claude'a dokunulmaz")
    }

    func testWorkingTerminalShowsTheWarningLineInTheSameDialog() async throws {
        let fixture = await makeShell()
        let shell = fixture.context
        var meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))
        meta.status = .working
        fixture.terminalService.replaceSpawnedMeta(meta)

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        let dialog = try XCTUnwrap(shell.dialogs.switchTerminalAccountDialog)
        XCTAssertTrue(dialog.isBusy)
        XCTAssertEqual(SwitchTerminalAccountDialogOverlay.note(dialog), "Claude is working — switching stops the current turn.")
    }

    func testTerminalWithoutAConversationOnlyConfirmsTheSwitch() async throws {
        let fixture = await makeShell()
        let shell = fixture.context
        var meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))
        meta.claudeSessionID = nil
        fixture.terminalService.replaceSpawnedMeta(meta)

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        let choices = SwitchTerminalAccountDialogOverlay.choices(try XCTUnwrap(shell.dialogs.switchTerminalAccountDialog))
        XCTAssertEqual(choices.map(\.title), ["Switch"])
        XCTAssertEqual(choices.first?.continuesSession, false)
    }

    func testTaskBoundTerminalDoesNotOfferANewSession() async throws {
        let fixture = await makeShell()
        let shell = fixture.context
        let meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))
        shell.terminals.setCardBadge("DEMO-1", for: meta.id)

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        let dialog = try XCTUnwrap(shell.dialogs.switchTerminalAccountDialog)
        XCTAssertEqual(SwitchTerminalAccountDialogOverlay.choices(dialog).map(\.title), ["Continue Session"])
        XCTAssertTrue(SwitchTerminalAccountDialogOverlay.message(dialog).contains("task"))
    }

    func testChoosingTheTerminalsCurrentAccountOpensNothing() async throws {
        let fixture = await makeShell()
        let shell = fixture.context
        let meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))

        shell.requestTerminalAccountSwitch(meta.id, to: .systemDefault)

        XCTAssertNil(shell.dialogs.switchTerminalAccountDialog)
    }

    /// Ajan satırında sağlayıcı ikonunun yanında hesap glifi yok (kullanıcı
    /// isteği); tooltip ve `Claude Account ▸` alt menüsü kalır.
    func testProjectsAgentRowCarriesNoAccountGlyph() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Sidebar/WorkspaceRows.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(text.contains("TerminalAccountMarker"))
        XCTAssertTrue(text.contains("terminalAccountHelp"))
        XCTAssertTrue(text.contains("\"Claude Account\""))
    }
}
