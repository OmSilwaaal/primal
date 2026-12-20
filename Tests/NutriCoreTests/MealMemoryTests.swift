import XCTest
@testable import NutriCore

/// A photo of a meal someone has logged before starts from their own portions of it (`MealMemory`).
final class MealMemoryTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "MealMemoryTests")
        defaults.removePersistentDomain(forName: "MealMemoryTests")
        defaults.removeObject(forKey: PortionLearning.storageKey)
    }

    private func item(_ name: String, _ grams: Double, count: Double? = nil, inferred: Bool = false) -> PhotoMeal.Item {
        PhotoMeal.Item(name: name, usdaQuery: name, grams: grams, raw: false, kcal: grams * 2, protein: grams * 0.1,
                       carbs: grams * 0.2, fat: grams * 0.05, count: count, unit: count == nil ? nil : "egg",
                       inferred: inferred)
    }

    private var bowl: [PhotoMeal.Item] {
        [item("Cilantro-lime rice", 220), item("Grilled chicken", 120), item("Black beans", 90),
         item("Cooking oil", 10, inferred: true)]
    }

    func testTheSameMealStartsFromWhatWasLoggedLastTime() {
        MealMemory.record(mealName: "Chicken burrito bowl",
                          logged: [(bowl[0], 150), (bowl[1], 160), (bowl[2], 90), (bowl[3], 10)], defaults)
        let next = MealMemory.apply([item("Lime rice", 240), item("Grilled chicken breast", 110), item("Black beans", 100),
                                     item("Cooking oil", 10, inferred: true)],
                                    mealName: "Burrito bowl with chicken", defaults)
        XCTAssertEqual(next.remembered, "Chicken burrito bowl")
        // Most of the way (70% for a meal logged once, geometrically) to the remembered grams.
        XCTAssertEqual(next.items[0].grams, (exp(0.3 * log(240) + 0.7 * log(150))).rounded())
        XCTAssertEqual(next.items[1].grams, (exp(0.3 * log(110) + 0.7 * log(160))).rounded())
        XCTAssertEqual(next.items[3].grams, 10, "inferred extras are left to the AI")
        XCTAssertEqual(next.items[0].estimatedGrams, 240, "the AI's own estimate is kept for PortionLearning")
        XCTAssertEqual(next.items[0].kcal, next.items[0].grams * 2, accuracy: 0.01, "macros follow the weight")
    }

    func testADifferentMealIsLeftAlone() {
        MealMemory.record(mealName: "Chicken burrito bowl",
                          logged: [(bowl[0], 150), (bowl[1], 160), (bowl[2], 90)], defaults)
        let salad = [item("Romaine lettuce", 80), item("Grilled chicken", 120), item("Croutons", 20)]
        let next = MealMemory.apply(salad, mealName: "Chicken Caesar salad", defaults)
        XCTAssertNil(next.remembered, "one food in common isn't the same meal")
        XCTAssertEqual(next.items.map(\.grams), [80, 120, 20])
    }

    func testRepeatsMergeIntoOneMealAndCountMore() {
        let log = { (rice: Double) in
            MealMemory.record(mealName: "Chicken burrito bowl",
                              logged: [(self.bowl[0], rice), (self.bowl[1], 150), (self.bowl[2], 90)], self.defaults)
        }
        log(150); log(170)
        let meals = MealMemory.meals(defaults)
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals[0].times, 2)
        XCTAssertEqual(meals[0].foods[MealMemory.key("Cilantro-lime rice")], 170, "the latest portion")
        let next = MealMemory.apply(bowl, mealName: "Chicken burrito bowl", defaults)
        XCTAssertEqual(next.items[0].grams, Foundation.exp(0.15 * Foundation.log(220.0) + 0.85 * Foundation.log(170.0)).rounded())
    }

    func testAWildlyDifferentPortionIsntTakenAsTheUsual() {
        MealMemory.record(mealName: "Chicken burrito bowl",
                          logged: [(bowl[0], 50), (bowl[1], 160), (bowl[2], 90)], defaults)
        let next = MealMemory.apply([item("Cilantro-lime rice", 600), item("Grilled chicken", 120), item("Black beans", 90)],
                                    mealName: "Chicken burrito bowl", defaults)
        XCTAssertEqual(next.items[0].grams, 600, "12× the remembered rice: a different portion")
        XCTAssertNotEqual(next.items[1].grams, 120)
    }

    func testPortionLearningLearnsFromTheAIsEstimateNotTheRememberedOne() {
        // The AI said 240 g, memory moved it to 175 g, and the person logged 175 g: 73% of the AI's estimate.
        let shown = item("Rice", 240).resized(to: 175)
        PortionLearning.record([(shown, 175)], factorUsed: 1, defaults)
        XCTAssertEqual(exp(PortionLearning.samples(defaults)[0]), 175.0 / 240, accuracy: 0.001)
    }

    func testKeepsOnlyRecentMeals() {
        for n in 0..<40 {
            MealMemory.record(mealName: "Meal \(n) special",
                              logged: [(item("Food\(n)a", 100), 100), (item("Food\(n)b", 100), 100)],
                              now: Date(timeIntervalSince1970: Double(n)), defaults)
        }
        let meals = MealMemory.meals(defaults)
        XCTAssertEqual(meals.count, MealMemory.keptMeals)
        XCTAssertEqual(meals.first?.name, "Meal 39 special")
    }
}
