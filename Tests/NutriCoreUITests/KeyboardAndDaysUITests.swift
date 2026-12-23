import XCTest

/// The box being typed in stays above the keyboard, and Home's day wheel turns freely.
final class KeyboardAndDaysUITests: XCTestCase {
    private var app: XCUIApplication!
    private func home() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek", "-uiTestBackdrop", "winter-night-1"]
        app.launch()
        XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + name; a.lifetime = .keepAlways; add(a)
    }
    private func note(_ s: String) { print("LAYOUT " + s) }
    private func assertClear(_ box: XCUIElement, _ what: String) throws {
        let keys = app.keyboards.firstMatch
        XCTAssertTrue(keys.waitForExistence(timeout: 5), "no keyboard for \(what)")
        sleep(1)
        shot("keys-" + what)
        try XCTSkipIf(keys.frame.minY > app.frame.height - 100, "this simulator types on the Mac's keyboard, so none is on screen")
        let close = app.buttons["Close"].firstMatch.frame
        note("\(what): close \(close), box \(box.frame), keys \(keys.frame)")
        XCTAssertTrue(close.minY > 55 && close.maxY < box.frame.minY, "\(what): Close is out of reach at \(close)")
        XCTAssertLessThanOrEqual(box.frame.maxY, keys.frame.minY, "\(what) is under the keyboard")
        XCTAssertGreaterThan(box.frame.maxY, keys.frame.minY - 90, "\(what) floats far above the keyboard")
    }

    func testBoxesStayAboveTheKeyboard() throws {
        home()
        app.buttons["Add food"].firstMatch.tap()
        let search = app.textFields["Search foods"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5)); sleep(1)
        search.tap(); try assertClear(search, "search")
        search.typeText("egg"); try assertClear(search, "search-results")
        app.buttons["Clear search"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap(); sleep(1)
        shot("keys-away")
        XCTAssertGreaterThan(search.frame.maxY, app.frame.height * 0.7, "the box didn't come back down")
        app.buttons["Write out a whole meal"].firstMatch.tap()
        let meal = app.textFields["What you ate"].firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        try assertClear(meal, "meal")
        app.typeText("Two scrambled eggs, a slice of sourdough with butter, half an avocado and a large latte")
        try assertClear(meal, "meal-long")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(meal.waitForNonExistence(timeout: 4), "Close did nothing with the keyboard up")
        app.terminate()

        home()
        app.buttons["Ask Avalon"].firstMatch.tap(); sleep(2)
        let ask = app.textViews["Your question"].firstMatch.exists ? app.textViews["Your question"].firstMatch : app.textFields["Your question"].firstMatch
        ask.tap(); try assertClear(ask, "ask")
    }

    func testDaysTurnAndTheRestFollows() {
        home()
        let y = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wednesday' OR label BEGINSWITH 'Tuesday'")).firstMatch.frame.midY / app.frame.height
        func swipe(_ from: CGFloat, _ to: CGFloat, _ v: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)),
                       withVelocity: XCUIGestureVelocity(v), thenHoldForDuration: 0)
        }
        for _ in 0..<2 { swipe(0.25, 0.8, 1500) }
        sleep(2)
        shot("days-back")
        XCTAssertTrue(app.buttons["Today"].firstMatch.exists, "Home didn't follow the wheel to a past day")
        let chosen = app.buttons.matching(NSPredicate(format: "isSelected == true AND label CONTAINS ','")).allElementsBoundByIndex.first { abs($0.frame.midX - app.frame.midX) < 30 }
        XCTAssertNotNil(chosen, "the day in the middle isn't the one chosen")
        app.buttons["Today"].firstMatch.tap(); sleep(2)
        XCTAssertFalse(app.buttons["Today"].firstMatch.exists, "didn't come back to today")
        shot("days-today")
    }
}
