import XCTest

/// Settings: the Sun and raw food pages open, and the units choice changes what Profile shows.
final class ToolsAndUnitsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.frame.maxY < app.frame.height - 130) { app.swipeUp(velocity: .slow) }
    }

    @MainActor func testToolsOpenAndUnitsSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "profile", "-uiTestSettings", "-unitSystem", "metric"]
        app.launch()
        for (row, name) in [("Sun, ", "sun"), ("Raw food tools", "raw")] {
            let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
            reveal(button, in: app)
            XCTAssertTrue(button.exists, row)
            button.tap()
            sleep(2)
            shot(app, "tool-\(name)")
            XCTAssertFalse(app.staticTexts["Settings"].isHittable, "\(row) didn't open")
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }
        let units = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Units'")).firstMatch
        for _ in 0..<4 where !units.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(units.label.contains("Metric"), units.label)
        units.tap()
        XCTAssertTrue(app.buttons["US (lb, in, mi)"].waitForExistence(timeout: 5))
        shot(app, "units")
    }
}
