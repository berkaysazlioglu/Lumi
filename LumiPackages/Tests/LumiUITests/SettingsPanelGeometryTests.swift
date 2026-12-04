import CoreGraphics
import XCTest
@testable import LumiUI

/// Karar 183: Settings paneli pencereden türer.
@MainActor
final class SettingsPanelGeometryTests: XCTestCase {
    func testPanelLeavesInsetOnEverySide() {
        let size = SettingsPanelGeometry.panelSize(
            in: CGSize(width: 1600, height: 1000),
            inset: 48
        )
        XCTAssertEqual(size, CGSize(width: 1504, height: 904))
    }

    /// Minimum pencerede (1000×600) eski sabit 720 yükseklik taşıyordu.
    func testPanelFitsTheMinimumWindow() {
        let window = CGSize(width: 1000, height: 600)
        let size = SettingsPanelGeometry.panelSize(in: window, inset: 48)
        XCTAssertLessThanOrEqual(size.width, window.width)
        XCTAssertLessThanOrEqual(size.height, window.height)
        XCTAssertEqual(size, CGSize(width: 904, height: 504))
    }

    func testPanelNeverGoesNegative() {
        let size = SettingsPanelGeometry.panelSize(
            in: CGSize(width: 60, height: 40),
            inset: 48
        )
        XCTAssertEqual(size, .zero)
    }

    /// Ölçüler token'dır — zoom (karar 61) onları da büyütür.
    func testMetricsFollowUIScale() {
        let original = Theme.uiScale
        defer { Theme.uiScale = original }

        Theme.uiScale = 1
        let inset = SettingsPanelGeometry.inset
        let content = SettingsPanelGeometry.contentMaxWidth
        Theme.uiScale = 1.5
        XCTAssertEqual(SettingsPanelGeometry.inset, inset * 1.5)
        XCTAssertEqual(SettingsPanelGeometry.contentMaxWidth, content * 1.5)
    }
}
