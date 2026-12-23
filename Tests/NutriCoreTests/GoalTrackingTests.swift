import XCTest
@testable import NutriCore

/// Goals that follow the log, "3 days a week" goals, and how runs are counted.
final class GoalTrackingTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: .now) }
    private func day(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: today)! }

    private func meal(_ ago: Int, protein: Double = 0, kcal: Double = 0, hour: Int = 12) -> MealEntry {
        let m = MealEntry(); m.foodName = "Food"; m.protein = protein; m.calories = kcal
        m.date = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day(ago))!
        return m
    }

    func testAMeasuredGoalFillsAndCompletesFromTheLog() {
        let goal = Goal(title: "Protein", icon: "bolt", start: day(5), metric: "pro", target: 100)
        let log = GoalLog(meals: [meal(0, protein: 40), meal(1, protein: 60), meal(1, protein: 41, hour: 19)])
        XCTAssertEqual(log.progress(goal, on: today), 0.4, accuracy: 0.001)
        XCTAssertFalse(log.isDone(goal, on: today))
        XCTAssertTrue(log.isDone(goal, on: day(1)))
        XCTAssertTrue(log.isDoneByLog(goal, on: day(1)))
        XCTAssertEqual(log.status(goal, on: today, unit: "g"), "40 of 100 g")
        goal.toggle(on: today) // ticking it by hand still works
        XCTAssertTrue(log.isDone(goal, on: today))
        XCTAssertFalse(log.isDoneByLog(goal, on: today))
    }

    func testEnergyIsATargetToBeNearNotToBeat() {
        let goal = Goal(title: "Energy", icon: "flame", start: day(5), metric: "cal", target: 2000)
        let log = GoalLog(meals: [meal(0, kcal: 1500), meal(1, kcal: 2100), meal(2, kcal: 3000)])
        XCTAssertFalse(log.isDone(goal, on: today))
        XCTAssertTrue(log.isDone(goal, on: day(1)))
        XCTAssertFalse(log.isDone(goal, on: day(2)))
    }

    func testWaterSunAndMealsCountAsHomeDoes() {
        let water = DailyHydration(); water.date = today; water.waterOunces = 2000 / WaterSheet.mlPerOunce
        let sun = SunSession(); sun.start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: today)!; sun.minutes = 20
        let eaten = [meal(0, hour: 8), meal(0, hour: 8), meal(0, hour: 19)]
        let log = GoalLog(meals: eaten, hydrations: [water], sun: [sun],
                          daylight: [today: 35])
        XCTAssertEqual(log.value(GoalMetric.water, on: today), 2 + FoodWater.millilitres(in: eaten) / 1000, accuracy: 0.001)
        XCTAssertEqual(log.value(GoalMetric.sun, on: today), 35, "Apple Health's figure when it's the higher one")
        XCTAssertEqual(log.value(GoalMetric.meals, on: today), 2, "two breakfast foods are one meal")
    }

    func testAnyDaysOfTheWeekOnlyCountWhenDone() {
        let goal = Goal(title: "Fish", icon: "fish", start: day(30), timesPerWeek: 2)
        let log = GoalLog(meals: [])
        XCTAssertTrue(goal.isFlexible)
        XCTAssertEqual(goal.scheduleText, "2 days a week")
        XCTAssertEqual(log.tally([goal], on: today).due, 0, "a day it isn't done is not a miss")
        goal.toggle(on: today)
        XCTAssertTrue(log.tally([goal], on: today) == (1, 1))
        XCTAssertEqual(log.doneInWeek(goal, of: today), 1)
        XCTAssertTrue(log.weekTally([goal], of: today) == (1, 2))
    }

    func testOneMissedDayDoesNotEndARun() {
        let goal = Goal(title: "Walk", icon: "figure.walk", start: day(30))
        let log = GoalLog(meals: [])
        for ago in [1, 2, 4, 5, 6] { goal.toggle(on: day(ago)) }      // 3 missed, today still to do
        XCTAssertEqual(log.run(goal), 5)
        XCTAssertEqual(log.runText(goal), "5-day run")
        let broken = Goal(title: "Walk", icon: "figure.walk", start: day(30))
        for ago in [1, 2, 5, 6] { broken.toggle(on: day(ago)) }       // two missed together
        XCTAssertEqual(log.run(broken), 2)
        XCTAssertEqual(log.run(Goal(title: "New", icon: "target", start: today)), 0)
    }

    func testAWeeklyRunCountsWeeksAndForgivesTheOneInProgress() {
        let goal = Goal(title: "Fish", icon: "fish", start: day(60), timesPerWeek: 1)
        let log = GoalLog(meals: [])
        let thisWeek = log.week(of: today)[0]
        for back in [1, 2] { goal.toggle(on: cal.date(byAdding: .day, value: -7 * back, to: thisWeek)!) }
        XCTAssertEqual(log.run(goal), 2)
        XCTAssertEqual(log.runText(goal), "2-week run")
    }

    func testEveryMetricCanBeReadAndHasASensibleAmount() {
        let metrics = GoalMetric.all(goals: .default)
        XCTAssertEqual(Set(metrics.map(\.id)).count, metrics.count)
        for m in metrics {
            XCTAssertTrue(GoalLog.knows(m.id), "nothing reads \(m.id)")
            XCTAssertGreaterThan(m.suggested, 0, m.id)
            XCTAssertGreaterThan(m.step, 0, m.id)
        }
        for t in GoalTemplate.all where !t.metric.isEmpty { XCTAssertTrue(GoalLog.knows(t.metric), t.title) }
        XCTAssertEqual(Set(GoalTemplate.all.map(\.title)).count, GoalTemplate.all.count)
    }

    func testIdeasComeFromWhatRanLowAndSkipExistingGoals() {
        XCTAssertTrue(GoalTemplate.suggested(meals: [meal(1, protein: 10)], goals: .default, existing: []).isEmpty,
                      "one day isn't enough to say")
        let week = (1...4).map { meal($0, protein: 500, kcal: 2000) }
        let ideas = GoalTemplate.suggested(meals: week, goals: .default, existing: [])
        XCTAssertEqual(ideas.count, 3)
        XCTAssertFalse(ideas.contains { $0.metric == "pro" })
        let first = ideas[0]
        let have = Goal(title: "x", icon: "x", start: today, metric: first.metric, target: 1)
        XCTAssertFalse(GoalTemplate.suggested(meals: week, goals: .default, existing: [have]).contains { $0.metric == first.metric })
    }

    func testRemindersFollowTheSchedule() {
        let daily = Goal(title: "a", icon: "x", start: today)
        XCTAssertTrue(Reminders.triggers(for: daily).isEmpty)
        daily.reminderMinutes = 8 * 60 + 30
        XCTAssertEqual(Reminders.triggers(for: daily), [DateComponents(hour: 8, minute: 30)])
        let some = Goal(title: "b", icon: "x", start: today, weekdays: [2, 5]); some.reminderMinutes = 0
        XCTAssertEqual(Reminders.triggers(for: some).map(\.weekday), [2, 5])
        let ended = Goal(title: "c", icon: "x", start: day(9), end: day(2)); ended.reminderMinutes = 60
        XCTAssertTrue(Reminders.triggers(for: ended).isEmpty)
    }
}
