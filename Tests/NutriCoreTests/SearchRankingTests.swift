import XCTest
@testable import NutriCore

/// Food search ordering, your own foods, Avalon's reference foods, recurring meals and the Home layout.
@MainActor
final class SearchRankingTests: XCTestCase {
    private func food(_ id: Int, _ name: String, type: String, brand: String? = nil, kcal: Double = 143) -> FoodSearchResult {
        FoodSearchResult(fdcId: id, description: name, dataType: type, brandOwner: brand,
                         foodNutrients: [FoodNutrientItem(nutrientId: 1008, value: kcal)])
    }

    // MARK: Ranking

    func testPlainEggsComeBeforeEggDishesAndBrandsAreSeparate() {
        let generic = [
            food(1, "Egg, yolk, raw, frozen, sugared, pasteurized", type: "SR Legacy", kcal: 307),
            food(2, "Eggs, scrambled, frozen mixture", type: "Survey (FNDDS)", kcal: 160),
            food(3, "Egg, whole, raw, fresh", type: "SR Legacy", kcal: 143),
            food(4, "Eggs, Grade A, Large, egg whole", type: "Foundation", kcal: 148),
        ]
        let branded = [
            food(10, "LARGE BROWN EGGS", type: "Branded", brand: "Vital Farms", kcal: 140),
            food(11, "EGG BITES", type: "Branded", brand: "Starbucks", kcal: 230),
        ]
        let r = FoodSearchRanking.rank(query: "eggs", generic: generic, branded: branded)
        XCTAssertEqual(r.foods.first?.fdcId, 3, "the plain raw egg should lead")
        XCTAssertFalse(r.foods.contains { $0.dataType == "Branded" }, "brands never mix into Foods")
        XCTAssertEqual(r.brands.count, 2)
        XCTAssertFalse(r.brandsFirst)
        // The sugared frozen yolk and the frozen scrambled mix are the least like "eggs".
        XCTAssertEqual(Set(r.foods.suffix(2).map(\.fdcId)), [1, 2])
    }

    func testABrandWithTheFoodInItsNameDoesntJumpAhead() {
        let r = FoodSearchRanking.rank(query: "eggs", generic: [
            food(3, "Egg, whole, raw, fresh", type: "SR Legacy"),
            food(6, "Egg, Benedict", type: "Survey (FNDDS)", kcal: 288),
            food(4, "Eggs, Grade A, Large, egg whole", type: "Foundation", kcal: 148),
        ], branded: [food(30, "EGGS", type: "Branded", brand: "Oakdell Egg Farms, Inc.")])
        XCTAssertFalse(r.brandsFirst)
        let parts = FoodSearchRanking.rank(query: "eggs", generic: [
            food(7, "Eggs, Grade A, Large, egg white", type: "Foundation", kcal: 55),
            food(4, "Eggs, Grade A, Large, egg whole", type: "Foundation", kcal: 148),
        ], branded: [])
        XCTAssertEqual(parts.foods.first?.fdcId, 4, "whole egg before egg white")
        XCTAssertLessThan(r.foods.firstIndex { $0.fdcId == 4 }!, r.foods.firstIndex { $0.fdcId == 6 }!,
                          "plain eggs before eggs Benedict")
    }

    func testBrandsMustNameWhatWasSearched() {
        let r = FoodSearchRanking.rank(query: "colostrum", generic: [], branded: [
            food(20, "DIARRHEA RELIEF DRINK MIX, VANILLA", type: "Branded", brand: "Pantherx"),
            food(21, "BOVINE COLOSTRUM POWDER", type: "Branded", brand: "Sovereign Labs"),
        ])
        XCTAssertEqual(r.brands.map(\.fdcId), [21], "a product that only lists it as an ingredient shouldn't show")
    }

    func testNamingABrandPutsBrandsFirst() {
        let r = FoodSearchRanking.rank(query: "vital farms eggs",
                                       generic: [food(3, "Egg, whole, raw, fresh", type: "SR Legacy")],
                                       branded: [food(10, "LARGE BROWN EGGS", type: "Branded", brand: "Vital Farms")])
        XCTAssertTrue(r.brandsFirst)
    }

    func testDuplicatesCollapse() {
        let r = FoodSearchRanking.rank(query: "egg", generic: [
            food(3, "Egg, whole, raw, fresh", type: "SR Legacy", kcal: 143),
            food(5, "Egg, whole, raw, fresh", type: "Survey (FNDDS)", kcal: 145),
        ], branded: [])
        XCTAssertEqual(r.foods.count, 1)
    }

    func testSynonymsReachUSDANames() {
        XCTAssertTrue(FoodSearchRanking.usdaQuery(for: "sea moss").contains("irishmoss"))
        XCTAssertTrue(FoodSearchRanking.usdaQuery(for: "sweetbreads").contains("thymus"))
        XCTAssertTrue(FoodSearchRanking.usdaQuery(for: "raw milk").contains("producer"))
        XCTAssertEqual(FoodSearchRanking.usdaQuery(for: "beef liver"), "beef liver")
    }

    // MARK: Avalon's foods

    func testColostrumAndOtherMissingFoodsAreFound() {
        for query in ["colostrum", "camel milk", "bee pollen", "royal jelly", "bone marrow", "collagen",
                      "desiccated liver", "ghee", "chlorella"] {
            XCTAssertFalse(AvalonFoods.search(query).isEmpty, "\(query) should be found")
        }
        let colostrum = AvalonFoods.search("colostrum")
        XCTAssertEqual(colostrum.count, 2)
        XCTAssertTrue(colostrum.allSatisfy { $0.dataType == AvalonFoods.dataType && $0.fdcId < 0 })
        XCTAssertTrue(AvalonFoods.search("pizza").isEmpty)
    }

    func testAvalonFoodsHaveSaneEnergy() {
        for f in AvalonFoods.all {
            // Atwater: 4 kcal/g protein and carbs, 9 kcal/g fat, within 15% (fibre and rounding).
            let atwater = 4 * f.proteinPer100g + 4 * f.carbsPer100g + 9 * f.fatPer100g
            XCTAssertEqual(f.caloriesPer100g, atwater, accuracy: max(20, atwater * 0.15), f.description)
            XCTAssertNotNil(f.note, f.description)
        }
    }

    func testAvalonFoodsRankAheadOfUnrelatedUSDA() {
        let r = FoodSearchRanking.rank(query: "colostrum", generic: [], branded: [],
                                       extras: AvalonFoods.search("colostrum"))
        XCTAssertEqual(r.foods.count, 2)
    }

    // MARK: Your foods

    private func meal(_ name: String, grams: Double, kcal: Double, daysAgo: Double) -> MealEntry {
        let m = MealEntry()
        m.foodName = name
        m.servingSize = grams
        m.calories = kcal
        m.protein = kcal / 10
        m.date = Date(timeIntervalSinceNow: -daysAgo * 86_400)
        return m
    }

    func testLoggedFoodsAreNewestFirstAndOnceEach() {
        let meals = [meal("Beef liver, raw", grams: 100, kcal: 135, daysAgo: 3),
                     meal("Egg, whole, raw, fresh", grams: 50, kcal: 72, daysAgo: 1),
                     meal("Beef liver, raw", grams: 80, kcal: 108, daysAgo: 0.5)]
        let all = FoodSearchResult.logged(from: meals, limit: 10)
        XCTAssertEqual(all.map(\.description), ["Beef liver, raw", "Egg, whole, raw, fresh"])
        // Rebuilt per 100 g from the newest portion, which it opens on.
        XCTAssertEqual(all[0].caloriesPer100g, 135, accuracy: 0.01)
        XCTAssertEqual(all[0].servingSize, 80)
        XCTAssertEqual(all[0].dataType, FoodSearchResult.loggedDataType)

        let eggs = FoodSearchResult.logged(from: meals, matching: "eggs", limit: 10)
        XCTAssertEqual(eggs.map(\.description), ["Egg, whole, raw, fresh"])
    }

    // MARK: Recurring meals

    func testRecurringMealSchedule() {
        let egg = FoodSearchResult.fromLogged(meal("Egg, whole, raw, fresh", grams: 100, kcal: 143, daysAgo: 0))
        var r = RecurringMeal(from: egg, grams: 100, unit: .gram)
        r.hour = 7; r.minute = 30
        XCTAssertEqual(r.kcal, 143, accuracy: 0.01)
        let cal = Calendar.current
        // Find the next Monday and Saturday.
        let monday = cal.nextDate(after: .now, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)!
        let saturday = cal.nextDate(after: .now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)!
        XCTAssertTrue(r.isDue(on: monday) && r.isDue(on: saturday), "empty means every day")
        r.weekdays = [2, 3, 4, 5, 6]
        XCTAssertTrue(r.isDue(on: monday))
        XCTAssertFalse(r.isDue(on: saturday))
        XCTAssertTrue(r.scheduleText.hasPrefix(String(localized: "Weekdays")))
        XCTAssertEqual(cal.component(.hour, from: r.time(on: monday)), 7)
        // It round-trips through storage.
        let data = try! JSONEncoder().encode([r])
        XCTAssertEqual(try! JSONDecoder().decode([RecurringMeal].self, from: data), [r])
    }

    // MARK: Home layout

    func testHomeLayoutKeepsEveryTileOnce() {
        XCTAssertEqual(HomeLayout.order(from: ""), HomeLayout.standard)
        // "ask" was a tile once (Ask is the header's button now): a saved order that has it drops it.
        XCTAssertEqual(HomeLayout.order(from: "meals,ask,dates,meals,bogus"),
                       [.meals, .dates, .calories, .addFood, .waterSun, .goals])
        let moved: [HomeSection] = [.calories, .addFood, .dates, .waterSun, .goals, .meals]
        XCTAssertEqual(HomeLayout.order(from: HomeLayout.encode(moved)), moved)
        XCTAssertEqual(HomeLayout.standard.firstIndex(of: .addFood), HomeLayout.standard.firstIndex(of: .calories)! + 1,
                       "Add food sits right under the calorie ring")
    }
}
