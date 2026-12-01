import Foundation
import Observation
import XCTest
import LumiKit
import LumiTestSupport
@testable import LumiState

/// `LayoutStore+Panels`: pencereye sığdırılan çizim genişliği, dar pencerede
/// sürükleme ve focus mode'da yuva toggle'ı.
@MainActor
final class LayoutStorePanelsTests: XCTestCase {
    private var config: FakeConfigService!
    private var store: LayoutStore!

    override func setUp() async throws {
        config = FakeConfigService()
        store = LayoutStore(config: config) { _, _ in false }
        store.setSlotVisible(.right, true)
        store.setWidth(480, for: .left)
        store.setWidth(640, for: .right)
    }

    private func waitForPersistedWidths(left: Double, right: Double) async throws {
        let deadline = Date().addingTimeInterval(2)
        while true {
            let layout = await config.uiState().panelLayout
            if layout?.width(for: .left) == left, layout?.width(for: .right) == right { return }
            if Date() > deadline { return XCTFail("genişlikler diske inmedi") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Pencereye sığdırma

    func testNarrowWindowShrinksDisplayedWidthsOnly() {
        store.containerWidth = 1200

        XCTAssertLessThanOrEqual(
            store.width(for: .left) + store.width(for: .right),
            1200 - PanelLayout.minContentWidth
        )
        XCTAssertEqual(store.panelLayout.width(for: .left), 480, "kalıcı genişlik değişmez")

        store.containerWidth = 2000
        XCTAssertEqual(store.width(for: .left), 480, "pencere genişleyince geri döner")
        XCTAssertEqual(store.width(for: .right), 640)
    }

    func testHiddenSlotOverlayKeepsItsStoredWidth() {
        store.setSlotVisible(.right, false)
        store.containerWidth = 700
        XCTAssertEqual(store.width(for: .right), 640, "auto-reveal overlay'i orta alanı daraltmaz")
    }

    func testFocusModeReportsStoredWidths() {
        store.containerWidth = 1200
        store.toggleFocusMode()
        XCTAssertEqual(store.width(for: .left), 480)
    }

    func testSameContainerWidthDoesNotInvalidateObservers() {
        store.containerWidth = 1200
        let changes = ChangeCounter()
        withObservationTracking {
            _ = store.width(for: .left)
        } onChange: {
            changes.increment()
        }
        store.containerWidth = 1200
        XCTAssertEqual(changes.count, 0, "kabuk her yerleşimde aynı değeri yazar")
        store.containerWidth = 1100
        XCTAssertEqual(changes.count, 1)
    }

    // MARK: - Dar pencerede sürükleme

    func testDragFromDisplayedWidthDoesNotJumpAndCommitsWhatIsSeen() async throws {
        store.containerWidth = 1200
        let left = store.width(for: .left)

        store.previewWidth(left - 30, for: .left)
        XCTAssertEqual(store.width(for: .left), left - 30)
        let right = store.width(for: .right)

        store.commitWidth(for: .left)

        XCTAssertEqual(store.width(for: .left), left - 30, "bırakınca kenar yerinde kalır")
        XCTAssertEqual(store.width(for: .right), right)
        try await waitForPersistedWidths(left: left - 30, right: right)
    }

    func testCommitInWideWindowKeepsOtherStoredWidths() async throws {
        store.containerWidth = 2400
        store.previewWidth(400, for: .left)
        store.commitWidth(for: .left)
        XCTAssertEqual(store.panelLayout.width(for: .left), 400)
        XCTAssertEqual(store.panelLayout.width(for: .right), 640)
        try await waitForPersistedWidths(left: 400, right: 640)
    }

    // MARK: - Focus mode'da toggle

    func testToggleInFocusModeExitsAndShowsTheSlot() {
        store.setSlotVisible(.right, false)
        store.toggleFocusMode()

        store.toggleSlot(.right)

        XCTAssertFalse(store.isFocusMode, "görünmeyen bir toggle yerine focus mode biter")
        XCTAssertTrue(store.isSlotVisible(.right))
    }

    func testToggleInFocusModeKeepsAnAlreadyDockedSlot() {
        store.toggleFocusMode()
        store.toggleSlot(.left)
        XCTAssertFalse(store.isFocusMode)
        XCTAssertTrue(store.isSlotVisible(.left), "kalıcı hâli sessizce kapatılmaz")
    }

    func testSettingsVisibilityDoesNotLeaveFocusMode() {
        store.toggleFocusMode()
        store.setSlotVisible(.right, false)
        XCTAssertTrue(store.isFocusMode)
        XCTAssertFalse(store.visibleSlots.contains(.right))
    }

    func testToggleOutsideFocusModeStillToggles() {
        store.toggleSlot(.left)
        XCTAssertFalse(store.isSlotVisible(.left))
        store.toggleSlot(.left)
        XCTAssertTrue(store.isSlotVisible(.left))
    }
}

/// `withObservationTracking`'in `@Sendable` onChange'i için sayaç.
private final class ChangeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }

    func increment() { lock.withLock { value += 1 } }
}
