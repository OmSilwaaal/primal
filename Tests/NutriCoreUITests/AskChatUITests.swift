import XCTest

/// Ask from Home: the header's Ask button opens a chat; the field starts empty (its hint goes as you type); a question gets an
/// answer in the chat; the chat closes.
final class AskChatUITests: XCTestCase {
    func testAskFromHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES"]
        app.launch()

        let bar = app.buttons["Ask Avalon"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "no Ask button on Home")
        // Once Home's opening animation has settled.
        let onScreen = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: bar)
        wait(for: [onScreen], timeout: 5)
        bar.tap()

        let field = app.textViews["Your question"].firstMatch.exists ? app.textViews["Your question"].firstMatch
            : app.textFields["Your question"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no question field")
        // Empty: what shows is only the hint, not text you'd have to delete.
        let before = (field.value as? String) ?? ""
        XCTAssertTrue(before.isEmpty || before == "Ask about food or your meals", "field starts with \(before)")
        XCTAssertFalse(app.buttons["Send"].firstMatch.isEnabled, "nothing to send yet")

        field.tap()
        field.typeText("Which of my foods has the most iron?")
        XCTAssertEqual(field.value as? String, "Which of my foods has the most iron?", "the hint should be gone")
        app.buttons["Send"].firstMatch.tap()

        // A guest has no Pro, so the phone answers from the sample log: a ranking of iron, or "nothing recorded".
        let answer = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] 'most iron per serving' OR label CONTAINS[c] 'has iron recorded'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10), "no answer")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
        // What was asked only stays as the box's hint (which has no value of its own), ready to be typed over.
        XCTAssertNotEqual(field.value as? String, "Which of my foods has the most iron?")
        sleep(1)
        let settled = XCTAttachment(screenshot: app.screenshot()); settled.name = "tour-answer"; settled.lifetime = .keepAlways; add(settled)

        // Asking again blurs the first answer away.
        field.tap()
        field.typeText("Which of my foods has the most zinc?")
        app.buttons["Send"].firstMatch.tap()
        let second = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] 'most zinc per serving' OR label CONTAINS[c] 'has zinc recorded'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), "no second answer")
        XCTAssertFalse(answer.exists, "the first answer is still there")

        // A short swipe comes back; a long one leaves.
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        mid.press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)),
                  withVelocity: 100, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable, "a short swipe closed Ask")
        mid.press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(field.waitForNonExistence(timeout: 4), "swiping down didn't close Ask")
        XCTAssertTrue(bar.isHittable, "Home isn't back")

        // And with Close.
        bar.tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 4))
    }
}
