import Foundation
import LumiKit
import XCTest
@testable import LumiState

/// Settings'in içinden açılan onaylar Settings'i kapatmaz, üstüne biner;
/// onay kapanınca Settings'e dönülür (`ActiveDialog.stacksOverSettings`).
@MainActor
final class DialogRouterSettingsStackTests: XCTestCase {
    private var router: DialogRouter!

    override func setUp() async throws {
        router = DialogRouter()
    }

    private var removePath: ActiveDialog {
        .removeProjectPath(RemoveProjectPathDialogState(
            entry: AdditionalPath(id: "p1", path: "~/Projects", type: .root),
            affectedProjects: ["alpha"]
        ))
    }

    /// Sabit tarih: her erişimde aynı değer (dialog eşitliği tarihleri de karşılaştırır).
    private let removeAccount: ActiveDialog = {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        return .removeClaudeAccount(RemoveClaudeAccountDialogState(
            account: ClaudeAccount(
                id: "a1", email: "dev@example.com",
                createdAt: date, updatedAt: date, lastAuthenticatedAt: date
            ),
            isActive: false
        ))
    }()

    // MARK: - Settings'in üstünde

    func testConfirmationPresentedFromSettingsKeepsSettingsOpenBeneath() {
        router.openSettings()

        router.present(removePath)

        XCTAssertEqual(router.active, removePath)
        XCTAssertTrue(router.isSettingsBeneath)
        XCTAssertTrue(router.isSettingsOpen, "Settings altta çizilmeye devam eder")
        XCTAssertNotNil(router.removeProjectPathDialog)
    }

    func testDismissingTheConfirmationReturnsToSettings() {
        router.openSettings()
        router.present(.regenerateMobileToken)

        router.dismiss(.regenerateMobileToken)

        XCTAssertEqual(router.active, .settings)
        XCTAssertFalse(router.isSettingsBeneath)
        XCTAssertTrue(router.isSettingsOpen)
    }

    /// Hesap silme onayı önceden Settings'i kapatıyordu; artık o da üstüne biner.
    func testAccountRemovalFromSettingsReturnsToSettings() {
        router.openSettings()
        router.present(removeAccount)
        XCTAssertTrue(router.isSettingsOpen)

        router.dismiss(removeAccount)

        XCTAssertEqual(router.active, .settings)
    }

    func testSettingsCloseWhileConfirmationIsOpenOnlyClosesTheConfirmation() {
        router.openSettings()
        router.present(removePath)

        router.dismissSettings()
        XCTAssertEqual(router.active, .settings, "Esc / dışarı tıklama önce onayı kapatır")

        router.dismissSettings()
        XCTAssertEqual(router.active, .none)
        XCTAssertFalse(router.isSettingsOpen)
    }

    /// `isSettingsOpen = false` bayrak adaptörü üstteki onayı kapatmaz.
    func testSettingsFlagCannotCloseTheConfirmationOnTop() {
        router.openSettings()
        router.present(removePath)

        router.isSettingsOpen = false

        XCTAssertEqual(router.active, removePath)
        XCTAssertTrue(router.isSettingsOpen)
    }

    // MARK: - Settings yokken

    func testConfirmationWithoutSettingsClosesToNothing() {
        router.present(.regenerateMobileToken)
        XCTAssertFalse(router.isSettingsBeneath)
        XCTAssertFalse(router.isSettingsOpen)

        router.dismiss(.regenerateMobileToken)

        XCTAssertEqual(router.active, .none)
    }

    // MARK: - Settings'in yerini alanlar

    func testNonSettingsDialogReplacesSettingsAndTheConfirmation() {
        router.openSettings()
        router.present(removePath)

        router.present(.repoSelector)

        XCTAssertEqual(router.active, .repoSelector)
        XCTAssertFalse(router.isSettingsBeneath)
        XCTAssertFalse(router.isSettingsOpen)
        router.dismiss(.repoSelector)
        XCTAssertEqual(router.active, .none, "Settings geri gelmez — yerini başka modal aldı")
    }

    /// Quit iptali `.terminateLater`'ı yanıtlamak zorunda: Settings'in üstüne
    /// binmez, onu kapatır; doğrudan `active` yazımı bayrağı sızdırmaz.
    func testQuitDialogDoesNotStackOverSettings() {
        router.openSettings()
        router.present(removePath)

        router.presentQuitDialog(terminalCount: 2)

        XCTAssertFalse(router.isSettingsBeneath)
        XCTAssertFalse(router.isSettingsOpen)
        router.resolveQuit(false)
        XCTAssertEqual(router.active, .none)
    }

    func testDismissAllClosesSettingsBeneathToo() {
        router.openSettings()
        router.present(removePath)

        router.dismiss()

        XCTAssertEqual(router.active, .none)
        XCTAssertFalse(router.isSettingsOpen)
    }

    func testStackingDialogsAreExactlyTheSettingsConfirmations() {
        XCTAssertTrue(removePath.stacksOverSettings)
        XCTAssertTrue(ActiveDialog.regenerateMobileToken.stacksOverSettings)
        XCTAssertTrue(removeAccount.stacksOverSettings)
        XCTAssertTrue(ActiveDialog.installUpdate(
            InstallUpdateDialogState(version: "1.0", terminalCount: 0, isScheduledOnQuit: false)
        ).stacksOverSettings)
        XCTAssertFalse(ActiveDialog.settings.stacksOverSettings)
        XCTAssertFalse(ActiveDialog.quit(terminalCount: 1).stacksOverSettings)
        XCTAssertFalse(ActiveDialog.repoSelector.stacksOverSettings)
        XCTAssertFalse(ActiveDialog.onboarding.stacksOverSettings)
    }

    func testNewConfirmationsBlockTerminalInput() {
        router.present(removePath)
        XCTAssertTrue(router.isInputBlockingOverlayOpen)
        router.present(.regenerateMobileToken)
        XCTAssertTrue(router.isInputBlockingOverlayOpen)
    }

    // MARK: - Etkilenen projeler

    private func repo(_ name: String, _ path: String, _ source: RepoSource) -> Repo {
        Repo(name: name, path: path, isGitRepo: true, source: source)
    }

    func testRootRemovalAffectsOnlyProjectsFoundUnderThatRoot() {
        let projects = [
            repo("alpha", "/Users/me/Projects/alpha", .additionalRoot(path: "~/Projects", label: nil)),
            repo("beta", "/Users/me/Projects/beta", .additionalRoot(path: "~/Projects/", label: nil)),
            repo("gamma", "/Users/me/Work/gamma", .additionalRoot(path: "~/Work", label: nil)),
            repo("solo", "/Users/me/solo", .standalone),
        ]
        let entry = AdditionalPath(id: "r", path: "~/Projects", type: .root)

        XCTAssertEqual(
            RemoveProjectPathDialogState.projectNames(removedWith: entry, from: projects),
            ["alpha", "beta"],
            "aynı klasör tilde / son eğik çizgi farkıyla da eşleşir"
        )
    }

    func testRepoRemovalAffectsOnlyThatStandaloneProject() {
        let home = NSHomeDirectory()
        let projects = [
            repo("solo", "\(home)/solo", .standalone),
            repo("other", "\(home)/other", .standalone),
            repo("nested", "\(home)/Projects/solo", .additionalRoot(path: "~/Projects", label: nil)),
        ]
        let entry = AdditionalPath(id: "s", path: "~/solo", type: .repo)

        XCTAssertEqual(RemoveProjectPathDialogState.projectNames(removedWith: entry, from: projects), ["solo"])
    }

    /// Aynı klasör bir kökün altında da bulunduysa keşif onu kök kaynağıyla
    /// yazar; tekil kaydı kaldırmak projeyi panelden düşürmez.
    func testRepoAlsoFoundUnderARootIsNotAffected() {
        let projects = [repo("shared", "/Users/me/Projects/shared", .additionalRoot(path: "/Users/me/Projects", label: nil))]
        let entry = AdditionalPath(id: "s", path: "/Users/me/Projects/shared", type: .repo)

        XCTAssertEqual(RemoveProjectPathDialogState.projectNames(removedWith: entry, from: projects), [])
    }
}
