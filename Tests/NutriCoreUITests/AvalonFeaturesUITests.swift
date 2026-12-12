import XCTest

/// The Avalon additions, driven as a person would: the Add food bar under the ring, rearranging Home (hold, jiggle,
/// drag, Done, then Reset in Settings), search (recent foods, your foods first, colostrum), Settings rows, the map
/// (labelled pins, fly-in, the turning model) and the translations. Screenshots are kept on the result.
final class AvalonFeaturesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: [String] = [], tab: String = "home", scene: String = "forest") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab, "-isGuest", "YES", "-uiTestBackdrop", scene] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func element(_ app: XCUIApplication, labelBeginsWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", prefix)).firstMatch
    }

    // MARK: Home

    func testHomeBarRearrangeAndReset() {
        let app = launch(["-homeLayout", ""])
        let addFood = app.buttons["Add food"].firstMatch
        let ask = app.buttons["Ask Avalon"].firstMatch
        XCTAssertTrue(addFood.waitForExistence(timeout: 10), "no Add food bar on Home")
        XCTAssertTrue(app.buttons["Talk to add food"].exists, "no microphone on the bar")
        XCTAssertGreaterThan(addFood.frame.minY, ask.frame.maxY, "Add food should sit below the ring, under Ask")
        sleep(1)
        shot(app, "home")

        // One motion, as a finger would: hold the Add food bar, then drag it slowly up past the dates and Ask.
        // Holding starts rearranging (Done appears) without opening search, and the tile lands in Ask's slot.
        let from = addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to = ask.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
        from.press(forDuration: 0.6, thenDragTo: to, withVelocity: XCUIGestureVelocity(220), thenHoldForDuration: 0.3)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3), "holding a tile didn't start rearranging")
        XCTAssertFalse(app.textFields.firstMatch.waitForExistence(timeout: 1), "the hold also opened search")
        XCTAssertTrue(app.staticTexts["Hold and drag a tile to move it"].exists)
        shot(app, "home-dragged")
        XCTAssertLessThan(addFood.frame.minY, ask.frame.minY, "the tile didn't move up a slot")
        // It settled exactly into the top slot (no offset left over), with the gap above Ask.
        XCTAssertEqual(ask.frame.minY - addFood.frame.maxY, 12, accuracy: 3, "the tile didn't settle into its slot")

        // While rearranging, a second drag moves it back down, and a tap on a tile opens nothing.
        let from2 = addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to2 = ask.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9))
        from2.press(forDuration: 0.5, thenDragTo: to2, withVelocity: XCUIGestureVelocity(160), thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertGreaterThan(addFood.frame.minY, ask.frame.minY, "the second drag didn't move it back")
        ask.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["Close"].firstMatch.waitForExistence(timeout: 1), "a tap opened Ask while rearranging")
        // And up again, for the rest of the test.
        let from3 = addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        from3.press(forDuration: 0.5, thenDragTo: ask.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.1)),
                    withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertLessThan(addFood.frame.minY, ask.frame.minY)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 3))

        // It stays where it was put.
        app.terminate()
        let again = launch()
        let addFood2 = again.buttons["Add food"].firstMatch
        let ask2 = again.buttons["Ask Avalon"].firstMatch
        XCTAssertTrue(addFood2.waitForExistence(timeout: 10))
        XCTAssertLessThan(addFood2.frame.minY, ask2.frame.minY, "the new order wasn't kept")

        // Settings → Reset Home layout puts it back.
        again.buttons["Profile"].firstMatch.tap()
        again.buttons["Settings"].firstMatch.tap()
        let reset = element(again, labelBeginsWith: "Reset Home layout")
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        for _ in 0..<5 where !reset.isHittable { again.swipeUp(velocity: .slow) }
        XCTAssertTrue(element(again, labelBeginsWith: "Recurring meals").exists, "no Recurring meals row")
        XCTAssertTrue(element(again, labelBeginsWith: "Language").exists, "no Language row")
        shot(again, "settings")
        element(again, labelBeginsWith: "Reset Home layout").tap()
        again.buttons["Reset layout"].firstMatch.tap()
        again.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(addFood2.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertGreaterThan(addFood2.frame.minY, ask2.frame.maxY, "reset didn't restore the order")
    }

    /// Logs colostrum into the real (not sample) store, through Add food, so a normal launch has a ring to grow.
    /// Run on its own for screen recordings; it isn't part of the regular suite's checks.
    func testZZLogOneFoodForRecording() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("recording helper") }
        let app = XCUIApplication()
        app.launch()
        let addFood = app.buttons["Add food"].firstMatch
        XCTAssertTrue(addFood.waitForExistence(timeout: 15))
        addFood.tap()
        app.textFields.firstMatch.typeText("colostrum powder")
        let row = element(app, labelBeginsWith: "Colostrum Powder")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add to'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        // 300 g: about half the day, so plenty grows.
        for _ in 0..<20 { if app.buttons["More"].firstMatch.exists { app.buttons["More"].firstMatch.tap() } }
        add.tap()
        sleep(2)
    }

    /// Recording helper: a real launch, Map and back to Home, then a hold-and-drag.
    func testZZFinalAnimationPass() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("recording helper") }
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBackdrop", "forest"]
        app.launch()
        let addFood = app.buttons["Add food"].firstMatch
        XCTAssertTrue(addFood.waitForExistence(timeout: 15))
        sleep(4)
        app.buttons["Map"].firstMatch.tap()
        sleep(3)
        app.buttons["Home"].firstMatch.tap()
        sleep(4)
        let ask = app.buttons["Ask Avalon"].firstMatch
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: ask.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)),
                   withVelocity: XCUIGestureVelocity(120), thenHoldForDuration: 0.5)
        sleep(2)
        XCTAssertLessThan(addFood.frame.minY, ask.frame.minY)
        // Put it back so the phone-style layout is the standard one.
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: ask.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)),
                   withVelocity: XCUIGestureVelocity(120), thenHoldForDuration: 0.5)
        sleep(1)
        app.buttons["Done"].firstMatch.tap()
        sleep(1)
    }

    /// Scrolling Home works wherever the swipe starts: on the ring, the bars, the dates, the water and sun, the
    /// meals. Each swipe up must move the page, and each swipe back must bring it back. Slow drags and quick flicks.
    func testHomeScrollsFromEveryTile() {
        let app = launch(["-homeLayout", ""])
        let calories = app.otherElements["Calories"].firstMatch
        XCTAssertTrue(calories.waitForExistence(timeout: 10))
        sleep(1)
        let window = app.windows.firstMatch
        func y() -> CGFloat { calories.frame.minY }
        let top = y()
        var failures: [String] = []
        // Start points, as a fraction of the screen's height (the page at rest): Ask, the dates, the ring, the
        // macros, Add food, water and sun, the first meal.
        let starts: [(String, CGFloat)] = [("ask", 0.16), ("dates", 0.23), ("ring", 0.40), ("macros", 0.62),
                                           ("add food", 0.69), ("water & sun", 0.76), ("meals", 0.84)]
        for (name, fy) in starts {
            for (speed, velocity) in [("slow", XCUIGestureVelocity(350)), ("flick", XCUIGestureVelocity(2500))] {
                let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: fy))
                let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: max(0.05, fy - 0.3)))
                from.press(forDuration: 0.02, thenDragTo: to, withVelocity: velocity, thenHoldForDuration: 0)
                sleep(1)
                let moved = top - y()
                if moved < 60 { failures.append("\(speed) swipe up from \(name) moved \(Int(moved)) pt") }
                if app.buttons["Done"].exists { failures.append("\(speed) swipe from \(name) started rearranging") }
                if app.textFields.firstMatch.exists || app.buttons["Close"].firstMatch.exists {
                    failures.append("\(speed) swipe from \(name) opened something")
                }
                // Back to the top.
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                    .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
                           withVelocity: XCUIGestureVelocity(2500), thenHoldForDuration: 0)
                sleep(1)
                if abs(y() - top) > 4 { failures.append("couldn't scroll back after \(speed) swipe from \(name)") }
                if abs(y() - top) > 4 {
                    window.swipeDown(velocity: .fast); sleep(1)
                }
            }
        }
        XCTAssertEqual(failures, [], failures.joined(separator: "\n"))

        // Scrolled down, a hold still lifts the tile under the finger (Add food), and rearranging begins.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
                   withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertLessThan(y(), top - 30, "the page didn't scroll down")
        let addFood = app.buttons["Add food"].firstMatch
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.8)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3), "holding a tile on a scrolled page didn't start rearranging")
        XCTAssertFalse(app.textFields.firstMatch.exists, "the hold opened search")

        // While rearranging, a swipe still scrolls the page.
        let before = y()
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)),
                   withVelocity: XCUIGestureVelocity(800), thenHoldForDuration: 0)
        sleep(1)
        XCTAssertGreaterThan(y(), before + 20, "the page didn't scroll while rearranging")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 3))

        // Outside rearranging, holding a meal still opens its own menu, with Edit Home in it.
        window.swipeUp(velocity: .fast)
        sleep(1)
        let meal = element(app, labelBeginsWith: "Ribeye")
        if meal.waitForExistence(timeout: 3) {
            meal.press(forDuration: 1.0)
            XCTAssertTrue(app.buttons["Edit Home"].waitForExistence(timeout: 3), "a meal's hold menu didn't open")
            XCTAssertFalse(done.exists, "holding a meal started rearranging instead of its menu")
        }
    }

    // MARK: Search

    func testSearchYourFoodsAndColostrum() {
        let app = launch()
        let addFood = app.buttons["Add food"].firstMatch
        XCTAssertTrue(addFood.waitForExistence(timeout: 10))
        addFood.tap()

        // Before typing: what you've logged recently.
        XCTAssertTrue(app.staticTexts["Recent"].waitForExistence(timeout: 5), "no recent foods")
        XCTAssertTrue(app.buttons["Talk to search"].exists, "no microphone in search")
        shot(app, "search-recent")

        let field = app.textFields.firstMatch
        field.typeText("colostrum")
        let colostrum = element(app, labelBeginsWith: "Colostrum")
        XCTAssertTrue(colostrum.waitForExistence(timeout: 8), "colostrum isn't found")
        sleep(2)
        shot(app, "search-colostrum")
        colostrum.tap()
        XCTAssertTrue(element(app, labelBeginsWith: "Avalon reference").waitForExistence(timeout: 5),
                      "the portion card doesn't say where the numbers come from")
        shot(app, "search-colostrum-portion")
    }

    func testEggsSearchLeadsWithPlainEggs() {
        let app = launch()
        app.buttons["Add food"].firstMatch.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("eggs")
        XCTAssertTrue(app.staticTexts["Foods"].waitForExistence(timeout: 12), "no plain foods for eggs")
        sleep(2)
        app.swipeDown(velocity: .slow)   // keyboard away
        shot(app, "search-eggs")
    }

    func testSearchPutsYourFoodsFirst() {
        let app = launch()
        app.buttons["Add food"].firstMatch.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("ribeye")
        XCTAssertTrue(app.staticTexts["Your foods"].waitForExistence(timeout: 5), "your own ribeye isn't on top")
        shot(app, "search-your-foods")
    }

    // MARK: Recurring meals

    func testRecurringMealLogsItself() {
        let app = launch()
        XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Profile"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        let row = element(app, labelBeginsWith: "Recurring meals")
        for _ in 0..<5 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.staticTexts["No recurring meals yet"].waitForExistence(timeout: 5))
        app.buttons["Add a recurring meal"].firstMatch.tap()
        let ribeye = element(app, labelBeginsWith: "Ribeye")
        XCTAssertTrue(ribeye.waitForExistence(timeout: 5), "logged foods aren't offered")
        ribeye.tap()
        XCTAssertTrue(app.staticTexts["New recurring meal"].waitForExistence(timeout: 5))
        shot(app, "recurring-editor")
        app.buttons["Add recurring meal"].firstMatch.tap()
        XCTAssertTrue(element(app, labelBeginsWith: "Every day").waitForExistence(timeout: 5), "the meal isn't listed")
        shot(app, "recurring-list")

        // Due now (it starts at the current time): back on Home it has logged itself, once.
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(element(app, labelBeginsWith: "Logged — Ribeye").waitForExistence(timeout: 5), "no toast")
        shot(app, "recurring-logged")
        app.buttons["Profile"].firstMatch.tap()
        app.buttons["Home"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(element(app, labelBeginsWith: "Logged — Ribeye").waitForExistence(timeout: 2), "it logged twice")

        // Tidy up: delete it.
        app.buttons["Profile"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        for _ in 0..<5 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        element(app, labelBeginsWith: "Ribeye").firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No recurring meals yet"].waitForExistence(timeout: 5))
    }

    // MARK: Voice

    func testMicrophoneAsksThenListens() {
        let app = launch()
        addUIInterruptionMonitor(withDescription: "permissions") { alert in
            for label in ["Allow", "OK"] where alert.buttons[label].exists { alert.buttons[label].tap(); return true }
            return false
        }
        XCTAssertTrue(app.buttons["Talk to add food"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Talk to add food"].firstMatch.tap()
        // The permission alerts come from the system; touching the app lets the monitor answer them.
        for _ in 0..<3 { sleep(2); app.tap() }
        let listening = app.buttons["Stop listening"].firstMatch
        let problem = element(app, labelBeginsWith: "Couldn't start")
        let unavailable = element(app, labelBeginsWith: "Speech recognition isn't available")
        let off = element(app, labelBeginsWith: "Allow the microphone")
        XCTAssertTrue(listening.exists || problem.exists || unavailable.exists || off.exists
                      || app.staticTexts["Listening…"].exists || app.textFields.firstMatch.exists,
                      "the search sheet didn't open from the microphone")
        shot(app, "voice")
        XCTAssertEqual(app.state, .runningForeground, "the app quit")
    }

    // MARK: Map

    func testMapLabelsAndFlyIn() {
        let app = launch(tab: "map")
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km'")).firstMatch
        guard pin.waitForExistence(timeout: 25) else {
            shot(app, "map-no-pins")
            XCTFail("no places found (location or network)")
            return
        }
        sleep(2)
        shot(app, "map-pins")
        pin.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 5), "no place card")
        sleep(3)   // the camera flies in and the model turns
        shot(app, "map-zoomed")
        sleep(2)
        shot(app, "map-zoomed-later")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForNonExistence(timeout: 5))
    }

    // MARK: Languages

    func testTranslations() {
        for (lang, addFood) in [("es", "Añadir comida"), ("zh-Hans", "添加食物"), ("ar", "أضف طعامًا"), ("ru", "Добавить еду")] {
            let app = launch(["-AppleLanguages", "(\(lang))", "-appLanguage", lang])
            XCTAssertTrue(app.buttons[addFood].firstMatch.waitForExistence(timeout: 10), "\(lang): Add food isn't translated")
            shot(app, "home-\(lang)")
            app.terminate()
        }
    }
}
