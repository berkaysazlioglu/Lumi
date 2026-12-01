import LumiKit
import XCTest
@testable import LumiUI

/// Hızlı komut modalının taslak durumu (karar 92/93) — view'sız.
final class QuickCommandDraftsTests: XCTestCase {
    private let project = "/p"

    private func action(_ id: String, _ name: String = "Build") -> ProjectQuickCommand {
        ProjectQuickCommand(id: id, projectPath: project, name: name, script: "make")
    }

    private func startApp(_ id: String = "s") -> ProjectQuickCommand {
        ProjectQuickCommand(id: id, projectPath: project, name: "Start App", script: "open .", role: .startApp)
    }

    private func saved(_ commands: [ProjectQuickCommand]) -> QuickCommandDrafts.Saved {
        QuickCommandDrafts.Saved(commands: commands)
    }

    // MARK: - İlk seçim

    func testInitialSelectionPrefersSavedStartApp() {
        var drafts = QuickCommandDrafts()
        drafts.selectInitial(in: saved([action("a"), startApp()]), projectPath: project)
        XCTAssertEqual(drafts.selectedID, "s")
    }

    func testInitialSelectionFallsBackToFirstActionWithoutStartApp() {
        var drafts = QuickCommandDrafts()
        drafts.selectInitial(in: saved([action("a"), action("b")]), projectPath: project)
        XCTAssertEqual(drafts.selectedID, "a")
    }

    func testEmptyProjectOpensABlankStartAppDraftThatIsNotAChange() {
        var drafts = QuickCommandDrafts()
        let none = saved([])
        drafts.selectInitial(in: none, projectPath: project)

        let id = try? XCTUnwrap(drafts.selectedID)
        XCTAssertEqual(drafts.startAppID(in: none), id)
        XCTAssertEqual(drafts.command(id ?? "", in: none)?.role, .startApp)
        XCTAssertFalse(drafts.hasChanges(id ?? "", in: none), "boş Start App taslağı \"Not set\" der")
    }

    func testReselectingStartAppReusesTheSameBlankDraft() {
        var drafts = QuickCommandDrafts()
        let none = saved([])
        drafts.selectStartApp(in: none, projectPath: project)
        let first = drafts.selectedID
        drafts.addAction(projectPath: project)
        drafts.selectStartApp(in: none, projectPath: project)
        XCTAssertEqual(drafts.selectedID, first)
    }

    // MARK: - Düzenleme

    func testEditingKeepsDraftAcrossSelectionAndDiscardRevertsIt() {
        var drafts = QuickCommandDrafts()
        let state = saved([action("a")])
        var edited = action("a", "Release")
        edited.script = "make release"
        drafts.update(edited)
        drafts.selectedID = "s"

        XCTAssertTrue(drafts.hasChanges("a", in: state))
        XCTAssertEqual(drafts.rows(in: state).map(\.name), ["Release"], "liste taslağı gösterir")

        drafts.discard("a")
        XCTAssertFalse(drafts.hasChanges("a", in: state))
        XCTAssertEqual(drafts.rows(in: state).map(\.name), ["Build"])
    }

    func testNewActionsAreListedAfterSavedOnesAndSelected() {
        var drafts = QuickCommandDrafts()
        drafts.addAction(projectPath: project)
        let newID = drafts.selectedID

        let rows = drafts.rows(in: saved([action("a")]))
        XCTAssertEqual(rows.map(\.id), ["a", newID].compactMap { $0 })
        XCTAssertTrue(drafts.hasChanges(newID ?? "", in: saved([action("a")])), "kaydedilmemiş yeni action değişikliktir")
    }

    // MARK: - Kayıt

    func testSavingClearsTheDraftUnlessTheUserKeptTyping() {
        var drafts = QuickCommandDrafts()
        var submitted = action("a")
        submitted.script = "make all"
        drafts.update(submitted)
        drafts.didSave(submitted, in: saved([submitted]), projectPath: project)
        XCTAssertNil(drafts.drafts["a"])

        var newer = submitted
        newer.script = "make all -j8"
        drafts.update(newer)
        drafts.didSave(submitted, in: saved([submitted]), projectPath: project)
        XCTAssertEqual(drafts.drafts["a"], newer, "kayıt sırasında yazılan korunur")
    }

    func testSavingAnEmptiedStartAppReopensABlankDraft() {
        var drafts = QuickCommandDrafts()
        var emptied = startApp()
        emptied.script = ""
        drafts.update(emptied)

        drafts.didSave(emptied, in: saved([]), projectPath: project)   // store sildi (karar 93)

        XCTAssertNotEqual(drafts.selectedID, "s")
        XCTAssertEqual(drafts.command(drafts.selectedID ?? "", in: saved([]))?.role, .startApp)
    }

    // MARK: - Silme

    func testRemovingAnActionSelectsTheNextOneAndAsksToDeleteSaved() {
        var drafts = QuickCommandDrafts()
        let state = saved([action("a"), action("b")])
        drafts.selectedID = "a"

        let removal = drafts.remove("a", in: state)

        XCTAssertEqual(removal, .action(deleteSaved: true))
        XCTAssertEqual(drafts.selectedID, "b")
    }

    func testRemovingAnUnsavedActionNeedsNoDiskWrite() {
        var drafts = QuickCommandDrafts()
        drafts.addAction(projectPath: project)
        let id = drafts.selectedID ?? ""

        XCTAssertEqual(drafts.remove(id, in: saved([])), .action(deleteSaved: false))
        XCTAssertTrue(drafts.rows(in: saved([])).isEmpty)
        XCTAssertNil(drafts.selectedID)
    }

    func testClearingStartAppKeepsItsRow() {
        var drafts = QuickCommandDrafts()
        let state = saved([startApp()])
        drafts.selectStartApp(in: state, projectPath: project)

        XCTAssertEqual(drafts.remove("s", in: state), .startApp(deleteSaved: true))
        drafts.selectStartApp(in: saved([]), projectPath: project)
        XCTAssertEqual(drafts.command(drafts.selectedID ?? "", in: saved([]))?.role, .startApp)
    }
}
