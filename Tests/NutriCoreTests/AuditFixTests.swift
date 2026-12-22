import SwiftData
import XCTest
@testable import NutriCore

/// The rules fixed after the December 2026 audit: recurring meals, targets, units, setup answers, who owns which
/// on-device data.
@MainActor final class AuditFixTests: XCTestCase {
    private var savedMeals: Any?

    override func setUp() async throws { savedMeals = UserDefaults.standard.object(forKey: "recurringMeals") }
    override func tearDown() async throws { UserDefaults.standard.set(savedMeals, forKey: "recurringMeals") }

    private func at(_ day: Int, _ hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func testDayKeyFollowsTheLocalDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // 8 pm on the 21st in Los Angeles is already the 22nd in UTC.
        let evening = ISO8601DateFormatter().date(from: "2026-12-22T04:00:00Z")!
        XCTAssertEqual(DayKey.string(evening, calendar: cal), "2026-12-21")
    }

    func testRecurringMealsCatchUpOnceAndNeverReachBack() throws {
        let container = try ModelContainer(for: MealEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        RecurringMeals.save([])
        var meal = try XCTUnwrap(Self.meal(hour: 8))
        // Added at noon: today's 8 am has passed, so nothing is logged today.
        RecurringMeals.upsert(meal, now: at(10, 12))
        XCTAssertEqual(RecurringMeals.logDue(in: context, now: at(10, 13)).count, 0)
        // Opened again three days later: the 11th, 12th and 13th, once each.
        _ = RecurringMeals.logDue(in: context, now: at(13, 9))
        _ = RecurringMeals.logDue(in: context, now: at(13, 10))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MealEntry>()), 3)
        // Turned off for a while, then on: the days it was off stay empty.
        meal.isOn = false; RecurringMeals.upsert(meal, now: at(13, 11))
        meal.isOn = true; RecurringMeals.upsert(meal, now: at(20, 7))
        _ = RecurringMeals.logDue(in: context, now: at(20, 9))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MealEntry>()), 4)
    }

    func testPregnancyTeenAndActivityTargets() {
        let p = UserProfile()
        p.sex = "Female"; p.age = 30; p.pregnancyStatus = "Pregnant"
        XCTAssertEqual(NutrientGoals.from(p).folate, 600)
        XCTAssertEqual(NutrientGoals.from(p).iron, 27)
        XCTAssertTrue(p.needsCarefulFoodTips)
        p.sex = "Male"   // a leftover status doesn't count
        XCTAssertEqual(NutrientGoals.from(p).iron, 8)
        XCTAssertFalse(p.needsCarefulFoodTips)
        p.age = 16
        XCTAssertEqual(NutrientGoals.from(p).calcium, 1300)
        p.age = 30; p.activityLevel = "moderate"
        let usual = NutrientGoals.from(p).calories
        // Activity the level already allows for isn't added twice.
        XCTAssertEqual(NutrientGoals.today(for: p, activeEnergy: p.assumedActiveEnergy).calories, usual, accuracy: 0.01)
        XCTAssertEqual(NutrientGoals.today(for: p, activeEnergy: p.assumedActiveEnergy + 200).calories, usual + 200, accuracy: 0.01)
    }

    func testCarefulTipsLeaveOutRawAndLiver() {
        let was = UserDefaults.standard.object(forKey: FoodSafety.storageKey)
        defer { UserDefaults.standard.set(was, forKey: FoodSafety.storageKey) }
        UserDefaults.standard.set(true, forKey: FoodSafety.storageKey)
        for id in NutrientExtras.quickSources.keys {
            let text = NutrientExtras.quick(id)!.lowercased()
            for word in ["raw", "liver", "oyster", "kidney", "roe", "spleen"] {
                XCTAssertFalse(text.contains(word), "\(id): \(text)")
            }
        }
        for kind in [Season.Kind.spring, .summer, .autumn, .winter] {
            XCTAssertFalse(SeasonalGuide.foods(for: kind, careful: true).contains { ["springmilk", "oysters", "organs", "shellfish"].contains($0.id) })
        }
    }

    func testWaterLabels() {
        XCTAssertEqual(WaterSheet.exactLitres(1000), "1")
        XCTAssertEqual(WaterSheet.exactLitres(1250), "1.25")
        XCTAssertEqual(WaterSheet.exactLitres(1500), "1.5")
    }

    func testSetupMeasurements() {
        var m = BodyEntry(weightKg: 70, heightCm: 178, imperial: true)
        XCTAssertEqual(m.feet, "5"); XCTAssertEqual(m.inches, "10")
        XCTAssertEqual(m.weightKg!, 70, accuracy: 0.1)
        m.inches = "14"
        XCTAssertNil(m.heightCm); XCTAssertNotNil(m.problem)
        m.inches = "10"; m.weight = "15"
        XCTAssertNil(m.weightKg)
        var c = BodyEntry(weightKg: 70, heightCm: 178, imperial: false)
        c.weight = "70,5"
        XCTAssertEqual(c.weightKg!, 70.5, accuracy: 0.001)
    }

    func testEachPersonKeepsTheirOwnData() {
        var owners = LocalStore.Owners()
        _ = owners.adopt("guest")
        let first = owners.currentFile
        _ = owners.adopt("account-a")          // the guest signs up: their data comes along
        XCTAssertEqual(owners.currentFile, first)
        _ = owners.adopt("account-b")          // someone else on the same phone starts empty
        XCTAssertNotEqual(owners.currentFile, first)
        _ = owners.adopt("account-a")
        XCTAssertEqual(owners.currentFile, first)
    }

    private static func meal(hour: Int) -> RecurringMeal? {
        var meal = RecurringMeal(from: FoodSearchResult(fdcId: 1, description: "Oats", dataType: "Foundation", foodNutrients: []),
                                 grams: 80, unit: .gram)
        meal.hour = hour; meal.minute = 0
        return meal
    }
}
