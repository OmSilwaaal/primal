import XCTest

/// Friends is off for this release: nothing in the app mentions it.
final class NoFriendsUITests: XCTestCase {
    func testNothingMentionsFriends() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "profile", "-isGuest", "YES", "-demoWeek"]
        app.launch()
        let friends = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'friend' AND NOT label CONTAINS[c] 'heart-friendly'"))
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 12))
        app.swipeUp(); app.swipeUp(); sleep(1)
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-profile-no-friends"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(friends.count, 0, "Profile: \(friends.firstMatch.label)")
        app.swipeDown(); app.swipeDown()
        app.buttons["Settings"].firstMatch.tap(); sleep(2)
        XCTAssertEqual(friends.count, 0, "Settings: \(friends.firstMatch.label)")
        app.swipeUp(); app.swipeUp(); sleep(1)
        XCTAssertEqual(friends.count, 0, "Settings, lower: \(friends.firstMatch.label)")
    }
}
