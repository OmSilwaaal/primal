import XCTest

/// Settings: the units choice shows, and the Sun and raw food pages aren't offered.
final class UnitsUITests: XCTestCase {
    @MainActor func testUnitsChoice() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "profile", "-uiTestSettings", "-unitSystem", "metric"]
        app.launch()
        let units = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Units'")).firstMatch
        XCTAssertTrue(units.waitForExistence(timeout: 10))
        for _ in 0..<8 where units.frame.maxY > app.frame.height - 130 { app.swipeUp(velocity: .slow) }
        for removed in ["Sun, ", "Raw food tools"] {
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", removed)).firstMatch.exists, removed)
        }
        XCTAssertTrue(units.label.contains("Metric"), units.label)
        units.tap()
        XCTAssertTrue(app.buttons["US (lb, in, mi)"].waitForExistence(timeout: 5))
    }
}
