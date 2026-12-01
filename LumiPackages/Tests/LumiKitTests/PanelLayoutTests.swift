import Foundation
import XCTest
@testable import LumiKit

/// `PanelLayout` — kabuğun yerleşim değeri (K33). Tamamen SAF: mutasyonlar yeni
/// değer döndürür, kaynak değer değişmez.
final class PanelLayoutTests: XCTestCase {
    // MARK: - Default'lar

    func testDefaultsMatchTodaysShell() {
        let layout = PanelLayout.defaults
        XCTAssertEqual(layout.items(in: .left), [.tasks, .projects])
        XCTAssertEqual(layout.items(in: .right), [.projectTools])
        XCTAssertEqual(layout.items(in: .bottom), [])
        XCTAssertEqual(layout.visibleSlots, [.left], "sol açık, sağ kapalı (bugünkü default)")
        XCTAssertEqual(layout.width(for: .left), 280)
        XCTAssertEqual(layout.width(for: .bottom), 280)
        XCTAssertEqual(layout.width(for: .right), 340, "sağ proje paneli daha geniş açılır (K42)")
    }

    func testRightAndLeftSlotsOpenIndependently() {
        let layout = PanelLayout.defaults.settingVisible(.right, true)
        XCTAssertTrue(layout.isVisible(.left))
        XCTAssertTrue(layout.isVisible(.right))
        XCTAssertEqual(PanelLayout.horizontalSlots, [.left, .right])
    }

    func testMigratingDerivesVisibilityFromLegacyBooleans() {
        XCTAssertEqual(PanelLayout.migrating(leftOpen: true, rightOpen: false).visibleSlots, [.left])
        XCTAssertEqual(PanelLayout.migrating(leftOpen: false, rightOpen: true).visibleSlots, [.right])
        XCTAssertEqual(PanelLayout.migrating(leftOpen: true, rightOpen: true).visibleSlots, [.left, .right])
        XCTAssertTrue(PanelLayout.migrating(leftOpen: false, rightOpen: false).visibleSlots.isEmpty)
        XCTAssertEqual(
            PanelLayout.migrating(leftOpen: false, rightOpen: false).slots,
            PanelLayout.defaults.slots,
            "yerleşim default'tan gelir — yalnız görünürlük migrate edilir"
        )
    }

    func testMigratingProjectsAfterTasksPreservesOtherLayoutMetadata() {
        let legacy = PanelLayout(
            slots: [.left: [.projects, .fileTree, .tasks], .right: [.projectTools]],
            visibleSlots: [.right],
            widths: [.left: 310, .right: 420],
            autoRevealSlots: [.left]
        )

        let migrated = legacy.migratingProjectsAfterTasks()

        XCTAssertEqual(migrated.items(in: .left), [.fileTree, .tasks, .projects])
        XCTAssertEqual(migrated.items(in: .right), [.projectTools])
        XCTAssertEqual(migrated.visibleSlots, [.right])
        XCTAssertEqual(migrated.width(for: .left), 310)
        XCTAssertEqual(migrated.width(for: .right), 420)
        XCTAssertEqual(migrated.autoRevealSlots, [.left])
    }

    func testMigratingProjectsAfterTasksLeavesProjectsMovedElsewhereAlone() {
        let layout = PanelLayout.defaults.moving(.projects, to: .right, index: 0)
        XCTAssertEqual(layout.migratingProjectsAfterTasks(), layout)
    }

    // MARK: - Sessions → Tasks (karar 55)

    func testMigratingSessionsToTasksReplacesLegacyItemInPlace() {
        let legacy = PanelLayout(
            slots: [.left: [PanelItemID("sessions"), .projects], .right: [.projectTools]],
            visibleSlots: [.left],
            widths: [.left: 310],
            autoRevealSlots: [.left]
        )

        let migrated = legacy.migratingSessionsToTasks()

        XCTAssertEqual(migrated.items(in: .left), [.tasks, .projects], "aynı sırada devralır")
        XCTAssertEqual(migrated.visibleSlots, [.left])
        XCTAssertEqual(migrated.width(for: .left), 310)
        XCTAssertEqual(migrated.autoRevealSlots, [.left])
    }

    func testMigratingSessionsToTasksKeepsTheSlotTheUserMovedItTo() {
        let legacy = PanelLayout(
            slots: [.left: [.projects], .right: [.projectTools, PanelItemID("sessions")]],
            visibleSlots: [.left],
            widths: [:]
        )
        XCTAssertEqual(
            legacy.migratingSessionsToTasks().items(in: .right),
            [.projectTools, .tasks]
        )
    }

    func testMigratingSessionsToTasksIsANoOpWithoutLegacyItem() {
        XCTAssertEqual(PanelLayout.defaults.migratingSessionsToTasks(), PanelLayout.defaults)
    }

    func testMigratingSessionsToTasksLeavesAnExistingTasksItemAlone() {
        let layout = PanelLayout(
            slots: [.left: [.tasks, PanelItemID("sessions")]],
            visibleSlots: [.left],
            widths: [:]
        )
        XCTAssertEqual(layout.migratingSessionsToTasks(), layout)
    }

    // MARK: - Auto-reveal (karar 44)

    func testDefaultsHaveNoAutoRevealSlots() {
        XCTAssertTrue(PanelLayout.defaults.autoRevealSlots.isEmpty)
        XCTAssertFalse(PanelLayout.defaults.isAutoReveal(.left))
    }

    func testSettingAutoRevealReturnsNewValueAndKeepsSource() {
        let base = PanelLayout.defaults
        let enabled = base.settingAutoReveal(.right, true)
        XCTAssertTrue(enabled.isAutoReveal(.right))
        XCTAssertFalse(base.isAutoReveal(.right), "kaynak değişmez")
        XCTAssertEqual(enabled.visibleSlots, base.visibleSlots, "görünürlüğe dokunmaz")
        XCTAssertFalse(enabled.settingAutoReveal(.right, false).isAutoReveal(.right))
    }

    func testAutoRevealIsIndependentFromVisibility() {
        let layout = PanelLayout.defaults
            .settingAutoReveal(.left, true)
            .settingVisible(.left, false)
        XCTAssertTrue(layout.isAutoReveal(.left))
        XCTAssertFalse(layout.isVisible(.left))
    }

    // MARK: - Taşıma (ana hedef)

    func testMovingItemLeftToRightRemovesItFromSource() {
        let moved = PanelLayout.defaults.moving(.tasks, to: .right, index: 0)
        XCTAssertEqual(moved.items(in: .left), [.projects])
        XCTAssertEqual(moved.items(in: .right), [.tasks, .projectTools])
        XCTAssertEqual(moved.slot(of: .tasks), .right)
    }

    func testMovingWithoutIndexAppendsToEnd() {
        let moved = PanelLayout.defaults.moving(.tasks, to: .right)
        XCTAssertEqual(moved.items(in: .right), [.projectTools, .tasks])
    }

    func testMovingClampsOutOfRangeIndex() {
        let high = PanelLayout.defaults.moving(.tasks, to: .right, index: 99)
        XCTAssertEqual(high.items(in: .right), [.projectTools, .tasks])
        let low = PanelLayout.defaults.moving(.tasks, to: .right, index: -5)
        XCTAssertEqual(low.items(in: .right), [.tasks, .projectTools])
    }

    func testMovingWithinSameSlotReorders() {
        let layout = PanelLayout.defaults.moving(.projectTools, to: .left)
        let moved = layout.moving(.projectTools, to: .left, index: 0)
        XCTAssertEqual(moved.items(in: .left), [.projectTools, .tasks, .projects])
    }

    func testMovingNeverDuplicatesAcrossSlots() {
        let moved = PanelLayout.defaults
            .moving(.tasks, to: .right)
            .moving(.tasks, to: .bottom)
        XCTAssertEqual(moved.items(in: .left), [.projects])
        XCTAssertEqual(moved.items(in: .right), [.projectTools])
        XCTAssertEqual(moved.items(in: .bottom), [.tasks])
    }

    func testMutationsDoNotTouchTheSource() {
        let original = PanelLayout.defaults
        _ = original.moving(.tasks, to: .right)
        _ = original.settingVisible(.right, true)
        _ = original.settingWidth(400, for: .left)
        XCTAssertEqual(original, PanelLayout.defaults, "değer tipi mutasyonla değişmez")
    }

    // MARK: - Görünürlük / genişlik

    func testToggleAndSetVisibility() {
        let toggled = PanelLayout.defaults.togglingVisible(.right)
        XCTAssertTrue(toggled.isVisible(.right))
        XCTAssertFalse(toggled.togglingVisible(.right).isVisible(.right))
        XCTAssertFalse(PanelLayout.defaults.settingVisible(.left, false).isVisible(.left))
    }

    func testWidthIsClampedToBounds() {
        XCTAssertEqual(
            PanelLayout.defaults.settingWidth(10_000, for: .left).width(for: .left),
            PanelLayout.widthRange(for: .left).upperBound
        )
        XCTAssertEqual(
            PanelLayout.defaults.settingWidth(0, for: .left).width(for: .left),
            PanelLayout.widthRange(for: .left).lowerBound
        )
        XCTAssertEqual(
            PanelLayout.defaults.settingWidth(320, for: .right).width(for: .right),
            320
        )
    }

    // MARK: - Sürükleyerek boyutlandırma (karar 125)

    func testEachSlotHasItsOwnRangeAroundItsDefault() {
        for slot in PanelSlot.allCases {
            XCTAssertTrue(PanelLayout.widthRange(for: slot).contains(PanelLayout.defaultWidth(for: slot)), "\(slot)")
        }
        XCTAssertGreaterThan(
            PanelLayout.widthRange(for: .right).lowerBound,
            PanelLayout.legacyProjectPanelWidth,
            "K42 migration'ı 280'i eski default sayar — sürüklemeyle üretilememeli"
        )
        XCTAssertEqual(PanelLayout.defaults.settingWidth(10_000, for: .right).width(for: .right), 640)
        XCTAssertEqual(PanelLayout.defaults.settingWidth(0, for: .right).width(for: .right), 300)
    }

    func testStoredOutOfRangeWidthIsReadInsideTheSlotRange() {
        let layout = PanelLayout(slots: [:], visibleSlots: [], widths: [.left: 180])
        XCTAssertEqual(layout.width(for: .left), PanelLayout.widthRange(for: .left).lowerBound)
    }

    func testResizedWidthLeavesRoomForTheContent() {
        let layout = PanelLayout.defaults.settingVisible(.right, true) // sol 280 + sağ 340 açık
        // 1200 − 340 − 360 = 500 → sol yuvanın 480 üst sınırı kazanır.
        XCTAssertEqual(layout.resizedWidth(10_000, for: .left, containerWidth: 1200), 480)
        // 1000 − 340 − 360 = 300.
        XCTAssertEqual(layout.resizedWidth(10_000, for: .left, containerWidth: 1000), 300)
        // Pencere çok darsa yuvanın alt sınırı kazanır.
        XCTAssertEqual(layout.resizedWidth(10_000, for: .left, containerWidth: 600), 200)
        XCTAssertEqual(layout.resizedWidth(10_000, for: .left, containerWidth: nil), 480, "genişlik bilinmiyorsa yalnız yuva aralığı")
    }

    func testHiddenSlotsDoNotTakeFromTheContentBudget() {
        let layout = PanelLayout.defaults // yalnız sol açık
        XCTAssertEqual(layout.resizedWidth(10_000, for: .left, containerWidth: 900), 480)
    }

    func testResettingWidthsRestoresDefaultsAndKeepsTheRest() {
        let custom = PanelLayout.defaults
            .settingVisible(.right, true)
            .settingWidth(400, for: .left)
            .settingWidth(600, for: .right)
            .settingWidth(500, for: .bottom)
        let reset = custom.resettingWidths()
        for slot in PanelSlot.allCases {
            XCTAssertEqual(reset.width(for: slot), PanelLayout.defaultWidth(for: slot))
        }
        XCTAssertTrue(reset.isVisible(.right), "görünürlük değişmez")
        XCTAssertEqual(reset, PanelLayout.defaults.settingVisible(.right, true))
    }

    func testUnknownSlotFallsBackToDefaultWidth() {
        let layout = PanelLayout(slots: [:], visibleSlots: [], widths: [:])
        XCTAssertEqual(layout.width(for: .left), PanelLayout.defaultWidth)
        XCTAssertEqual(layout.items(in: .left), [])
        XCTAssertNil(layout.slot(of: .tasks))
    }
}
