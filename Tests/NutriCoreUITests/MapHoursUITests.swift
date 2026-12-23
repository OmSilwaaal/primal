import XCTest

/// Pins say whether a place is open, and its card says until when. Needs a location and the network; skipped without.
final class MapHoursUITests: XCTestCase {
    func testPinsShowWhatIsOpen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "map", "-isGuest", "YES", "-demoWeek"]
        app.launch()
        func shot(_ name: String) {
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + name; a.lifetime = .keepAlways; add(a)
        }
        let anyPin = app.buttons.matching(NSPredicate(format: "label CONTAINS ' km' OR label CONTAINS ' mi'")).firstMatch
        try XCTSkipUnless(anyPin.waitForExistence(timeout: 15), "no places found (location or network)")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.83)).tap()   // the next chip on the wheel: Butchers
        let known = app.buttons.matching(NSPredicate(format: "label CONTAINS ', Open ' OR label CONTAINS ', Closed'"))
        try XCTSkipUnless(known.firstMatch.waitForExistence(timeout: 25), "no hours found")
        sleep(6)
        shot("map-hours")
        guard let pin = known.allElementsBoundByIndex.first(where: \.isHittable) else { return XCTFail("no pin with hours on screen") }
        pin.tap()
        XCTAssertTrue(app.staticTexts["From their website"].waitForExistence(timeout: 5), "the card doesn't say when it's open")
        sleep(3)
        shot("map-hours-card")
        let apple = app.buttons["Hours and photos from Apple Maps"]
        if apple.exists { apple.tap(); sleep(4); shot("map-hours-apple") }
    }
}
