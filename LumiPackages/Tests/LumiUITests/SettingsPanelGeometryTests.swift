import CoreGraphics
import XCTest
@testable import LumiUI

/// Karar 183: Settings panelinin yüksekliği pencereden türer.
/// Karar 187: genişliği içerikle sınırlıdır.
@MainActor
final class SettingsPanelGeometryTests: XCTestCase {
    private static let unbounded = CGFloat.greatestFiniteMagnitude

    func testPanelLeavesInsetOnEverySideWhenWidthIsUnbounded() {
        let size = SettingsPanelGeometry.panelSize(
            in: CGSize(width: 1600, height: 1000),
            inset: 48,
            maxWidth: Self.unbounded
        )
        XCTAssertEqual(size, CGSize(width: 1504, height: 904))
    }

    /// Geniş pencerede panel yatayda içerikte durur, yükseklik pencereyi izler.
    func testWidePanelStopsAtMaxWidthButKeepsWindowHeight() {
        let size = SettingsPanelGeometry.panelSize(
            in: CGSize(width: 2400, height: 1400),
            inset: 48,
            maxWidth: 1085
        )
        XCTAssertEqual(size, CGSize(width: 1085, height: 1304))
    }

    /// Minimum pencerede (1000×600) eski sabit 720 yükseklik taşıyordu.
    func testPanelFitsTheMinimumWindow() {
        let window = CGSize(width: 1000, height: 600)
        let size = SettingsPanelGeometry.panelSize(
            in: window,
            inset: 48,
            maxWidth: SettingsPanelGeometry.maxPanelWidth
        )
        XCTAssertLessThanOrEqual(size.width, window.width)
        XCTAssertLessThanOrEqual(size.height, window.height)
        XCTAssertEqual(size, CGSize(width: 904, height: 504))
    }

    func testPanelNeverGoesNegative() {
        let size = SettingsPanelGeometry.panelSize(
            in: CGSize(width: 60, height: 40),
            inset: 48,
            maxWidth: Self.unbounded
        )
        XCTAssertEqual(size, CGSize.zero)
    }

    /// En geniş panel, navigasyon + ayraç + dolgulu içerik sütunudur: geniş
    /// pencerede sütunun iki yanında boş şerit kalmaz.
    func testMaxPanelWidthIsNavigationPlusPaddedContent() {
        let expected = SettingsPanelGeometry.navigationWidth
            + Theme.Stroke.hairline
            + SettingsPanelGeometry.contentMaxWidth
            + SettingsPanelGeometry.contentPadding * 2
        XCTAssertEqual(SettingsPanelGeometry.maxPanelWidth, expected)
    }

    /// Ölçüler token'dır — zoom (karar 61) onları da büyütür.
    func testMetricsFollowUIScale() {
        let original = Theme.uiScale
        defer { Theme.uiScale = original }

        Theme.uiScale = 1
        let inset = SettingsPanelGeometry.inset
        let content = SettingsPanelGeometry.contentMaxWidth
        let navigation = SettingsPanelGeometry.navigationWidth
        let panel = SettingsPanelGeometry.maxPanelWidth
        Theme.uiScale = 1.5
        XCTAssertEqual(SettingsPanelGeometry.inset, inset * 1.5)
        XCTAssertEqual(SettingsPanelGeometry.contentMaxWidth, content * 1.5)
        XCTAssertEqual(SettingsPanelGeometry.navigationWidth, navigation * 1.5)
        XCTAssertEqual(SettingsPanelGeometry.maxPanelWidth, panel * 1.5, accuracy: 0.5)
    }
}
