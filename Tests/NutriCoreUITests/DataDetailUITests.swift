import XCTest

/// The Data sheet's per-food breakdown, History's meal detail, and swiping the wheel.
final class DataDetailUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func launch(_ tab: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab] + extra
        app.launch()
        return app
    }

    func testNutrientDropsDownItsFoods() {
        let app = launch("data")
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let calories = app.buttons["Calories"].firstMatch
        XCTAssertTrue(calories.waitForExistence(timeout: 5))
        calories.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Where it came from today'")).firstMatch.waitForExistence(timeout: 3))
        sleep(1)
        shot(app, "d1-breakdown")
    }

    func testHistoryMealOpensItsDetail() {
        let app = launch("profile")
        let history = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        // The panel's own rows start with the food; Home, loaded behind Profile, starts its rows with the meal.
        let meal = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ribeye' AND label CONTAINS 'kcal'")).firstMatch
        XCTAssertTrue(meal.waitForExistence(timeout: 5))
        meal.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Vitamins and minerals'")).firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "d2-meal")
    }

    func testEachSwipeTurnsOneCard() {
        let app = launch("data")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        // Only the centred card is visible to accessibility, so its button names where the wheel is.
        for expected in ["Vitamins", "Minerals", "Guide"] {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.45))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45))
            from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(expected),")).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 3), "after a swipe the wheel should be on \(expected)")
        }
        shot(app, "d3-after-swipes")
    }

    /// A card opens to the full screen; × closes it, and so does pulling its list down. The Data page has no streak card.
    func testCardOpensAndClosesByButtonAndPull() {
        let app = launch("data")
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'streak'")).firstMatch.exists)
        card.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Calories"].firstMatch.waitForExistence(timeout: 2))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "× should close the card")
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        sleep(1)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                   withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0)
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "pulling the list down should close the card")
        // Back on the wheel, and it still opens.
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
    }

    /// Recording helper: opens the centred card, closes it with ×, opens it again and drags it closed slowly.
    func testZZOpenAndDragCloseForRecording() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("recording helper") }
        let app = launch("data", ["-hitchLog"])
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        sleep(3)
        print(String(format: "PHASE open %.3f", Date().timeIntervalSince1970))
        card.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        sleep(2)
        print(String(format: "PHASE close %.3f", Date().timeIntervalSince1970))
        close.tap()
        sleep(2)
        print(String(format: "PHASE open2 %.3f", Date().timeIntervalSince1970))
        card.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        sleep(2)
        print(String(format: "PHASE drag %.3f", Date().timeIntervalSince1970))
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                   withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0)
        sleep(3)
        XCTAssertFalse(close.exists, "dragging down should close the card")
        print(String(format: "PHASE end %.3f", Date().timeIntervalSince1970))
    }

    /// Recording helper: opens Macros, drops a nutrient's foods down and folds them away again, twice.
    func testZZRowExpandForRecording() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("recording helper") }
        let app = launch("data")
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        sleep(2)
        card.tap()
        let calories = app.buttons["Calories"].firstMatch
        XCTAssertTrue(calories.waitForExistence(timeout: 5))
        sleep(1)
        for name in ["open", "close", "open2", "close2"] {
            print(String(format: "PHASE %@ %.3f", name, Date().timeIntervalSince1970))
            calories.tap()
            sleep(2)
        }
        print(String(format: "PHASE end %.3f", Date().timeIntervalSince1970))
    }
}
