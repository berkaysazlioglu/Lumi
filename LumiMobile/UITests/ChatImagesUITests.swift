import UIKit
import XCTest

/// Decision 222, on demo data: an image Claude `Read` opens full size, and a pasted
/// image goes out with its message.
final class ChatImagesUITests: XCTestCase {
    func testReadImageOpensAndAPastedImageIsSent() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demoMode", "YES"]
        app.launch()

        let session = app.staticTexts["Fix tile drop animation"].firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 15))
        session.tap()

        let image = app.buttons["Image"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 10), "the Read image is drawn in its tool row")
        attach(app, "1-read-image")
        image.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        attach(app, "2-full-size")
        app.buttons["Copy image"].tap()
        app.buttons["Close"].tap()

        app.buttons["Add image"].tap()
        app.buttons["Paste Image"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.buttons["Remove image"].waitForExistence(timeout: 5))
        let field = app.textFields["Message…"].exists ? app.textFields["Message…"] : app.textViews.firstMatch
        field.tap()
        field.typeText("Is this better")
        attach(app, "3-draft")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.buttons["Remove image"].waitForNonExistence(timeout: 5))
        sleep(4)
        attach(app, "4-sent")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
