import XCTest

/// Screens to look at after a change to portions or the map: places with their line-drawn pins and detail card, a
/// food's own units in search ("medium" banana), and changing a logged meal's portion. Run with SHOTS_DIR set to
/// keep the screenshots; the map needs the simulator's location set (e.g. `xcrun simctl location booted set
/// 43.0731,-89.4012`).
final class PortionShotsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func launch(_ tab: String) -> XCUIApplication {
        let app = XCUIApplication()
        // A guest, so food search can open its anonymous session.
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab, "-isGuest", "YES"]
        app.launch()
        return app
    }

    func testMapPlaces() {
        let app = launch("map")
        let enable = app.buttons["Enable location"]
        if enable.waitForExistence(timeout: 5) {
            enable.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        let pin = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km'")).firstMatch
        if !pin.waitForExistence(timeout: 40) { shot(app, "debug-map"); XCTFail("no pins") }
        sleep(2)
        shot(app, "p1-map-farms")
        pin.tap()
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "p2-map-detail")

        // Foodshed prototype: the same view over satellite terrain, then the butchers' (closer) rings.
        app.buttons["Terrain"].firstMatch.tap()
        sleep(4)
        shot(app, "f1-terrain-detail")
        app.buttons["Close"].firstMatch.tap()
        sleep(2)
        shot(app, "f2-terrain-farms")
        app.buttons["Street map"].firstMatch.tap()
        // The category wheel reads as a picker to accessibility, so tap the chip right of centre.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.81, dy: 0.815)).tap()
        sleep(8)
        shot(app, "f3-street-butchers")
    }

    func testSearchUnitsAndEditPortion() {
        let app = launch("home")
        app.buttons["Log food"].firstMatch.tap()
        let field = app.textFields["Search foods"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("bananas raw")
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bananas, Raw'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        result.tap()

        // The card opens on 100 g, then switches to one medium banana once USDA's units arrive.
        let unit = app.buttons["Unit"].firstMatch
        XCTAssertTrue(unit.waitForExistence(timeout: 5))
        let medium = NSPredicate(format: "value == 'medium'")
        expectation(for: medium, evaluatedWith: unit)
        waitForExpectations(timeout: 20)
        sleep(1)
        shot(app, "p3-search-medium-banana")

        unit.tap()
        sleep(1)
        shot(app, "p4-unit-menu")
        app.buttons["large · 136 g"].firstMatch.tap()
        sleep(1)   // let the menu close before tapping under it
        let amount = app.descendants(matching: .any)["Amount"].firstMatch
        app.buttons["More"].firstMatch.tap()
        sleep(1)
        shot(app, "p5-two-large")
        XCTAssertEqual(amount.value as? String, "2 large, 272 grams")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add to'")).firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '2 large' AND label CONTAINS 'Bananas'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "p6-home-logged")

        row.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["More"].firstMatch.tap()
        sleep(1)
        shot(app, "p7-edit-three-large")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '3 large' AND label CONTAINS 'Bananas'"))
            .firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shot(app, "p8-home-updated")
    }
}
