import XCTest
@testable import NutriCore

/// Mistakes found by running everyday foods through the matching (December 2026), kept so they stay fixed.
final class DetectionAuditTests: XCTestCase {
    private func match(_ query: String, raw: Bool = false, kcal: Double) throws -> String? {
        let usda = try XCTUnwrap(LocalUSDA.shared)
        return PhotoMeal.localMatch(for: item(query, 100, raw: raw, kcal: kcal), in: usda)?.description
    }
    private func item(_ name: String, _ grams: Double, raw: Bool = false, kcal: Double = 100) -> PhotoMeal.Item {
        PhotoMeal.Item(name: name, usdaQuery: name, grams: grams, raw: raw, kcal: kcal, protein: 0, carbs: 0, fat: 0)
    }
    private func read(_ text: String) throws -> [(String, Double, String)] {
        TypedMeal.read(text, usda: try XCTUnwrap(LocalUSDA.shared)).foods.map { ($0.item.name, $0.item.grams, $0.match.description) }
    }

    func testOneAndManyAreTheSameFood() throws {
        XCTAssertEqual(PhotoMeal.words("Potatoes berries cookies tomatoes pie"), PhotoMeal.words("Potato berry cookie tomato pies"))
        XCTAssertTrue(try XCTUnwrap(match("Blueberry, raw", raw: true, kcal: 57)).hasPrefix("Blueberries"))
        XCTAssertTrue(try XCTUnwrap(match("Potato, baked, flesh and skin", kcal: 93)).hasPrefix("Potato"))
    }

    func testOrgansArentSwappedForMeat() throws {
        XCTAssertEqual(try match("Beef, bone marrow, raw", raw: true, kcal: 786), "Bone marrow, beef, raw")
        XCTAssertNil(try match("Beef blood, raw", raw: true, kcal: 80), "no USDA record: the AI's own numbers")
        XCTAssertTrue(try XCTUnwrap(match("Beef, liver, raw", raw: true, kcal: 135)).contains("liver"))
        XCTAssertFalse(try XCTUnwrap(match("Beef, ground, raw, 80% lean meat / 20% fat", raw: true, kcal: 254)).contains("liver"))
    }

    func testTheNearerRecordWins() throws {
        XCTAssertTrue(try XCTUnwrap(match("Bagel, plain", kcal: 264)).hasPrefix("Bagel"))
        XCTAssertTrue(try XCTUnwrap(match("Oatmeal, cooked", kcal: 71)).lowercased().contains("oatmeal"))
        XCTAssertTrue(try XCTUnwrap(match("Cabbage, raw, shredded", raw: true, kcal: 25)).hasPrefix("Cabbage"))
    }

    func testAmountsWithCommasAndHalves() throws {
        XCTAssertEqual(try read("1,000 g milk").first?.1, 1000)
        let two = try XCTUnwrap(read("two and a half cups of rice").first), one = try XCTUnwrap(read("1 cup of rice").first)
        XCTAssertEqual(two.1, one.1 * 2.5, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(read("1,5 cups rice").first).1, one.1 * 1.5, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(read("a cup and a half of rice").first).1, one.1 * 1.5, accuracy: 1)
        XCTAssertEqual(try read("an egg and a half bagel").count, 2)
        let steak = try XCTUnwrap(read("steak 12 ounces medium rare").first)
        XCTAssertEqual(steak.1, 340, accuracy: 1); XCTAssertFalse(steak.0.contains("12"))
    }

    func testSayings() throws {
        let raw = try XCTUnwrap(read("100 grams of raw ground beef").first)
        XCTAssertTrue(raw.2.contains("raw"), raw.2); XCTAssertEqual(raw.1, 100)
        XCTAssertTrue(try XCTUnwrap(read("ground beef").first).2.contains("cooked"))
        XCTAssertTrue(try XCTUnwrap(read("raw milk 500ml").first).2.hasPrefix("Milk"))
        XCTAssertEqual(try read("cream cheese bagel").count, 2)
        let bagels = try read("2 cream cheese bagels"); XCTAssertEqual(bagels.first?.1, 196)
        XCTAssertTrue(try XCTUnwrap(read("chips and salsa").first).2.hasPrefix("Tortilla chips"))
        XCTAssertTrue(try read("fish and chips").last!.2.lowercased().contains("french fried"))
        XCTAssertTrue(try XCTUnwrap(read("pasta with marinara").last).2.hasPrefix("Sauce"))
        XCTAssertEqual(try read("bacon egg and cheese").count, 1)
    }

    func testOneFoodIsntARememberedBowl() {
        let bowl = MealMemory.Meal(name: "Chicken burrito bowl", foods: ["chicken grilled": 150, "rice white": 260, "bean black": 90, "guacamole": 60], times: 3, lastLogged: .now)
        XCTAssertNil(MealMemory.recall(mealName: "White rice", items: [item("White rice", 150)], in: [bowl]))
        XCTAssertNil(MealMemory.recall(mealName: "Curry", items: [item("White rice", 150), item("Grilled chicken", 100)], in: [bowl]))
        XCTAssertNotNil(MealMemory.recall(mealName: "Burrito bowl", items: [item("White rice", 150), item("Grilled chicken", 100)], in: [bowl]))
    }

    func testOnlyServedFoodIsLearnedFrom() {
        XCTAssertTrue(PhotoMeal.isServed("meal"))
        XCTAssertFalse(PhotoMeal.isServed("packaged")); XCTAssertFalse(PhotoMeal.isServed("screen_or_print"))
    }
}
