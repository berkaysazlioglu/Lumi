import Foundation
import XCTest
@testable import LumiKit

/// Pencere daralınca docked yan yuvaların çizim genişlikleri
/// (`PanelLayout.fittedWidths`, karar 125 eki). Saf fonksiyon: kalıcı
/// genişlikler hiçbir koşulda değişmez.
final class PanelLayoutFittingTests: XCTestCase {
    /// Sol 480 + sağ 640 açık — 1480 genişliğin altında orta alan 360'ı bulamaz.
    private let wide = PanelLayout.defaults
        .settingVisible(.right, true)
        .settingWidth(480, for: .left)
        .settingWidth(640, for: .right)

    func testUnknownContainerKeepsStoredWidths() {
        XCTAssertEqual(wide.fittedWidths(containerWidth: nil), [.left: 480, .right: 640])
    }

    func testWideEnoughWindowKeepsStoredWidths() {
        XCTAssertEqual(wide.fittedWidths(containerWidth: 1480), [.left: 480, .right: 640])
        XCTAssertEqual(wide.fittedWidths(containerWidth: 2400), [.left: 480, .right: 640])
    }

    func testNarrowWindowShrinksSlotsInProportionToTheirSlack() throws {
        let fitted = wide.fittedWidths(containerWidth: 1200)
        let left = try XCTUnwrap(fitted[.left])
        let right = try XCTUnwrap(fitted[.right])

        XCTAssertLessThanOrEqual(left + right, 1200 - PanelLayout.minContentWidth, "orta alana 360 kalır")
        // Esnek pay: sol 480−200=280, sağ 640−300=340 → aynı oranda verilir.
        XCTAssertEqual((480 - left) / 280, (640 - right) / 340, accuracy: 0.01)
        XCTAssertEqual(left, left.rounded(), "tam noktaya oturur")
        XCTAssertEqual(right, right.rounded())
        XCTAssertEqual(wide.width(for: .left), 480, "kalıcı genişlik değişmez")
    }

    func testTooNarrowWindowStopsAtLowerBounds() {
        let fitted = wide.fittedWidths(containerWidth: 700)
        XCTAssertEqual(fitted[.left], PanelLayout.widthRange(for: .left).lowerBound)
        XCTAssertEqual(fitted[.right], PanelLayout.widthRange(for: .right).lowerBound)
    }

    func testPinnedSlotIsNotShrunkAndOthersAbsorbTheExcess() {
        let fitted = wide.fittedWidths(containerWidth: 1200, pinned: [.left: 400])
        XCTAssertEqual(fitted[.left], 400, "sürüklenen yuva imlecin altında kalır")
        XCTAssertEqual(fitted[.right], 1200 - PanelLayout.minContentWidth - 400)
    }

    func testHiddenSlotsAreNeitherFittedNorCounted() {
        let leftOnly = PanelLayout.defaults.settingWidth(480, for: .left)
        XCTAssertEqual(leftOnly.fittedWidths(containerWidth: 900), [.left: 480], "900 − 480 ≥ 360")
        XCTAssertNil(leftOnly.fittedWidths(containerWidth: 700)[.right])
        XCTAssertEqual(leftOnly.fittedWidths(containerWidth: 700)[.left], 340)
    }

    /// Dar pencerede sürükleme, ekrandaki genişlikten başlar: diğer yuva
    /// kalıcı genişliğiyle düşülseydi ilk karede kenar alt sınıra zıplardı.
    func testDragStartingAtTheDisplayedWidthDoesNotJump() throws {
        let displayed = try XCTUnwrap(wide.fittedWidths(containerWidth: 1200)[.left])
        XCTAssertEqual(wide.resizedWidth(displayed, for: .left, containerWidth: 1200), displayed)
        XCTAssertLessThan(
            wide.resizedWidth(displayed - 40, for: .left, containerWidth: 1200), displayed,
            "daraltmak serbest"
        )
    }
}
