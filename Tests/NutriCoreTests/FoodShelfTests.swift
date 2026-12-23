import XCTest
import SwiftData
@testable import NutriCore

@MainActor
final class FoodShelfTests: XCTestCase {
    private var saved: Data?
    override func setUp() async throws { saved = UserDefaults.standard.data(forKey: FoodShelf.storageKey); UserDefaults.standard.removeObject(forKey: FoodShelf.storageKey) }
    override func tearDown() async throws { UserDefaults.standard.set(saved, forKey: FoodShelf.storageKey); FoodShelf.shared.reload() }

    private func meal() -> MealEntry {
        let m = MealEntry(); m.foodName = "Beef stew, homemade"; m.servingSize = 300; m.calories = 420; m.protein = 33; m.iron = 4; m.purines = 90
        m.unit = ServingUnit(name: "bowl", plural: "bowls", grams: 300); m.source = "USDA"; m.fdcId = 7
        return m
    }

    func testOwnFoodLogsExactlyWhatItsLabelSays() {
        let bar = SavedFood(name: "Oat bar", servingGrams: 45, kcal: 190, protein: 6, carbs: 24, fat: 8, fiber: 3)
        let e = MealEntry(from: bar.food, servingSize: 90)
        XCTAssertEqual(e.calories, 380, accuracy: 0.1); XCTAssertEqual(e.protein, 12, accuracy: 0.01)
        XCTAssertEqual(e.fiber, 6, accuracy: 0.01); XCTAssertEqual(e.source, SavedFood.ownSource)
        XCTAssertEqual(bar.food.loggedUnit?.describe(grams: 90), "2 servings")
    }

    func testShelfKeepsFindsAndForgets() {
        let shelf = FoodShelf()
        XCTAssertTrue(shelf.toggle(.fromLogged(meal())))
        shelf.add(SavedFood(name: "Oat bar", servingGrams: 45, kcal: 190, protein: 6, carbs: 24, fat: 8, fiber: 3))
        let again = FoodShelf()
        XCTAssertEqual(again.foods, shelf.foods, "not saved")
        XCTAssertEqual(again.favourites.map(\.name), ["Beef stew, homemade"]); XCTAssertEqual(again.own.count, 1)
        XCTAssertEqual(again.matching("stew").first?.caloriesPer100g ?? 0, 140, accuracy: 0.1)
        XCTAssertEqual(again.first([.fromLogged(meal())]).count, 2, "listed twice")
        XCTAssertFalse(again.toggle(.fromLogged(meal())))
        XCTAssertTrue(again.favourites.isEmpty)
        XCTAssertTrue(again.toggle(again.own[0].food)); XCTAssertEqual(again.own.count, 1, "the star deleted a food they made")
    }

    func testRepeatingAMealCopiesEverythingButTheDate() {
        let m = meal(), date = Date(timeIntervalSince1970: 1_800_000_000), c = m.copied(to: date)
        XCTAssertNotEqual(c.id, m.id); XCTAssertEqual(c.date, date)
        for f in MealEntry.scaledFields { XCTAssertEqual(c[keyPath: f], m[keyPath: f]) }
        XCTAssertEqual(c.amountText, m.amountText); XCTAssertEqual(c.foodName, m.foodName); XCTAssertEqual(c.fdcId, 7)
    }

    func testPounds() {
        let lb = ServingUnit.pound
        XCTAssertTrue(ServingUnit.options([]).contains(lb))
        XCTAssertEqual(lb.describe(grams: lb.grams), "1 lb"); XCTAssertEqual(lb.describe(grams: lb.grams * 1.5), "1½ lb")
        XCTAssertEqual(lb.stepped(lb.grams, up: true), lb.grams * 1.25, accuracy: 0.01)
        XCTAssertEqual(lb.describe(grams: lb.switched(454, from: .gram)), "1 lb")
    }
}
