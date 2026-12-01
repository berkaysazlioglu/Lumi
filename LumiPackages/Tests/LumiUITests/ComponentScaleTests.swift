import XCTest
@testable import LumiUI

/// Ortak bileşenlerin varsayılan ölçülerinin arayüz ölçeğini (karar 61) izlediğini
/// kilitler — `ThemeScaleTests` token'ları, bu dosya bileşen varsayılanlarını.
@MainActor
final class ComponentScaleTests: XCTestCase {
    override func tearDown() {
        Theme.uiScale = 1
        Theme.devicePixel = 0.5
    }

    func testIconButtonDefaultSideFollowsTheScale() {
        XCTAssertEqual(IconButton.defaultSide, 20)
        Theme.uiScale = 2
        XCTAssertEqual(IconButton.defaultSide, 40)
        let button = IconButton(systemName: "xmark", label: "Close") {}
        XCTAssertEqual(button.side, 40, "varsayılan parametre de yürürlükteki ölçekte kurulur")
    }

    func testSectionTrackingFollowsTheScale() {
        XCTAssertEqual(Theme.Typography.sectionTracking, 0.6, accuracy: 0.0001)
        Theme.uiScale = 2
        XCTAssertEqual(Theme.Typography.sectionTracking, 1.2, accuracy: 0.0001)
    }

    func testCommitGraphMetricsScaleWithItsRows() {
        let laneToRow = Theme.Graph.laneWidth / Theme.Graph.compactRowHeight
        Theme.uiScale = 2
        XCTAssertEqual(Theme.Graph.laneWidth / Theme.Graph.compactRowHeight, laneToRow, accuracy: 0.01)
        XCTAssertEqual(Theme.Graph.nodeRadius, 7)
        XCTAssertEqual(Theme.Graph.refBadgeMaxWidth, 192, "rozet tavanı da puntoyla büyür")
    }

    func testDisabledOpacityIsASingleVisibleValue() {
        XCTAssertGreaterThan(Theme.Interaction.disabledOpacity, 0)
        XCTAssertLessThan(Theme.Interaction.disabledOpacity, Theme.Interaction.pressedOpacity)
    }
}
