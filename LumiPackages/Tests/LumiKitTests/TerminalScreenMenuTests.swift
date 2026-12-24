import XCTest
@testable import LumiKit

/// Karar 211: Claude'un TUI menülerinin ekrandan okunması. Örnekler Claude
/// Code 2.1.358'in gerçek ekranlarıdır.
final class TerminalScreenMenuTests: XCTestCase {
    private func lines(_ screen: String) -> [String] { screen.components(separatedBy: "\n") }

    static let bashPrompt = """
    ❯ Run python3 -c "print(42)" > out.txt
      Writing 42 to out.txt via python3
    ────────────────────────────────────────────────────────────
     Bash command
     Write 42 to out.txt via python3
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
     python3 -c "print(42)" > out.txt
    ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
     Do you want to proceed?
     ❯ 1. Yes
       2. Yes, and always allow access to /private/tmp/proj from this
          project
       3. Yes, and switch to auto mode · auto mode handles these prompts for you
       4. No

     tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
    """

    func testPermissionMenuJoinsWrappedLabelsAndStopsAtTheHints() throws {
        let menu = try XCTUnwrap(TerminalScreenMenu.parse(lines(Self.bashPrompt)))
        XCTAssertEqual(menu.title, "Do you want to proceed?")
        XCTAssertEqual(menu.context, "Bash command\nWrite 42 to out.txt via python3\npython3 -c \"print(42)\" > out.txt")
        XCTAssertEqual(menu.options.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(menu.options[1].label, "Yes, and always allow access to /private/tmp/proj from this project")
        XCTAssertTrue(menu.options[3].isRejection)
        XCTAssertFalse(menu.options.contains(where: \.takesText))
    }

    /// Planın kendi numaralı listesi menü sayılmaz; metin isteyen seçenek
    /// altındaki ipucunu etiketine katmaz.
    func testPlanMenuIgnoresThePlansOwnList() throws {
        let menu = try XCTUnwrap(TerminalScreenMenu.parse(lines("""
           Ready to code?
           1. notes.txt dosyasının sonuna x ekle
           2. Doğrula
          ────────────────────────────────────────────────────────────
           Would you like to proceed?
             1. Yes, and use auto mode
             2. Yes, manually approve edits
           ❯ 3. Tell Claude what to change
                shift+tab to approve with this feedback
           ctrl+g to edit in Vim · esc to cancel
        """)))
        XCTAssertEqual(menu.options.map(\.label), [
            "Yes, and use auto mode", "Yes, manually approve edits", "Tell Claude what to change",
        ])
        XCTAssertEqual(menu.options.map(\.takesText), [false, false, true])
    }

    func testScreensWithoutAMenuAreNil() {
        XCTAssertNil(TerminalScreenMenu.parse([]))
        XCTAssertNil(TerminalScreenMenu.parse(lines("⏺ Adımlar:\n  1. oku\n  2. yaz\n❯ \n  ⏸ manual mode on")))
        XCTAssertNil(TerminalScreenMenu.parse(lines("❯ 1. tek satırlık prompt")), "tek seçenek menü değildir")
    }

    /// Aynı seçenekli iki izin, açıklamasıyla ayırt edilir.
    func testMenusForDifferentRequestsDiffer() {
        let other = Self.bashPrompt.replacingOccurrences(of: "print(42)", with: "print(43)")
        XCTAssertNotEqual(TerminalScreenMenu.parse(lines(Self.bashPrompt)), TerminalScreenMenu.parse(lines(other)))
    }

    func testFramedMenuOfOlderVersions() {
        let menu = TerminalScreenMenu.parse(lines("""
        │ Do you want to proceed?   │
        │ ❯ 1. Yes                  │
        │   2. No                   │
        """))
        XCTAssertEqual(menu?.options.map(\.label), ["Yes", "No"])
        XCTAssertEqual(menu?.title, "Do you want to proceed?")
    }

    // MARK: - /rewind

    static let rewindList = """
    ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔
      Rewind
      Restore the code and/or conversation to the point before…
        Reply only: devam
        No code changes
      ❯ Reply only: çok satırlı…
        No code changes
        (current)
      ↑/↓ to navigate · enter to continue · esc to cancel
    """

    func testRewindListReportsTheMarkedRow() {
        XCTAssertTrue(TerminalRewindScreen.isListOpen(lines(Self.rewindList)))
        XCTAssertEqual(TerminalRewindScreen.markedRow(lines(Self.rewindList)), "Reply only: çok satırlı…")
        XCTAssertNil(TerminalRewindScreen.markedRow(lines("❯ prompt")), "liste açık değil")
    }

    func testRewindRowsMatchTheFirstLineOfThePrompt() {
        let prompt = "Reply only: çok satırlı\nikinci satır"
        XCTAssertTrue(TerminalRewindScreen.matches(row: "Reply only: çok satırlı…", prompt: prompt))
        XCTAssertTrue(TerminalRewindScreen.matches(row: "Reply only: çok…", prompt: prompt), "uzun satır kesilir")
        XCTAssertFalse(TerminalRewindScreen.matches(row: "Reply only: çok", prompt: prompt))
        XCTAssertFalse(TerminalRewindScreen.matches(row: "…", prompt: prompt))
        XCTAssertFalse(TerminalRewindScreen.matches(row: "(current)", prompt: ""))
    }

    // MARK: - İzin modu

    func testPermissionModeIsReadFromTheFooter() {
        XCTAssertEqual(ClaudePermissionMode.onScreen(["❯ ", "  Haiku | proj", "  ⏸ manual mode on · ← for agents"]), .manual)
        XCTAssertEqual(ClaudePermissionMode.onScreen(["  ⏵⏵ accept edits on (shift+tab to cycle) · esc to interrupt"]), .acceptEdits)
        XCTAssertEqual(ClaudePermissionMode.onScreen(["  ⏸ plan mode on", "", ""]), .plan)
        XCTAssertEqual(ClaudePermissionMode.onScreen(["  ⏵⏵ auto mode on (shift+tab to cycle)"]), .auto)
        XCTAssertNil(ClaudePermissionMode.onScreen(lines(Self.bashPrompt)), "menü açıkken alt satır yoktur")
        XCTAssertNil(ClaudePermissionMode.onScreen(["⏺ auto mode on yazdım"]), "metinde geçmesi yetmez")
    }
}
