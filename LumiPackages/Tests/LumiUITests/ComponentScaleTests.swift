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

    func testDisabledOpacityIsASingleVisibleValue() {
        XCTAssertGreaterThan(Theme.Interaction.disabledOpacity, 0)
        XCTAssertLessThan(Theme.Interaction.disabledOpacity, Theme.Interaction.pressedOpacity)
    }
}
