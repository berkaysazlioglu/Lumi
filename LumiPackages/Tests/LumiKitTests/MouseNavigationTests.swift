import LumiKit
import XCTest

/// Karar 158: fare geri/ileri tuşu ⇧⌘← / ⇧⌘→ ile aynı komutlara bağlıdır.
final class MouseNavigationTests: XCTestCase {
    func testSideButtonsDriveTerminalNavigation() {
        XCTAssertEqual(MouseNavigation.command(forButton: 3), .focusPreviousTerminal)
        XCTAssertEqual(MouseNavigation.command(forButton: 4), .focusNextTerminal)
    }

    func testOtherButtonsAreLeftAlone() {
        for button in [0, 1, 2, 5, 6] {
            XCTAssertNil(MouseNavigation.command(forButton: button), "tuş \(button)")
        }
    }

    func testMappedCommandsExistInTheCommandTable() {
        let ids = Set(AppCommands.all().map(\.id))
        for button in [MouseNavigation.backButton, MouseNavigation.forwardButton] {
            let command = try? XCTUnwrap(MouseNavigation.command(forButton: button))
            XCTAssertTrue(command.map(ids.contains) ?? false)
        }
    }
}
