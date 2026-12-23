import XCTest
@testable import NutriCore

/// Meals typed out in words, read into foods and amounts.
final class TypedMealTests: XCTestCase {
    private static let usda = LocalUSDA.shared

    private func read(_ text: String, logged: [FoodSearchResult] = []) -> TypedMeal { TypedMeal.read(text, usda: Self.usda, logged: logged) }
    /// "name grams" for each food, for comparing at a glance.
    private func brief(_ text: String) -> [String] { read(text).foods.map { "\($0.item.name.lowercased()) \(Int($0.item.grams.rounded()))" } }

    func testEveryFoodInTheTableIsInUSDAWithEnergyAndSaneWeights() throws {
        let usda = try XCTUnwrap(Self.usda)
        XCTAssertGreaterThan(TypedFood.all.count, 220, "a line of the table didn't parse")
        var names = Set<String>()
        for food in TypedFood.all {
            let record = usda.food(fdcId: food.fdcId)
            XCTAssertNotNil(record, "\(food.name): no record \(food.fdcId)")
            if !["water", "diet coke", "tea", "green tea", "coffee"].contains(food.name) {
                XCTAssertGreaterThan(record?.energyKcal ?? 0, 0, food.name)
            }
            XCTAssertTrue((5...620).contains(food.serving), food.name)
            for p in food.pieces { XCTAssertTrue((1...900).contains(p.grams), "\(food.name) \(p.unit)") }
            for n in food.names { XCTAssertTrue(names.insert(n).inserted, "\(n) is listed twice") }
        }
    }

    func testAWholeMealInOneSentence() {
        let meal = read("I had two scrambled eggs, a slice of sourdough with butter and a large latte")
        XCTAssertEqual(meal.foods.map(\.item.name), ["Scrambled eggs", "Sourdough", "Butter", "Latte"])
        XCTAssertEqual(meal.foods.map { $0.item.grams.rounded() }, [100, 32, 10, 468])
        XCTAssertEqual(meal.foods[0].amount, "2 eggs")
        XCTAssertEqual(meal.foods[1].amount, "1 slice")
        XCTAssertTrue(meal.unknown.isEmpty)
        XCTAssertTrue((330...650).contains(meal.kcal), "\(meal.kcal)")
        XCTAssertTrue(meal.foods.allSatisfy { !$0.item.isUnsure })
    }

    func testAmountsHoweverTheyAreSaid() {
        XCTAssertEqual(brief("200g chicken breast"), ["chicken breast 200"])
        XCTAssertEqual(brief("chicken breast 200 g"), ["chicken breast 200"])
        XCTAssertEqual(brief("6 oz salmon"), ["salmon 170"])
        XCTAssertEqual(brief("1 1/2 cups of rice"), ["rice 237"])
        XCTAssertEqual(brief("½ cup oatmeal"), ["oatmeal 120"])
        XCTAssertEqual(brief("half an avocado"), ["avocado 75"])
        XCTAssertEqual(brief("a couple of bananas"), ["bananas 236"])
        XCTAssertEqual(brief("3 slices of pepperoni pizza"), ["pepperoni pizza 333"])
        XCTAssertEqual(brief("two pizza slices"), ["pizza 214"])
        XCTAssertEqual(brief("a dozen oysters"), ["oysters 168"])
        XCTAssertEqual(brief("2 tbsp peanut butter"), ["peanut butter 32"])
        XCTAssertEqual(brief("eggs x 3"), ["eggs 150"])
        XCTAssertEqual(brief("a bowl of ramen"), ["ramen 500"])
        XCTAssertEqual(brief("small banana"), ["banana 89"])
        XCTAssertEqual(brief("1.5 cups milk."), ["milk 366"])
        XCTAssertEqual(brief("2% milk"), ["2% milk 244"])
    }

    func testNamesWithAndInThemStayWhole() {
        XCTAssertEqual(read("mac and cheese and broccoli").foods.map(\.item.name), ["Mac and cheese", "Broccoli"])
        XCTAssertEqual(read("peanut butter and jelly sandwich, apple").foods.count, 2)
        XCTAssertEqual(read("spaghetti and meatballs with parmesan").foods.map(\.item.name), ["Spaghetti and meatballs", "Parmesan"])
    }

    func testMilkInACoffeeIsASplash() {
        XCTAssertEqual(brief("coffee with milk"), ["coffee 240", "milk 30"])
        XCTAssertEqual(brief("a bowl of cereal with milk"), ["cereal 40", "milk 125"])
        XCTAssertEqual(brief("a glass of milk"), ["milk 244"])
    }

    func testWhatWasLeftOutIsLeftOut() {
        XCTAssertEqual(read("burger without cheese, no onions and fries").foods.map(\.item.name), ["Burger", "Fries"])
    }

    func testFoodsOutsideTheTableComeFromUSDAAndAskForACheck() throws {
        let meal = read("venison and rice")
        XCTAssertEqual(meal.foods.count, 2)
        XCTAssertTrue(meal.foods[0].match.description.lowercased().contains("venison") || meal.foods[0].match.description.lowercased().contains("deer"),
                      meal.foods[0].match.description)
        XCTAssertTrue(meal.foods[0].item.isUnsure)
    }

    func testNonsenseIsHandedBackNotGuessed() {
        let meal = read("two flibbertigibbets and toast")
        XCTAssertEqual(meal.foods.map(\.item.name), ["Toast"])
        XCTAssertEqual(meal.unknown, ["two flibbertigibbets"])
        XCTAssertTrue(read("").foods.isEmpty)
        XCTAssertTrue(read("for lunch, and, with").foods.isEmpty)
    }

    func testMyOwnFoodsComeFirst() {
        let mine = MealEntry(); mine.foodName = "Nana's lentil pie"; mine.servingSize = 310; mine.calories = 620; mine.date = .now
        let meal = read("nana's lentil pie and an apple", logged: FoodSearchResult.logged(from: [mine], limit: 5))
        XCTAssertEqual(meal.foods.count, 2)
        XCTAssertEqual(meal.foods[0].item.grams, 310)
        XCTAssertEqual(meal.foods[0].kcal, 620, accuracy: 1)
        // A counted food counts pieces, not last time's portion twice over.
        let eggs = MealEntry(); eggs.foodName = "Scrambled eggs"; eggs.servingSize = 150; eggs.calories = 270; eggs.date = .now
        let two = read("two scrambled eggs", logged: FoodSearchResult.logged(from: [eggs], limit: 5))
        XCTAssertEqual(two.foods[0].item.grams, 100)
        XCTAssertEqual(two.foods[0].kcal, 180, accuracy: 1)
    }

    func testOneFoodIsASearchAndSeveralAreAMeal() {
        XCTAssertFalse(TypedMeal.soundsLikeAMeal("chicken breast"))
        XCTAssertFalse(TypedMeal.soundsLikeAMeal("mac and cheese"))
        XCTAssertFalse(TypedMeal.soundsLikeAMeal("beef liver, "))
        XCTAssertTrue(TypedMeal.soundsLikeAMeal("steak and eggs"))
        XCTAssertTrue(TypedMeal.soundsLikeAMeal("salmon, rice, broccoli"))
    }

    func testReadingAMealIsQuick() {
        _ = read("eggs")
        let start = Date()
        for _ in 0..<20 { _ = read("two eggs, sourdough toast with butter, half an avocado, venison sausage, a banana and a latte") }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 20, 0.15)
    }
}
