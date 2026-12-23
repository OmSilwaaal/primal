import XCTest
@testable import NutriCore

@MainActor
final class TargetsAndHealthTests: XCTestCase {
    private func person(_ kg: Double, goal: Double, cm: Double = 178, age: Int = 30, sex: String = "Male", diet: String = "No preference") -> UserProfile {
        let p = UserProfile(); p.weightKg = kg; p.goalWeightKg = goal; p.heightCm = cm; p.age = age; p.sex = sex; p.dietType = diet
        return p
    }

    func testGoalWeightMovesCaloriesGently() {
        let same = person(80, goal: 80), lose = person(80, goal: 72), gain = person(65, goal: 72)
        XCTAssertEqual(same.dailyCalorieGoal, same.maintenanceCalories)
        XCTAssertLessThan(lose.dailyCalorieGoal, lose.maintenanceCalories)
        XCTAssertGreaterThanOrEqual(lose.calorieAdjustment, -500)
        XCTAssertGreaterThan(gain.calorieAdjustment, 0); XCTAssertLessThanOrEqual(gain.calorieAdjustment, 300)
        XCTAssertEqual(person(72.5, goal: 72).calorieAdjustment, 0, "there already")
    }

    func testNobodyIsCutWhoShouldNotBe() {
        XCTAssertEqual(person(80, goal: 60, age: 16).calorieAdjustment, 0)
        XCTAssertEqual(person(60, goal: 50).calorieAdjustment, 0, "goal under a healthy weight")
        for status in ["Pregnant", "Postpartum"] {
            let p = person(80, goal: 65, cm: 168, sex: "Female"); p.pregnancyStatus = status
            XCTAssertEqual(p.calorieAdjustment, 0, status)
        }
        let small = person(52, goal: 47, cm: 150, age: 60, sex: "Female"); small.activityLevel = "sedentary"
        XCTAssertGreaterThanOrEqual(small.dailyCalorieGoal, 1200)
    }

    func testMacrosAlwaysAddUp() {
        for diet in DietStep.diets { for goal in [60.0, 80, 95] { for age in [16, 30] {
            let p = person(80, goal: goal, age: age, diet: diet), m = p.macroTargets
            XCTAssertEqual(m.protein * 4 + m.carbs * 4 + m.fat * 9, p.dailyCalorieGoal, accuracy: 0.5, "\(diet) \(goal) \(age)")
            XCTAssertTrue(m.protein > 0 && m.fat > 0 && m.carbs >= 0, "\(diet) \(goal)")
        } } }
        XCTAssertLessThan(person(80, goal: 80, diet: "Keto").macroTargets.carbs, 50)
        XCTAssertEqual(person(80, goal: 80, diet: "Carnivore").macroTargets.carbs, 0, accuracy: 0.01)
        let list = buildNutrientList(from: [], goals: .from(person(80, goal: 80, diet: "Carnivore")))
        XCTAssertEqual(list.count, 28); XCTAssertFalse(list.contains { $0.id == "carb" }, "no carb target, so nothing to be low on")
        XCTAssertGreaterThan(person(80, goal: 80, age: 16, diet: "Keto").macroTargets.carbs, 200, "no keto split under 18")
        XCTAssertEqual(person(80, goal: 74).macroTargets.protein, min(79.2, 80) * 1.6, accuracy: 1.5)
    }

    func testBurnedOnlyCountsPastWhatTheTargetAlreadyHas() {
        let p = person(80, goal: 74), base = NutrientGoals.from(p).calories
        XCTAssertEqual(NutrientGoals.today(for: p, activeEnergy: p.assumedActiveEnergy - 50).calories, base, accuracy: 0.01)
        XCTAssertEqual(NutrientGoals.today(for: p, activeEnergy: p.assumedActiveEnergy + 150).calories, base + 150, accuracy: 0.01)
    }

    func testANightRecordedTwiceCountsOnce() {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        func at(_ h: Double) -> Date { today.addingTimeInterval(h * 3600) }
        let n = HealthDay.nights(from: [
            .init(start: at(-1), end: at(3), stage: .core), .init(start: at(3), end: at(4), stage: .deep), .init(start: at(4), end: at(6), stage: .rem),
            .init(start: at(-0.5), end: at(6.5), stage: .other),        // a ring, the same night
            .init(start: at(-24), end: at(-17), stage: .other),         // the night before
        ])
        XCTAssertEqual(n.count, 2)
        XCTAssertEqual(n.last?.day, today)
        XCTAssertEqual((n.last?.asleep ?? 0) / 3600, 7.5, accuracy: 0.01)
        XCTAssertEqual((n.last?.deep ?? 0) / 3600, 1, accuracy: 0.01)
    }

    func testRecoveryComparesWithTheirOwnUsual() {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        func days(_ now: Double, _ usual: Double, _ n: Int = 20) -> [Date: Double] {
            var d = [today: now]; for i in 1...n { d[cal.date(byAdding: .day, value: -i, to: today)!] = usual }; return d
        }
        XCTAssertNil(HealthDay.compare(days(60, 50, 4), today: today), "not enough days")
        var h = HealthDay(); XCTAssertNil(h.recovery)
        h.hrv = HealthDay.compare(days(70, 50), today: today); XCTAssertEqual(h.recovery, .good)
        h.hrv = HealthDay.compare(days(35, 50), today: today); h.restingHR = (62, 55); XCTAssertEqual(h.recovery, .low)
        h.hrv = (50, 50); h.restingHR = (55, 55); XCTAssertEqual(h.recovery, .usual)
    }
}
