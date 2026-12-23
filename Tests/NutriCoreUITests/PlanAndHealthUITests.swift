import XCTest

final class PlanAndHealthUITests: XCTestCase {
    let app = XCUIApplication()
    private func open(_ tab: String) {
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab, "-isGuest", "YES", "-demoWeek", "-demoHealth"]
        app.launch()
    }
    private func shot(_ n: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + n; a.lifetime = .keepAlways; add(a) }

    func testHealthPageAndDietChangeMacros() {
        open("profile")
        let sleep = app.buttons["Sleep and activity"].firstMatch
        XCTAssertTrue(sleep.waitForExistence(timeout: 20))
        sleep.tap()
        XCTAssertTrue(app.staticTexts["Last night"].waitForExistence(timeout: 5)); sleep_(1); shot("health")
        app.buttons["Close"].firstMatch.tap(); sleep_(1)

        app.buttons["More info"].firstMatch.tap(); sleep_(1)
        app.swipeUp(); sleep_(1); shot("profile-more")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Diet'")).firstMatch.tap()
        let macros = app.staticTexts["planMacros"]
        XCTAssertTrue(macros.waitForExistence(timeout: 5))
        let before = macros.label
        app.buttons["Keto"].firstMatch.tap(); sleep_(1)
        XCTAssertNotEqual(macros.label, before, "the diet didn't change the macros"); shot("plan")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(macros.waitForNonExistence(timeout: 4))
    }

    func testRawFoodSafetyOpens() {
        open("profile")
        let row = app.buttons["Raw food safety"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        if row.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow); sleep_(1) }
        row.tap()
        XCTAssertTrue(app.buttons["Check my lots"].waitForExistence(timeout: 6)); sleep_(1); shot("safety")
        app.buttons["Add batch"].tap(); sleep_(2); shot("batch")
        app.swipeDown(velocity: .fast); sleep_(1)
        app.buttons["Log raw food"].tap(); sleep_(2); shot("rawlog")
    }

    func testBurnedRingOnHome() {
        open("home")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Calories' AND value CONTAINS 'burned'")).firstMatch.waitForExistence(timeout: 20))
        sleep_(3); shot("ring")
    }
    private func sleep_(_ s: UInt32) { Foundation.sleep(s) }
}
