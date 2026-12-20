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

        let question = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'You: Which of my foods has the most iron?'")).firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5), "the question isn't in the chat")
        // A guest has no Pro, so the phone answers from the sample log: a ranking of iron, or "nothing recorded".
        let answer = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] 'most iron per serving' OR label CONTAINS[c] 'has iron recorded'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10), "no answer")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual((field.value as? String).map { $0 == "Ask about food or your meals" || $0.isEmpty }, true,
                       "the field clears after sending")

        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
    }
}
