import XCTest

/// Profile's trophy opens the daily brief straight to its first page: no launch rune or AVALON wordmark on the way.
final class BriefFromTrophyUITests: XCTestCase {
    func testTrophyOpensBriefWithoutRune() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "profile", "-isGuest", "YES"]
        app.launch()
        let trophy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'This week' OR label BEGINSWITH 'No trophy'")).firstMatch
        XCTAssertTrue(trophy.waitForExistence(timeout: 10))
        sleep(2)
        trophy.tap()
        for i in 0..<5 {
            usleep(150_000)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = "open-\(i)"; a.lifetime = .keepAlways; add(a)
            XCTAssertFalse(app.staticTexts["AVALON"].exists && app.staticTexts["AVALON"].isHittable)
        }
    }
}
