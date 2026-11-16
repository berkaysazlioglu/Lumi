import LumiKit
import XCTest

/// Karar 159: fare geri/ileri tuşu gezinme geçmişini sürer.
final class MouseNavigationTests: XCTestCase {
    func testSideButtonsDriveNavigationHistory() {
        XCTAssertEqual(MouseNavigation.command(forButton: 3), .navigateBack)
        XCTAssertEqual(MouseNavigation.command(forButton: 4), .navigateForward)
    }

    func testOtherButtonsAreLeftAlone() {
        for button in [0, 1, 2, 5, 6] {
            XCTAssertNil(MouseNavigation.command(forButton: button), "tuş \(button)")
        }
    }
}
