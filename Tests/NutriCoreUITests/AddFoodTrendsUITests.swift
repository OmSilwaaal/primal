import XCTest

/// The Add food page (laid out like Ask), Profile's glass sheets and Trends, and ticking a goal without anything moving.
final class AddFoodTrendsUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ tab: String) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab, "-isGuest", "YES", "-demoWeek"]
        app.launch()
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + name; a.lifetime = .keepAlways; add(a)
    }
    private func button(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }
    /// The foods drifting by, top first.
    private func reel() -> [String] {
        app.buttons.matching(identifier: "recentFood").allElementsBoundByIndex.filter { $0.exists }.map(\.label)
    }

    func testAddFoodStaysOpenAfterLogging() {
        launch("home")
        let add = app.buttons["Add food"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.textFields["Search foods"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Talk to search"].exists)
        XCTAssertTrue(app.buttons["Open the camera"].exists)
        sleep(2)
        shot("a1-reel")
        let before = reel()
        XCTAssertGreaterThan(before.count, 2, "past foods aren't listed")
        sleep(6)
        let after = reel()
        shot("a2-reel-later")
        XCTAssertNotEqual(before, after, "the list doesn't move on")
        // The list moves while it's read, so reading it row by row can meet one food twice: each name is counted in a
        // single look instead.
        for name in Set(before + after) {
            let count = app.buttons.matching(identifier: "recentFood").matching(NSPredicate(format: "label == %@", name)).count
            XCTAssertLessThanOrEqual(count, 1, "\(name) is listed twice")
        }

        app.buttons.matching(identifier: "recentFood").element(boundBy: 1).tap()
        let log = button("Add to ")
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        sleep(1)
        shot("a3-portion")
        log.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Logged'")).firstMatch.waitForExistence(timeout: 4))
        shot("a4-logged-still-open")
        sleep(3)
        XCTAssertTrue(app.textFields["Search foods"].exists, "the page left after logging")
        XCTAssertTrue(app.textFields["Search foods"].isHittable)
        app.textFields["Search foods"].tap()
        app.typeText("egg")
        XCTAssertTrue(app.staticTexts["Your foods"].waitForExistence(timeout: 6))
        sleep(1)
        shot("a5-results")
        app.buttons["Clear search"].tap()
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.textFields["Search foods"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(add.isHittable)
    }

    func testSwipeDownLeavesAddFood() {
        launch("profile")
        XCTAssertTrue(app.buttons["Log"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Log"].firstMatch.tap()
        sleep(1)
        shot("a6-log-panel")
        button("Food").tap()
        XCTAssertTrue(app.textFields["Search foods"].waitForExistence(timeout: 5))
        sleep(1)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        XCTAssertTrue(app.textFields["Search foods"].waitForNonExistence(timeout: 4))
    }

    func testCameraButtonTurnsToScan() {
        launch("home")
        XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Add food"].firstMatch.tap()
        let camera = app.buttons["Open the camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        sleep(1)
        camera.tap()
        XCTAssertTrue(app.textFields["Search foods"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Barcode"].firstMatch.waitForExistence(timeout: 5), "not on the Scan page")
        sleep(1)
        shot("a7-scan")
    }

    /// For looking at frame by frame: slow drags and quick flicks of the Data wheel.
    func testTurnTheWheelForFilming() {
        launch("data")
        sleep(3)
        for (from, to) in [(0.8, 0.25), (0.25, 0.8)] {
            app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.4)),
                       withVelocity: 180, thenHoldForDuration: 0)
            sleep(2)
        }
        for _ in 0..<2 { app.swipeLeft(velocity: .fast); sleep(2) }
    }

    func testTickingAGoalMovesNothing() {
        launch("home")
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Goals'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        for _ in 0..<5 where !tile.isHittable { app.swipeUp(velocity: .slow) }
        tile.tap()
        let tick = app.buttons["Not done"].firstMatch
        XCTAssertTrue(app.staticTexts["This week"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !(tick.exists && tick.isHittable) { app.swipeUp(velocity: .slow) }
        sleep(1)
        func rows() -> [String: CGRect] {
            // Titles only: the counts are meant to change.
            var out: [String: CGRect] = [:]
            for name in ["This week", "Today", "Hit protein", "Drink water", "Time outside", "Eat without screens", "Eat fish", "Goal ideas"] {
                let e = app.staticTexts[name].firstMatch
                if e.exists { out[name] = e.frame }
            }
            for (i, e) in app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Not done'}")).allElementsBoundByIndex.enumerated() {
                out["tick \(i)"] = e.frame
            }
            return out
        }
        for n in 0..<2 {
            let ticks = app.buttons.matching(NSPredicate(format: "label == 'Not done' AND enabled == true"))
            guard ticks.firstMatch.exists else { break }
            let before = rows()
            shot("g\(n)-before")
            ticks.firstMatch.tap()
            for wait in 0..<3 {
                let now = rows()
                for (name, frame) in before {
                    guard let other = now[name] else { XCTFail("\(name) went"); continue }
                    XCTAssertEqual(other.minY, frame.minY, accuracy: 0.5, "\(name) moved (\(wait))")
                    XCTAssertEqual(other.height, frame.height, accuracy: 0.5, "\(name) changed height")
                }
            }
            shot("g\(n)-after")
        }
    }

    func testProfileSheetsAndTrends() {
        launch("profile")
        func open(_ start: String, _ name: String) {
            let b = button(start)
            XCTAssertTrue(b.waitForExistence(timeout: 8), start)
            for _ in 0..<3 where !b.isHittable { app.swipeUp(velocity: .slow) }
            b.tap(); sleep(1); shot(name)
        }
        func shut() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap(); usleep(700_000)
        }
        open("Trends", "t1-trends-month")
        XCTAssertTrue(app.staticTexts["Trends"].exists)
        app.buttons["One week"].tap(); sleep(1); shot("t2-trends-week")
        let plot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.42))
        plot.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.42)))
        app.buttons["Three months"].tap(); sleep(1); shot("t3-trends-quarter")
        app.buttons["One month"].tap()
        let weight = button("Weight")
        weight.tap(); sleep(1); shot("t4-trends-weight")
        app.swipeUp(); sleep(1); shot("t5-trends-bottom")
        app.terminate()

        launch("profile")
        open("Weight", "p1-weight")
        app.buttons["1M"].firstMatch.tap(); sleep(1); shot("p2-weight-month")
        app.terminate()
        launch("profile")
        open("Height", "p3-height"); shut()
        open("Goal,", "p4-goal"); shut()
        app.terminate()
        launch("profile")
        let more = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'more'")).firstMatch
        if more.exists { more.tap(); sleep(1) }
        shot("p5-profile")
        if button("Age").exists { open("Age", "p6-age"); shut() }
        if button("Activity").exists { open("Activity", "p7-plan") }
    }
}
