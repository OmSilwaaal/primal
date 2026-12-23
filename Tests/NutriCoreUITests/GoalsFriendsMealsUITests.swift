import XCTest

/// Goals that follow the log, Friends without rankings, and writing out a whole meal — on made-up data only.
final class GoalsFriendsMealsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    private func launch(_ tab: String, _ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", tab, "-isGuest", "YES", "-demoWeek", "-demoFriends"] + extra
        app.launch()
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-" + name; a.lifetime = .keepAlways; add(a)
    }
    private func text(_ start: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }
    private func button(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }
    private func swipeUntil(_ e: XCUIElement, _ tries: Int = 6) {
        for _ in 0..<tries where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
    }

    func testHomeGoalsOpenAndFollowTheLog() {
        launch("home")
        let tile = button("Goals, ")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        swipeUntil(tile)
        shot("1-home")
        tile.tap()
        XCTAssertTrue(text("This week").waitForExistence(timeout: 5))
        sleep(1)
        shot("2-goals")
        let protein = button("Hit protein")
        XCTAssertTrue(protein.exists)
        protein.tap()
        XCTAssertTrue(text("Last two weeks").waitForExistence(timeout: 5))
        sleep(1)
        shot("3-goal-detail")
        app.buttons["Close"].firstMatch.tap()
        sleep(1)
        app.swipeUp()
        sleep(1)
        shot("4-goals-lower")
    }

    func testMakeAGoalTheLogFollows() {
        launch("home")
        let tile = button("Goals, ")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        swipeUntil(tile)
        tile.tap()
        app.buttons["Add goal"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["New goal"].waitForExistence(timeout: 5))
        app.buttons["Enough fiber"].firstMatch.tap()
        sleep(1)
        shot("1-editor")
        app.swipeUp()
        sleep(1)
        shot("2-editor-lower")
        app.switches["Add to Apple Calendar"].firstMatch.exists ? app.switches["Add to Apple Calendar"].firstMatch.tap() : ()
        let save = app.buttons.matching(identifier: "Add goal").allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(save)
        save?.tap()
        XCTAssertTrue(button("Enough fiber").waitForExistence(timeout: 5))
    }

    func testFriendsHaveNoRankingAndCanBeSentAMeal() {
        launch("profile")
        let card = button("Friends")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        swipeUntil(card)
        card.tap()
        XCTAssertTrue(app.buttons["Send a meal"].waitForExistence(timeout: 5))
        for banned in ["kcal", "Last week", "Scored", "Trophy cabinet", "GOLD", "Gold"] {
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", banned)).firstMatch.exists, banned)
        }
        sleep(1)
        shot("1-friends")
        app.swipeUp()
        sleep(1)
        shot("2-friends-lower")
        app.swipeDown(); app.swipeDown()
        app.buttons["Send a meal"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["What you're eating"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Maya'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        let field = app.descendants(matching: .any)["What you're eating"].firstMatch
        let typed = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        (typed.exists ? typed : field).tap()
        app.typeText("Ramen, gyoza")
        sleep(1)
        shot("3-send")
        app.swipeUp()
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Send a meal"].waitForExistence(timeout: 5))
        sleep(2)
        let maya = button("Maya Chen")
        swipeUntil(maya)
        maya.tap()
        XCTAssertTrue(app.staticTexts["Between you"].waitForExistence(timeout: 5) || app.staticTexts["BETWEEN YOU"].exists)
        shot("4-friend")
        app.swipeUp()
        sleep(1)
        shot("5-friend-lower")
        XCTAssertTrue(app.staticTexts["Ramen, gyoza"].exists)
    }

    func testWriteOutAWholeMeal() {
        launch("home")
        let add = app.buttons["Add food"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        swipeUntil(add)
        add.tap()
        let write = button("Write out a whole meal")
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        sleep(1)
        shot("1-search")
        write.tap()
        XCTAssertTrue(app.staticTexts["Write your meal"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["What you ate"].exists, "not in the box that's already there")
        XCTAssertEqual(app.buttons.matching(identifier: "Close").count, 1, "a second page opened")
        sleep(1)
        app.typeText("Two scrambled eggs, a slice of sourdough with butter, half an avocado and a large latte")
        let review = app.buttons["Review 5 foods"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        shot("2-typed")
        review.tap()
        XCTAssertTrue(text("Check the amounts").waitForExistence(timeout: 5))
        sleep(1)
        shot("3-review")
        button("Add to ").tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Logged 5 foods'")).firstMatch.waitForExistence(timeout: 6))
        sleep(1)
        shot("4-logged")
        XCTAssertTrue(app.textFields["Search foods"].waitForExistence(timeout: 5), "the page left, or is still writing")
    }
}
