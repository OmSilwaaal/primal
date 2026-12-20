import XCTest
@testable import NutriCore

/// USDA's foods carried in the app (`LocalUSDA`): photo scans match against these instead of searching USDA online.
final class LocalUSDATests: XCTestCase {
    private var live: Bool { ProcessInfo.processInfo.environment["LIVE_SERVICES"] == "1" }

    private func item(_ name: String, _ query: String, _ grams: Double, raw: Bool = false, kcal: Double,
                      p: Double = 0, c: Double = 0, f: Double = 0) -> PhotoMeal.Item {
        PhotoMeal.Item(name: name, usdaQuery: query, grams: grams, raw: raw, kcal: kcal, protein: p, carbs: c, fat: f)
    }

    /// What the scan model writes for everyday plates, and the kind of USDA record each must land on.
    private var everyday: [(PhotoMeal.Item, [String])] {
        [
            (item("White rice", "Rice, white, long-grain, regular, cooked", 180, kcal: 234, p: 5, c: 51), ["rice", "white", "cooked"]),
            (item("Brown rice", "Rice, brown, long-grain, cooked", 150, kcal: 185, c: 39), ["rice", "brown", "cooked"]),
            (item("Grilled chicken breast", "Chicken, broilers or fryers, breast, meat only, cooked, roasted", 120, kcal: 198, p: 37, f: 4),
             ["chicken", "breast", "cooked"]),
            (item("Salmon fillet", "Fish, salmon, Atlantic, farmed, cooked, dry heat", 140, kcal: 290, p: 31, f: 17), ["salmon", "cooked"]),
            (item("Steamed broccoli", "Broccoli, cooked, boiled, drained, without salt", 80, kcal: 28, c: 6), ["broccoli", "cooked"]),
            (item("Cooked spinach", "Spinach, cooked, boiled, drained, without salt", 70, kcal: 16, p: 2, c: 3), ["spinach", "cooked"]),
            (item("Avocado", "Avocados, raw, all commercial varieties", 60, raw: true, kcal: 96, f: 9), ["avocado", "raw"]),
            (item("Olive oil", "Oil, olive, salad or cooking", 8, kcal: 71, f: 8), ["oil", "olive"]),
            (item("Banana", "Bananas, raw", 118, raw: true, kcal: 105, c: 27), ["banana", "raw"]),
            (item("Scrambled eggs", "Egg, whole, cooked, scrambled", 100, kcal: 150, p: 10, f: 11), ["egg", "scrambled"]),
            (item("Black beans", "Beans, black, mature seeds, cooked, boiled, without salt", 90, kcal: 120, p: 8, c: 21), ["bean", "black"]),
            (item("Beef stew", "Beef stew with potatoes and vegetables", 300, kcal: 330, p: 24, c: 24, f: 15), ["beef", "stew"]),
            (item("Cheese pizza slice", "Pizza, cheese, from restaurant or fast food, medium crust", 110, kcal: 290, p: 12, c: 33, f: 11),
             ["pizza", "cheese"]),
            (item("Caesar dressing", "Salad dressing, caesar dressing, regular", 25, kcal: 135, f: 14), ["dressing", "caesar"]),
        ]
    }

    func testFileLoadsEveryDataset() throws {
        let start = Date()
        let usda = try XCTUnwrap(LocalUSDA.shared, "Resources/USDA/usda.tsv must be in the app")
        print("LOCAL USDA: \(usda.count) foods, loaded in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertGreaterThan(usda.count, 13_000)
        let rice = try XCTUnwrap(usda.food(fdcId: 168878))   // SR Legacy "Rice, white, long-grain, regular, enriched, cooked"
        XCTAssertEqual(rice.dataType, "SR Legacy")
        XCTAssertEqual(rice.energyKcal, 130, accuracy: 0.5)
        XCTAssertEqual(rice.nutrient(1003), 2.69, accuracy: 0.01)
        XCTAssertGreaterThan(rice.nutrientCount, 40, "ranks by USDA's full count, not just the nutrients carried")
        XCTAssertFalse(usda.search("beef stew", kinds: [.survey]).isEmpty, "FNDDS dishes are there")
    }

    func testEverydayFoodsMatch() throws {
        let usda = try XCTUnwrap(LocalUSDA.shared)
        for (item, words) in everyday {
            let match = PhotoMeal.localMatch(for: item, in: usda)
            let found = Set(PhotoMeal.words(match?.description ?? ""))
            XCTAssertTrue(words.allSatisfy(found.contains), "\(item.name) → \(match?.description ?? "no match")")
        }
    }

    func testRawPlateMatchesOnThePhone() async throws {
        let plate = [
            item("Ribeye steak", "Beef, ribeye, steak, raw", 220, raw: true, kcal: 560, p: 44, f: 42),
            item("Beef liver", "Beef, variety meats and by-products, liver, raw", 60, raw: true, kcal: 81, p: 12, c: 2, f: 2),
            item("Egg yolks", "Egg, yolk, raw, fresh", 34, raw: true, kcal: 110, p: 5, f: 9),
            item("Oysters", "Mollusks, oyster, Pacific, raw", 80, raw: true, kcal: 65, p: 8, c: 4, f: 2),
            item("Butter", "Butter, salted", 14, kcal: 100, f: 11),
            item("Blueberries", "Blueberries, raw", 75, raw: true, kcal: 43, c: 11),
        ]
        let result = await PhotoMeal.resolve(plate)
        XCTAssertEqual(result.matched, plate.count, result.parts.map { "\($0.item.name) → \($0.match?.description ?? "-")" }.joined(separator: "\n"))
        let entry = MealEntry(from: result.food, servingSize: result.grams)
        XCTAssertEqual(entry.calories, 959, accuracy: 959 * 0.25)
        XCTAssertGreaterThan(entry.vitaminB12, 30)    // liver + oysters
        XCTAssertGreaterThan(entry.vitaminA, 2000)    // liver
        XCTAssertGreaterThan(entry.zinc, 20)          // oysters
    }

    func testMatchingAPlateTakesMilliseconds() async throws {
        _ = try XCTUnwrap(LocalUSDA.shared)
        let plate = everyday.map(\.0)
        let start = Date()
        let result = await PhotoMeal.resolve(plate)
        let ms = Date().timeIntervalSince(start) * 1000
        print("LOCAL USDA: \(plate.count) foods matched (\(result.matched)) in \(Int(ms)) ms")
        XCTAssertLessThan(ms, 500)
    }

    /// The phone's matches against USDA's online search, food by food. Run with LIVE_SERVICES=1.
    func testLiveMatchesAgreeWithOnlineSearch() async throws {
        try XCTSkipUnless(live, "set TEST_RUNNER_LIVE_SERVICES=1 to call the real services")
        let usda = try XCTUnwrap(LocalUSDA.shared)
        var same = 0, close = 0
        for (item, _) in everyday {
            let local = PhotoMeal.localMatch(for: item, in: usda)
            let online = await PhotoMeal.resolve([item], usda: nil).parts.first?.match
            let a = local.map { $0.energyKcal * item.grams / 100 } ?? item.kcal
            let b = online.map { $0.energyKcal * item.grams / 100 } ?? item.kcal
            if local?.fdcId == online?.fdcId { same += 1 }
            if abs(a - b) <= max(10, 0.1 * b) { close += 1 }
            print("LIVE match: \(item.name) | phone: \(local?.description ?? "-") \(Int(a)) kcal | online: \(online?.description ?? "-") \(Int(b)) kcal")
        }
        print("LIVE match: same record \(same)/\(everyday.count), kcal within 10% \(close)/\(everyday.count)")
        XCTAssertGreaterThanOrEqual(close, everyday.count - 2)
    }
}
