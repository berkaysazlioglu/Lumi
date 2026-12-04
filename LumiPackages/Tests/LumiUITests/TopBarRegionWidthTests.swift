import LumiKit
import LumiState
import XCTest

@testable import LumiUI

/// Karar 55: top bar üç parçadır ve yan parçalar panellerle hizalanır.
/// Hesap saftır — view render etmeden doğrulanır.
final class TopBarRegionWidthTests: XCTestCase {
    func testLeadingRegionEndsAtTheLeftPanelEdge() {
        let width = TopBarMetrics.leadingRegionWidth(leftPanelWidth: 280)
        XCTAssertEqual(width, 280 - TopBarMetrics.contentLeading, "traffic light payı bölgeden düşer")
    }

    /// Karar 186: traffic light'lar zoom'la ölçeklenmez; içerik payı her zoom
    /// kademesinde kümenin sağ kenarından ölçeklenen boşluk kadar sonra başlar.
    /// Pay eskiden bütünüyle ölçekleniyordu ve %90'da logo butonlara dayanıyordu.
    @MainActor
    func testContentStartsAGapAfterTheTrafficLightsAtEveryZoom() {
        let original = Theme.uiScale
        defer { Theme.uiScale = original }

        XCTAssertEqual(TopBarMetrics.trafficLightTrailing, 70, "16 + 2×20 + 14")
        for scale in LayoutStore.uiScaleSteps {
            Theme.uiScale = scale
            XCTAssertEqual(
                TopBarMetrics.contentLeading - TopBarMetrics.trafficLightTrailing,
                Theme.scaled(16),
                accuracy: 0.01,
                "zoom \(scale)"
            )
            XCTAssertGreaterThanOrEqual(
                TopBarMetrics.contentLeading - TopBarMetrics.trafficLightTrailing,
                12,
                "zoom \(scale): logo traffic light'lara dayanmamalı"
            )
        }
    }

    func testTrailingRegionEndsAtTheRightPanelEdge() {
        let width = TopBarMetrics.trailingRegionWidth(rightPanelWidth: 340)
        XCTAssertEqual(width, 340 - TopBarMetrics.trailingPadding, "bar'ın sağ payı bölgeden düşer")
    }

    func testHiddenSlotLeavesTheRegionAtItsNaturalWidth() {
        XCTAssertNil(TopBarMetrics.leadingRegionWidth(leftPanelWidth: nil))
        XCTAssertNil(TopBarMetrics.trailingRegionWidth(rightPanelWidth: nil))
    }

    /// Kullanıcı paneli bar dolgusundan dar yaparsa bölge negatife düşmez.
    func testNarrowPanelsClampToZero() {
        XCTAssertEqual(TopBarMetrics.leadingRegionWidth(leftPanelWidth: 20), 0)
        XCTAssertEqual(TopBarMetrics.trailingRegionWidth(rightPanelWidth: 4), 0)
    }

    /// Panel genişliği kalıcı yerleşimden gelir; bar ikinci bir literal tutmaz.
    func testRegionsTrackTheLayoutDefaults() {
        XCTAssertEqual(
            TopBarMetrics.leadingRegionWidth(leftPanelWidth: CGFloat(PanelLayout.defaultWidth(for: .left))),
            CGFloat(PanelLayout.defaultWidth(for: .left)) - TopBarMetrics.contentLeading
        )
        XCTAssertEqual(
            TopBarMetrics.trailingRegionWidth(rightPanelWidth: CGFloat(PanelLayout.defaultWidth(for: .right))),
            CGFloat(PanelLayout.defaultWidth(for: .right)) - TopBarMetrics.trailingPadding
        )
    }
}
