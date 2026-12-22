import XCTest

/// Swiping between pages, from the edges and from the middle of a page, on the real app with the sample store.
final class PageSwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "data"]
        app.launch()
    }

    private func selected(_ tab: String) -> Bool { app.buttons[tab].firstMatch.isSelected }

    /// A drag from just inside one edge, a third of the way across, at mid height.
    private func swipe(fromRight: Bool) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: fromRight ? 0.985 : 0.015, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: fromRight ? 0.6 : 0.4, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    func testEdgeSwipesTurnPages() {
        XCTAssertTrue(app.buttons["Data"].waitForExistence(timeout: 10))
        XCTAssertTrue(selected("Data"))

        swipe(fromRight: true)                        // next: Profile
        XCTAssertTrue(app.buttons["Profile"].wait(for: \.isSelected, toEqual: true, timeout: 3))

        swipe(fromRight: true)                        // Profile is last: stays
        sleep(1)
        XCTAssertTrue(selected("Profile"))

        swipe(fromRight: false)                       // previous: Data
        XCTAssertTrue(app.buttons["Data"].wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    func testSwipingTheDataWheelDoesNotTurnThePage() {
        XCTAssertTrue(app.buttons["Data"].waitForExistence(timeout: 10))
        // A swipe in the middle of the screen belongs to the wheel.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
        sleep(1)
        XCTAssertTrue(selected("Data"))
    }

    private func drag(_ x0: Double, _ x1: Double, y: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y)))
    }
    private func open(_ tab: String) {
        app.buttons[tab].firstMatch.tap()
        XCTAssertTrue(app.buttons[tab].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 3))
        sleep(1)
    }
    private func arrives(at tab: String, _ why: String) {
        XCTAssertTrue(app.buttons[tab].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 3), why)
        sleep(1)
    }

    /// From the middle of a page, wherever a sideways swipe isn't something else's.
    func testSwipesFromTheMiddle() {
        XCTAssertTrue(app.buttons["Data"].waitForExistence(timeout: 10))
        // Data: over the wheel it's the wheel's (see below), over the header it's the page's.
        drag(0.85, 0.3, y: 0.1); arrives(at: "Profile", "Data's header should turn the page")
        XCTAssertTrue(app.buttons["Settings"].firstMatch.isHittable, "Profile isn't there after the swipe")
        drag(0.2, 0.75, y: 0.6); arrives(at: "Data", "Profile should swipe back to Data")

        open("Home")
        // Starting on a button: the page turns and the button isn't pressed.
        drag(0.8, 0.25, y: 0.62); arrives(at: "Map", "Home should swipe on to Map")
        XCTAssertFalse(app.buttons["Send"].exists)
        // The map moves under the finger instead; from its edge the page turns.
        drag(0.75, 0.3, y: 0.45); sleep(1); XCTAssertTrue(selected("Map"), "dragging the map turned the page")
        drag(0.99, 0.5, y: 0.45); arrives(at: "Scan", "Map's edge should turn the page")
        XCTAssertTrue(app.buttons["Barcode"].firstMatch.waitForExistence(timeout: 4), "the scanner didn't appear")
        drag(0.8, 0.3, y: 0.5); arrives(at: "Data", "Scan should swipe on to Data")

        // A short, slow drag springs back.
        open("Home")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.45))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.45)),
                   withVelocity: 120, thenHoldForDuration: 0.3)
        sleep(1); XCTAssertTrue(selected("Home"), "a short drag shouldn't turn the page")
    }
}
