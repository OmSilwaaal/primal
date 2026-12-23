import XCTest

final class EverydayLoggingUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }
    private func home() {
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek"]
        app.launch()
        XCTAssertTrue(app.buttons["Ask Avalon"].firstMatch.waitForExistence(timeout: 20))
    }
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + n; a.lifetime = .keepAlways; add(a) }

    func testCreateAFoodAndLogIt() {
        home()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add food'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["My foods"].waitForExistence(timeout: 5)); sleep(1)
        app.buttons["My foods"].tap()
        app.buttons["Create a food"].tap()
        for (field, text) in [("Name", "Test oat bar"), ("Serving size", "45"), ("Calories", "900")] {
            let f = app.textFields[field]; XCTAssertTrue(f.waitForExistence(timeout: 4)); f.tap(); f.typeText(text)
        }
        XCTAssertTrue(app.staticTexts["newFoodProblem"].label.contains("more calories"), "900 kcal in 45 g was accepted")
        app.textFields["Calories"].typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "190")
        shot("newfood")
        app.swipeUp()
        app.buttons["Save food"].tap()
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add to '")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5)); sleep(1); shot("newfood-card")
        add.tap(); sleep(1)
        app.buttons["My foods"].tap(); sleep(1); shot("myfoods")
        XCTAssertTrue(app.buttons["Remove Test oat bar"].waitForExistence(timeout: 4))
        app.buttons["Remove Test oat bar"].tap()
    }

    func testLogForYesterday() {
        home()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let name = yesterday.formatted(.dateTime.weekday(.wide))
        let days = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex
        print("DAYS", days.map { "\($0.label) \($0.frame) \($0.isHittable)" })
        // The one beside today, not the same weekday a week or more back.
        let day = days.filter { $0.frame.midX > 0 && $0.frame.midX < app.frame.midX + 5 }.max { $0.frame.midX < $1.frame.midX }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: day!.frame.midX, dy: day!.frame.midY)).tap(); sleep(2)
        let add = app.buttons["Log food for this day"].firstMatch
        for _ in 0..<4 where !add.isHittable || add.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow); sleep(1) }
        shot("yesterday")
        let count = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Meals · '")).firstMatch
        let before = Int(count.label.filter(\.isNumber)) ?? -1
        add.tap()
        let food = app.buttons["recentFood"].firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 6)); sleep(1); shot("yesterday-add")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Logging for \(name)")).firstMatch.exists, "tapping \(name) opened another day")
        food.tap()
        let log = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add to '")).firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 4)); log.tap(); sleep(1)
        app.buttons["Close"].firstMatch.tap(); sleep(2); shot("yesterday-after")
        XCTAssertEqual(Int(count.label.filter(\.isNumber)), before + 1, "it didn't land on that day")
        // Touch and hold offers the rest.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'kcal' AND label CONTAINS ' · '")).firstMatch.press(forDuration: 1.1); sleep(1); shot("meal-menu")
        XCTAssertTrue(app.buttons["Log again today"].exists); XCTAssertTrue(app.buttons["Add to My foods"].exists)
    }
}
