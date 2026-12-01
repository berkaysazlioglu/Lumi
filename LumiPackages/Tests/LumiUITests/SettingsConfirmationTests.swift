import Foundation
import LumiKit
import LumiState
import SwiftUI
import XCTest
@testable import LumiUI

/// Settings ▸ General'de proje yolu kaldırma ve Remote ▸ Mobile ▸ Regenerate
/// Token onaylı akışları; onayların Settings'in üstünde çizilmesi.
@MainActor
final class SettingsConfirmationTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private func addRoot(_ path: String = "/tmp/lumi-roots") -> AdditionalPath {
        shell.settings.addAdditionalPath(path, type: .root)
        return shell.settings.current.additionalPaths.first { $0.path == path }!
    }

    // MARK: - Proje yolu kaldırma

    func testRemovingAProjectPathAsksFirst() {
        let entry = addRoot()
        shell.dialogs.openSettings()

        shell.requestRemoveProjectPath(entry)

        XCTAssertEqual(shell.dialogs.removeProjectPathDialog?.entry, entry)
        XCTAssertTrue(shell.settings.current.additionalPaths.contains(entry), "onaydan önce silinmez")
        XCTAssertTrue(shell.dialogs.isSettingsOpen, "Settings altta açık kalır")
    }

    func testConfirmRemovesThePathAndReturnsToSettings() {
        let entry = addRoot()
        shell.dialogs.openSettings()
        shell.requestRemoveProjectPath(entry)

        shell.confirmRemoveProjectPath()

        XCTAssertFalse(shell.settings.current.additionalPaths.contains { $0.id == entry.id })
        XCTAssertEqual(shell.dialogs.active, .settings)
    }

    func testCancelKeepsThePathAndReturnsToSettings() {
        let entry = addRoot()
        shell.dialogs.openSettings()
        shell.requestRemoveProjectPath(entry)

        shell.cancelRemoveProjectPath()

        XCTAssertTrue(shell.settings.current.additionalPaths.contains(entry))
        XCTAssertEqual(shell.dialogs.active, .settings)
    }

    func testConfirmWithoutAnOpenDialogDoesNothing() {
        let entry = addRoot()

        shell.confirmRemoveProjectPath()

        XCTAssertTrue(shell.settings.current.additionalPaths.contains(entry))
    }

    // MARK: - Token yenileme

    func testRegenerateTokenAsksFirstAndRunsOnlyOnConfirm() async throws {
        let before = shell.remote.config.token

        shell.requestRegenerateMobileToken()
        XCTAssertTrue(shell.dialogs.isPresenting(.regenerateMobileToken))
        XCTAssertEqual(shell.remote.config.token, before, "onaydan önce yenilenmez")

        shell.confirmRegenerateMobileToken()
        XCTAssertEqual(shell.dialogs.active, .none, "Remote route'undan açıldı — kabuğa döner")
        try await waitUntil { self.shell.remote.config.token != before }
    }

    func testCancelledRegenerateKeepsTheToken() async {
        let before = shell.remote.config.token
        shell.dialogs.openSettings()
        shell.requestRegenerateMobileToken()

        shell.cancelRegenerateMobileToken()
        await Task.yield()

        XCTAssertEqual(shell.remote.config.token, before)
        XCTAssertEqual(shell.dialogs.active, .settings, "Settings ▸ Remote'tan açıldı — Settings'e döner")
    }

    // MARK: - Çizim katmanı

    private func descriptor(
        _ id: OverlayID,
        layer: OverlayDescriptor.Layer = .standard,
        isPresented: @escaping @MainActor (ShellContext) -> Bool
    ) -> OverlayDescriptor {
        OverlayDescriptor(id: id, layer: layer, isPresented: isPresented, makeView: { AnyView(EmptyView()) })
    }

    /// Feature onayları kabuktan (Settings'ten) ÖNCE kaydedilir; yine de
    /// Settings'in üstünde çizilmelidirler.
    func testDialogLayerDrawsAboveSettingsRegardlessOfRegistrationOrder() {
        var registry = OverlayRegistry()
        registry.register(descriptor(.removeClaudeAccountDialog, layer: .dialog) { $0.dialogs.removeClaudeAccountDialog != nil })
        registry.register(descriptor(.regenerateMobileTokenDialog, layer: .dialog) {
            $0.dialogs.isPresenting(.regenerateMobileToken)
        })
        registry.register(descriptor(.settings) { $0.dialogs.isSettingsOpen })
        registry.register(descriptor(.toasts) { !$0.toasts.toasts.isEmpty })

        shell.dialogs.openSettings()
        shell.requestRegenerateMobileToken()
        shell.toasts.show(.info, title: "hello")

        XCTAssertEqual(
            registry.presented(in: shell).map(\.id),
            [.settings, .toasts, .regenerateMobileTokenDialog]
        )
    }

    func testStandardOverlaysKeepRegistrationOrder() {
        var registry = OverlayRegistry()
        registry.register(descriptor(.focusModeBar) { _ in true })
        registry.register(descriptor(.quitDialog, layer: .dialog) { _ in true })
        registry.register(descriptor(.toasts) { _ in true })
        registry.register(descriptor(.closeTabDialog, layer: .dialog) { _ in true })

        XCTAssertEqual(
            registry.presented(in: shell).map(\.id),
            [.focusModeBar, .toasts, .quitDialog, .closeTabDialog]
        )
    }

    func testDescriptorsDefaultToTheStandardLayer() {
        let plain = OverlayDescriptor(id: .toasts, isPresented: { _ in true }, makeView: { AnyView(EmptyView()) })
        XCTAssertEqual(plain.layer, .standard)
    }

    // MARK: - Metinler

    private func state(_ type: AdditionalPath.PathType, _ projects: [String]) -> RemoveProjectPathDialogState {
        RemoveProjectPathDialogState(
            entry: AdditionalPath(id: "x", path: "~/Projects", type: type),
            affectedProjects: projects
        )
    }

    func testRootMessageNamesTheProjectsThatLeaveTheProjectsPanel() {
        let message = RemoveProjectPathDialogOverlay.message(state(.root, ["alpha", "beta"]))
        XCTAssertTrue(message.contains("2 projects"))
        XCTAssertTrue(message.contains("“alpha”, “beta”"))
        XCTAssertTrue(message.contains("leave the Projects panel"))
        XCTAssertEqual(RemoveProjectPathDialogOverlay.title(state(.root, [])), "Remove Root Directory?")
    }

    func testRootMessageUsesSingularForOneProject() {
        let message = RemoveProjectPathDialogOverlay.message(state(.root, ["alpha"]))
        XCTAssertTrue(message.contains("1 project found under it leaves"))
    }

    func testLongProjectListsAreShortened() {
        let names = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(RemoveProjectPathDialogOverlay.listed(names), "“a”, “b”, “c” and 2 more")
    }

    func testRootWithoutProjectsInThePanelSaysSo() {
        let message = RemoveProjectPathDialogOverlay.message(state(.root, []))
        XCTAssertTrue(message.contains("None of them are in your Projects panel"))
    }

    func testRepoMessageNamesTheRepository() {
        let message = RemoveProjectPathDialogOverlay.message(state(.repo, ["solo"]))
        XCTAssertTrue(message.contains("“solo” leaves the Projects panel"))
        XCTAssertEqual(RemoveProjectPathDialogOverlay.title(state(.repo, ["solo"])), "Remove Repository?")
    }

    func testNoteSaysNothingOnDiskIsDeleted() {
        let note = RemoveProjectPathDialogOverlay.note(state(.root, []))
        XCTAssertTrue(note.hasPrefix("~/Projects"))
        XCTAssertTrue(note.contains("Nothing on disk is deleted"))
    }

    func testRegenerateMessageSaysPairedPhonesDisconnect() {
        XCTAssertTrue(RegenerateMobileTokenDialogOverlay.message.contains("disconnected"))
        XCTAssertTrue(RegenerateMobileTokenDialogOverlay.message.contains("scans the new code"))
    }

    // MARK: - Yardımcı

    private func waitUntil(
        timeout: TimeInterval = 2,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("koşul zamanında gerçekleşmedi")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
