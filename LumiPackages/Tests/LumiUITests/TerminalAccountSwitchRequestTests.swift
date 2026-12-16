import Foundation
import LumiKit
import LumiState
import LumiTestSupport
import XCTest
@testable import LumiUI

/// Karar 191 — çalışan terminalde hesap değişimi önce onay ister (yeniden
/// başlatma turn'ü keser); boştaki terminalde onaysız yapılır.
@MainActor
final class TerminalAccountSwitchRequestTests: XCTestCase {
    func testWorkingTerminalAsksForConfirmationBeforeRestarting() async throws {
        let fixture = await ShellContextFixture.make()
        let shell = fixture.context
        var meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))
        meta.status = .working
        fixture.terminalService.replaceSpawnedMeta(meta)

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        XCTAssertEqual(shell.dialogs.switchTerminalAccountDialog?.terminalID, meta.id)
        XCTAssertEqual(shell.dialogs.switchTerminalAccountDialog?.target, .account("work"))
        XCTAssertTrue(fixture.terminalService.claudeRestarts.isEmpty, "onaydan önce claude'a dokunulmaz")
        XCTAssertTrue(SwitchTerminalAccountDialogOverlay.message(try XCTUnwrap(shell.dialogs.switchTerminalAccountDialog))
            .contains("stops the current turn"))
    }

    func testIdleTerminalSwitchesWithoutADialog() async throws {
        let fixture = await ShellContextFixture.make()
        let shell = fixture.context
        let meta = try XCTUnwrap(shell.terminals.spawn(in: "/repo", command: "claude"))

        shell.requestTerminalAccountSwitch(meta.id, to: .account("work"))

        XCTAssertNil(shell.dialogs.switchTerminalAccountDialog)
    }
}
