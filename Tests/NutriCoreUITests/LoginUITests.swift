import XCTest

/// The email form checks what was typed before anything is sent, says so next to the button, and can show the password.
final class LoginUITests: XCTestCase {
    let app = XCUIApplication()

    func testEmailFormExplainsItself() {
        app.launchArguments = ["-uiTestLogin"]
        app.launch()
        let start = app.buttons["Continue with Email"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let email = app.textFields["Email"], hidden = app.secureTextFields["Password"], message = app.staticTexts["loginMessage"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        XCTAssertTrue(message.label.contains("At least 8"), message.label)
        email.tap(); email.typeText("someone@")
        hidden.tap(); hidden.typeText("short")
        app.buttons["Show password"].tap()
        let shown = app.textFields["Password"]
        XCTAssertTrue(shown.waitForExistence(timeout: 3))
        XCTAssertEqual(shown.value as? String, "short")
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "login-shown"; a.lifetime = .keepAlways; add(a)
        // The cursor stays in the box, so typing carries on.
        app.typeText("er")
        XCTAssertEqual(shown.value as? String, "shorter", "showing the password lost the cursor")
        app.buttons["Hide password"].tap()
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))

        let create = app.buttons["Create account"]
        create.tap()
        XCTAssertEqual(message.label, "Enter a valid email address.")
        XCTAssertLessThanOrEqual(message.frame.maxY, create.frame.minY, "the message isn't next to the button")
        email.tap(); email.typeText("example.com")
        create.tap()
        XCTAssertTrue(message.label.contains("at least 8"), message.label)
        let b = XCTAttachment(screenshot: app.screenshot()); b.name = "login-error"; b.lifetime = .keepAlways; add(b)

        app.buttons["Log in"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Forgot password?"].waitForExistence(timeout: 3))
    }
}
