import XCTest

/// Drives the opening animation, Ask, the glasses and a page swipe, for looking at a recording of them.
final class NewMotionShotsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-\(name)"; a.lifetime = .keepAlways; add(a)
    }

    @MainActor func testGlassesAndAsk() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-uiTestWater"]
        app.launch()
        let ruler = app.descendants(matching: .any)["Amount"].firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 10))
        sleep(2); shot(app, "water-250")
        ruler.swipeLeft(velocity: .slow); sleep(1); shot(app, "water-more")
        for _ in 0..<4 { ruler.swipeLeft(velocity: .fast) }
        sleep(1); shot(app, "water-full")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(1)
        app.buttons["Ask Avalon"].firstMatch.tap(); sleep(1); shot(app, "ask")
        let field = app.textViews["Your question"].firstMatch.exists ? app.textViews["Your question"].firstMatch : app.textFields["Your question"].firstMatch
        field.tap(); field.typeText("Which of my foods has the most iron?"); shot(app, "ask-typing")
        app.buttons["Send"].firstMatch.tap(); sleep(3); shot(app, "ask-answer")
        app.buttons["Close"].firstMatch.tap(); sleep(1)
        app.buttons["Data"].firstMatch.tap(); sleep(2); shot(app, "data")
    }

    @MainActor func testSun() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-uiTestSun"]
        app.launch()
        let ruler = app.descendants(matching: .any)["Amount"].firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 10))
        sleep(2); shot(app, "sun-15")
        ruler.swipeLeft(velocity: .slow); sleep(1); shot(app, "sun-more")
        for _ in 0..<4 { ruler.swipeLeft(velocity: .fast) }
        sleep(1); shot(app, "sun-full")
        for _ in 0..<5 { ruler.swipeRight(velocity: .fast) }
        sleep(1); shot(app, "sun-least")
    }

    @MainActor func testOpenerThenHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-showTour"]
        app.launch()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 10))
        sleep(1)
        app.buttons["Not now"].tap()
        sleep(4)
        XCTAssertFalse(app.staticTexts["Your day at a glance"].exists)
        XCTAssertTrue(app.buttons["Ask Avalon"].firstMatch.isHittable)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45)), withVelocity: 350, thenHoldForDuration: 0)
        sleep(2)
    }
}
