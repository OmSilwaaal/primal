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

    /// Home's Sun tile ("Sun, 0, of 30 min"), not the header's date ("Sun, Dec 20, …").
    private func sunTile(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", "Sun, [0-9]+, of .*")).firstMatch
    }

    private func element(_ app: XCUIApplication, labelBeginsWith prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", prefix)).firstMatch
    }

    // MARK: Water

    /// Add water: the button fills with water from the left, then the sheet closes and the water is added.
    func testWaterPourFillsThenAdds() {
        let app = launch()
        let water = element(app, labelBeginsWith: "Water")
        XCTAssertTrue(water.waitForExistence(timeout: 10), "no Water tile on Home")
        water.tap()
        let add = app.buttons["Add 250 ml"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 4), "the water sheet didn't open")
        sleep(1)
        shot(app, "water-sheet")
        add.tap()
        let sheetTitle = app.staticTexts["Add water"].firstMatch
        XCTAssertTrue(sheetTitle.waitForNonExistence(timeout: 4), "the sheet didn't close after the pour")
        shot(app, "water-added")
    }

    /// Add time outside: the glass button warms to sunlight yellow and fades back, then the sheet closes.
    func testSunShineThenAdds() {
        let app = launch()
        let sun = element(app, labelBeginsWith: "Sun")
        XCTAssertTrue(sun.waitForExistence(timeout: 10), "no Sun tile on Home")
        sun.tap()
        let add = element(app, labelBeginsWith: "Add 15 min")
        XCTAssertTrue(add.waitForExistence(timeout: 4), "the sun sheet didn't open")
        sleep(1)
        add.tap()
        let title = app.staticTexts["Add time outside"].firstMatch
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the sheet didn't close after the shine")
    }

    // MARK: Brief

    /// The brief: Continue buttons on the first pages; the last page has the slider instead. A short drag springs
    /// back; a full slide closes the brief.
    func testBriefSlideToContinue() {
        let app = launch(["-showBrief", "-demoWeek"])
        let next = app.buttons["Continue"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), "no Continue on the first page")
        sleep(2)
        XCTAssertFalse(element(app, labelBeginsWith: "Slide to").exists, "the slider shows before the last page")
        next.tap()
        sleep(1)
        shot(app, "brief-page-2")
        XCTAssertTrue(app.buttons["Continue"].firstMatch.exists, "no Continue on the second page")
        app.buttons["Continue"].firstMatch.tap()
        let finish = element(app, labelBeginsWith: "Slide to finish")
        XCTAssertTrue(finish.waitForExistence(timeout: 3), "the last page has no slider")
        XCTAssertFalse(app.buttons["Continue"].firstMatch.exists, "Continue still shows on the last page")
        sleep(1)
        shot(app, "brief-page-3")
        let start = finish.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
        // Short of the end: springs back, the brief stays.
        start.press(forDuration: 0.1, thenDragTo: finish.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                    withVelocity: 300, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertTrue(finish.exists, "a short slide closed the brief")
        // All the way: closes.
        start.press(forDuration: 0.1, thenDragTo: finish.coordinate(withNormalizedOffset: CGVector(dx: 1.0, dy: 0.5)),
                    withVelocity: 900, thenHoldForDuration: 0.1)
        XCTAssertTrue(finish.waitForNonExistence(timeout: 4), "the brief didn't close")
    }

    // MARK: Data

    /// The Data wheel: swiped slowly, then flicked fast several times; the dot numbers come apart and gather.
    func testDataDotsScatterOnSwipe() {
        let app = launch(tab: "data")
        sleep(3)
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.42))
        mid.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.42)),
                  withVelocity: 180, thenHoldForDuration: 0.05)
        sleep(1)
        for _ in 0..<4 { app.swipeLeft(velocity: .fast) }
        sleep(1)
        for _ in 0..<3 { app.swipeRight(velocity: .fast) }
        sleep(1)
        shot(app, "data-settled")
    }

    // MARK: Home

    func testHomeBarRearrangeAndReset() {
        let app = launch(["-homeLayout", ""])
        let addFood = app.buttons["Add food"].firstMatch
        let water = element(app, labelBeginsWith: "Water")
        // Sun's frame is the tile's own (Water's takes in its wave art), so slots are measured on it.
        let sun = sunTile(app)
        XCTAssertTrue(addFood.waitForExistence(timeout: 10), "no Add food bar on Home")
        XCTAssertTrue(app.buttons["Talk to add food"].exists, "no microphone on the bar")
        XCTAssertTrue(app.buttons["Ask Avalon"].firstMatch.exists, "no Ask button in the header")
        XCTAssertTrue(water.waitForExistence(timeout: 5), "no Water tile")
        sleep(2)   // Home's opening animation
        let firstSlot = addFood.frame.minY
        XCTAssertEqual(sun.frame.minY - addFood.frame.maxY, 12, accuracy: 3, "Add food should sit right above water and sun")
        shot(app, "home")

        // One motion, as a finger would: hold the Add food bar, then drag it slowly down past water and sun.
        // It lands in their slot, and letting go ends rearranging: no Done left to tap, nothing opened.
        let from = addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to = water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95))
        from.press(forDuration: 0.6, thenDragTo: to, withVelocity: XCUIGestureVelocity(220), thenHoldForDuration: 0.3)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForNonExistence(timeout: 2), "rearranging didn't end when the tile was let go")
        XCTAssertFalse(app.staticTexts["Hold and drag a tile to move it"].exists)
        XCTAssertFalse(app.textFields.firstMatch.waitForExistence(timeout: 1), "the hold also opened search")
        shot(app, "home-dragged")
        XCTAssertGreaterThan(addFood.frame.minY, sun.frame.minY, "the tile didn't move down a slot")
        // It settled exactly into its slot (no offset left over), with the gap under water and sun.
        // Everything settled exactly into its slot (no offset left over): water and sun took the panel's first
        // slot, where Add food was, and Add food's frame stays put.
        XCTAssertEqual(sun.frame.minY, firstSlot, accuracy: 3, "water and sun didn't settle into the first slot")
        let settled = addFood.frame.minY
        usleep(500_000)
        XCTAssertEqual(addFood.frame.minY, settled, accuracy: 1, "the tile was still moving")

        // Home is back to normal: a tap on a tile works again (Water opens its sheet), and closes.
        water.tap()
        let add = element(app, labelBeginsWith: "Add 250")
        XCTAssertTrue(add.waitForExistence(timeout: 3), "a tap after rearranging didn't open Water")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(add.waitForNonExistence(timeout: 3))

        // A second hold-and-drag moves it back up, and again ends on letting go; a third puts it back down.
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.05)),
                   withVelocity: XCUIGestureVelocity(160), thenHoldForDuration: 0.3)
        XCTAssertTrue(done.waitForNonExistence(timeout: 2))
        XCTAssertLessThan(addFood.frame.minY, water.frame.minY, "the second drag didn't move it back")
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)),
                   withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.2)
        XCTAssertTrue(done.waitForNonExistence(timeout: 2))
        XCTAssertGreaterThan(addFood.frame.minY, water.frame.minY)

        // It stays where it was put.
        app.terminate()
        let again = launch()
        let addFood2 = again.buttons["Add food"].firstMatch
        let water2 = element(again, labelBeginsWith: "Water")
        XCTAssertTrue(addFood2.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(addFood2.frame.minY, water2.frame.minY, "the new order wasn't kept")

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
        XCTAssertLessThan(addFood2.frame.minY, water2.frame.minY, "reset didn't restore the order")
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
        app.textFields.firstMatch.tap()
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
        let water = element(app, labelBeginsWith: "Water")
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)),
                   withVelocity: XCUIGestureVelocity(120), thenHoldForDuration: 0.5)
        sleep(2)
        XCTAssertGreaterThan(addFood.frame.minY, water.frame.minY)
        // Put it back so the phone-style layout is the standard one.
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.05)),
                   withVelocity: XCUIGestureVelocity(120), thenHoldForDuration: 0.5)
        sleep(1)
        XCTAssertFalse(app.buttons["Done"].firstMatch.exists)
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

        // Scrolled down, a hold still lifts the tile under the finger: Add food carried up over the ring lands
        // above it, and letting go ends rearranging.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
                   withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertLessThan(y(), top - 30, "the page didn't scroll down")
        let addFood = app.buttons["Add food"].firstMatch
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: calories.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.1)),
                   withVelocity: XCUIGestureVelocity(250), thenHoldForDuration: 0.3)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForNonExistence(timeout: 2), "rearranging didn't end on letting go")
        XCTAssertFalse(app.textFields.firstMatch.exists, "the hold opened search")
        XCTAssertLessThan(addFood.frame.minY, calories.frame.minY, "the tile wasn't carried on a scrolled page")

        // Outside rearranging, holding a meal opens its own menu, with Edit Home in it (and doesn't lift the tile).
        window.swipeUp(velocity: .fast)
        sleep(1)
        let meal = element(app, labelBeginsWith: "Ribeye")
        XCTAssertTrue(meal.waitForExistence(timeout: 3), "no sample meal")
        meal.press(forDuration: 1.0)
        let editHome = app.buttons["Edit Home"].firstMatch
        XCTAssertTrue(editHome.waitForExistence(timeout: 3), "a meal's hold menu didn't open")
        XCTAssertFalse(done.exists, "holding a meal started rearranging instead of its menu")

        // Edit Home starts rearranging, which stays until Done. Meanwhile a swipe still scrolls the page.
        editHome.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 3), "Edit Home didn't start rearranging")
        let before = y()
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)),
                   withVelocity: XCUIGestureVelocity(800), thenHoldForDuration: 0)
        sleep(1)
        XCTAssertGreaterThan(y(), before + 20, "the page didn't scroll while rearranging")
        XCTAssertTrue(done.exists, "a scroll ended rearranging")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 3))
    }

    /// Recording helper: carries the water and sun tile up over the ring, slowly, and lets go.
    func testZZDragWaterAndSunForRecording() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("recording helper") }
        let app = launch(["-homeLayout", ""])
        let calories = app.otherElements["Calories"].firstMatch
        XCTAssertTrue(calories.waitForExistence(timeout: 10))
        sleep(2)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.02, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                   withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: 0.3)
        sleep(1)
        let water = element(app, labelBeginsWith: "Water")
        XCTAssertTrue(water.waitForExistence(timeout: 3))
        shot(app, "water-sun-before")
        water.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.6, thenDragTo: calories.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)),
                   withVelocity: XCUIGestureVelocity(90), thenHoldForDuration: 1.0)
        sleep(3)
        shot(app, "water-sun-dropped")
    }

    /// Profiling helper: walks the app as a person would (Home scrolling and rearranging, every tab, a place on
    /// the map, typing a search) so a profiler can watch where the time goes.
    func testZZExerciseForProfiling() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("profiling helper") }
        // Each phase's start, so the app's hitch log (-hitchLog) can be lined up with what was happening.
        func phase(_ name: String) { print(String(format: "PHASE %@ %.3f", name, Date().timeIntervalSince1970)) }
        let app = launch(["-homeLayout", "", "-hitchLog"])
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
        sleep(3)
        phase("home-scroll")
        for _ in 0..<3 {
            window.swipeUp(velocity: .default); usleep(600_000)
            window.swipeDown(velocity: .default); usleep(600_000)
        }
        sleep(1)
        phase("home-drag")
        let addFood = app.buttons["Add food"].firstMatch, water = element(app, labelBeginsWith: "Water")
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.95)),
                   withVelocity: XCUIGestureVelocity(150), thenHoldForDuration: 0.3)
        addFood.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.5, thenDragTo: water.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.05)),
                   withVelocity: XCUIGestureVelocity(150), thenHoldForDuration: 0.3)
        sleep(1)
        phase("tabs")
        for tab in ["Map", "Data", "Profile", "Home", "Data", "Home"] {
            app.buttons[tab].firstMatch.tap(); sleep(2)
        }
        phase("map-wait")
        app.buttons["Map"].firstMatch.tap()
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' OR (label CONTAINS ' mi' AND NOT label CONTAINS ' min')")).firstMatch
        if pin.waitForExistence(timeout: 20) {
            sleep(2)
            phase("map-fly-in")
            pin.tap(); sleep(4)
            phase("map-fly-out")
            app.buttons["Close"].firstMatch.tap(); sleep(3)
        }
        phase("search")
        app.buttons["Home"].firstMatch.tap(); sleep(1)
        app.buttons["Add food"].firstMatch.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("eggs"); sleep(2)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        field.typeText("colostrum"); sleep(2)
        phase("end")
    }

    /// Sampling helper: switches between Home, Data and Profile a few times, on an app that's already running.
    func testZZTabsForSampling() throws {
        guard ProcessInfo.processInfo.environment["AVALON_RECORDING"] == "1" else { throw XCTSkip("sampling helper") }
        let app = XCUIApplication()
        app.activate()
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForExistence(timeout: 15))
        sleep(6)   // time for the sampler to attach
        for _ in 0..<3 {
            for tab in ["Data", "Profile", "Home"] { app.buttons[tab].firstMatch.tap(); usleep(1_500_000) }
        }
    }

    // MARK: Search

    func testSearchYourFoodsAndColostrum() {
        let app = launch()
        let addFood = app.buttons["Add food"].firstMatch
        XCTAssertTrue(addFood.waitForExistence(timeout: 10))
        addFood.tap()

        // Before typing: what you've logged recently.
        XCTAssertTrue(app.buttons.matching(identifier: "recentFood").firstMatch
            .waitForExistence(timeout: 5), "no recent foods")
        XCTAssertTrue(app.buttons["Talk to search"].exists, "no microphone in search")
        shot(app, "search-recent")

        let field = app.textFields.firstMatch
        field.tap()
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
        field.tap()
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
        field.tap()
        field.typeText("ribeye")
        XCTAssertTrue(app.staticTexts["Your foods"].waitForExistence(timeout: 5), "your own ribeye isn't on top")
        shot(app, "search-your-foods")
    }

    // MARK: Recurring meals

    func testRecurringMealStartsFromItsNextTime() {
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

        // Its time today has already come: it starts tomorrow, so today's meal isn't logged a second time.
        // (Logging and catching up on later days: AuditFixTests.)
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Back"].firstMatch.tap()
        app.buttons["Home"].firstMatch.tap()
        XCTAssertFalse(element(app, labelBeginsWith: "Logged — Ribeye").waitForExistence(timeout: 4), "it logged at once")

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

    /// Home's microphone opens search and starts listening, which first asks for the microphone. (It once opened
    /// search without listening at all.) The microphone is declined here: the Simulator's audio can't be relied on to
    /// reach the Mac's microphone, so this checks the asking and the message rather than the recording.
    func testMicrophoneAsksThenListens() {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .microphone)
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-uiTestBackdrop", "forest"]
        var askedForMicrophone = false
        addUIInterruptionMonitor(withDescription: "permissions") { alert in
            if alert.label.localizedCaseInsensitiveContains("microphone") {
                askedForMicrophone = true
                alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch.tap()
                return true
            }
            for label in ["Allow", "OK"] where alert.buttons[label].exists { alert.buttons[label].tap(); return true }
            return false
        }
        app.launch()
        XCTAssertTrue(app.buttons["Talk to add food"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Talk to add food"].firstMatch.tap()
        // The permission alerts come from the system; touching the app lets the monitor answer them.
        for _ in 0..<3 { sleep(2); app.tap() }
        XCTAssertTrue(askedForMicrophone, "the microphone opened search without starting to listen")
        XCTAssertTrue(element(app, labelBeginsWith: "Allow the microphone").waitForExistence(timeout: 3),
                      "declining the microphone should say how to turn it on")
        shot(app, "voice")
        XCTAssertEqual(app.state, .runningForeground, "the app quit")
    }

    // MARK: Map

    func testMapLabelsAndFlyIn() {
        let app = launch(tab: "map")
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' OR (label CONTAINS ' mi' AND NOT label CONTAINS ' min')")).firstMatch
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
        // It glides back out to the overview of places (and stays there).
        sleep(3)
        shot(app, "map-closed")
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "the pins didn't come back after closing")

        // And again: flying in and out works every time.
        pin.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 5), "no place card the second time")
        sleep(3)
        shot(app, "map-zoomed-again")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForNonExistence(timeout: 5))
        sleep(3)
        shot(app, "map-closed-again")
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
