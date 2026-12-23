import Foundation

// MARK: - What a goal can be measured on

/// Something the app already logs that a goal can follow by itself: energy, water, time outside, meals logged, or any
/// nutrient. `id` is what's stored on the goal (nutrients use their `NutrientInfo` id).
struct GoalMetric: Identifiable, Hashable {
    let id: String
    let name: String
    let unit: String
    let icon: String
    /// What the stepper moves by, and a sensible daily amount for this person.
    let step: Double
    let suggested: Double

    static let calories = "cal", water = "water", sun = "sun", meals = "meals"

    /// Everything a goal can follow, the everyday ones first.
    static func all(goals: NutrientGoals, sunGoal: Int = 30) -> [GoalMetric] {
        let everyday = [
            GoalMetric(id: water, name: "Water", unit: "L", icon: "drop", step: 0.25, suggested: WaterSheet.goalMl / 1000),
            GoalMetric(id: sun, name: "Time outside", unit: "min", icon: "sun.max", step: 5, suggested: Double(sunGoal)),
            GoalMetric(id: meals, name: "Meals logged", unit: "meals", icon: "fork.knife", step: 1, suggested: 3),
        ]
        let nutrients = buildNutrientList(from: [], goals: goals).map { n in
            GoalMetric(id: n.id, name: n.id == calories ? "Energy" : n.name, unit: n.unit, icon: icon(n.id),
                       step: step(for: n.goal), suggested: rounded(n.goal))
        }
        let first = ["pro", "fib"]
        return first.compactMap { id in nutrients.first { $0.id == id } } + everyday
            + FoodKind.all.map { food(id: $0.metricID, name: $0.name, icon: $0.icon) }
            + nutrients.filter { !first.contains($0.id) }
    }

    /// Line symbols, one per group, matching the rest of the app.
    private static func icon(_ id: String) -> String {
        switch id {
        case "pro": "bolt"
        case "fib": "leaf"
        case "cal": "flame"
        case "carb": "circle.grid.2x2"
        case "fat", "o3": "fish"
        case "vd": "sun.max"
        case "ca", "ph": "mountain.2"
        case "fe", "cu", "zn", "se", "mn": "circle.hexagongrid"
        case "k", "mg", "iod": "waveform.path"
        default: "sparkles"
        }
    }

    /// About a twentieth of the target, on a round number.
    static func step(for target: Double) -> Double {
        let raw = target / 20
        for s in [0.1, 0.5, 1, 5, 10, 25, 50, 100] where raw <= s { return s }
        return 250
    }

    private static func rounded(_ v: Double) -> Double {
        let s = step(for: v)
        return max(s, (v / s).rounded() * s)
    }

    /// "2.5", "100", "1,000".
    static func text(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...(v < 10 ? 2 : 0)))) }
}

// MARK: - The log, by day

/// Food, water and time outside by day, for working out how far along each goal is. Built from what a screen has
/// already loaded; each day's figure is worked out once.
final class GoalLog {
    private let meals: [Date: [MealEntry]]
    private let ounces: [Date: Double]
    private let sun: [Date: Double]
    private let daylight: [Date: Double]
    private var known: [String: [Date: Double]] = [:]
    private let cal = Calendar.current
    let calorieBand = CalorieTarget.onTarget

    init(meals: [MealEntry], hydrations: [DailyHydration] = [], sun: [SunSession] = [], daylight: [Date: Double] = [:]) {
        let cal = Calendar.current
        self.meals = Dictionary(grouping: meals) { cal.startOfDay(for: $0.date) }
        ounces = hydrations.reduce(into: [:]) { $0[cal.startOfDay(for: $1.date), default: 0] += $1.waterOunces }
        self.sun = sun.reduce(into: [:]) { $0[cal.startOfDay(for: $1.start), default: 0] += $1.minutes }
        self.daylight = daylight
    }

    /// The day's total for a metric, in its own unit.
    func value(_ metric: String, on day: Date) -> Double {
        let d = cal.startOfDay(for: day)
        if let v = known[metric]?[d] { return v }
        let eaten = meals[d] ?? []
        let v: Double
        switch metric {
        // Drinks plus the water in food, as Home's tile counts it.
        case GoalMetric.water: v = ((ounces[d] ?? 0) * WaterSheet.mlPerOunce + FoodWater.millilitres(in: eaten)) / 1000
        case GoalMetric.sun: v = max(sun[d] ?? 0, daylight[d] ?? 0)
        case GoalMetric.meals: v = Double(Set(eaten.map { MealSlot.name(for: $0.date) }).count)
        case let food where food.hasPrefix(GoalMetric.foodPrefix):
            v = Double(eaten.filter { FoodKind.counts($0.foodName, for: food) }.count)
        default: v = Self.paths[metric].map { path in eaten.reduce(0) { $0 + $1[keyPath: path] } } ?? 0
        }
        known[metric, default: [:]][d] = v
        return v
    }

    private static let paths: [String: KeyPath<MealEntry, Double>] = [
        "cal": \.calories, "pro": \.protein, "carb": \.carbohydrates, "fat": \.totalFat, "fib": \.fiber, "o3": \.omega3,
        "va": \.vitaminA, "vc": \.vitaminC, "vd": \.vitaminD, "ve": \.vitaminE, "vk": \.vitaminK, "b1": \.thiamin,
        "b2": \.riboflavin, "b3": \.niacin, "b6": \.vitaminB6, "fol": \.folate, "b12": \.vitaminB12, "chol": \.choline,
        "k2": \.vitaminK2, "ca": \.calcium, "fe": \.iron, "mg": \.magnesium, "ph": \.phosphorus, "k": \.potassium,
        "zn": \.zinc, "se": \.selenium, "cu": \.copper, "mn": \.manganese, "iod": \.iodine,
    ]
    static func knows(_ metric: String) -> Bool {
        [GoalMetric.water, GoalMetric.sun, GoalMetric.meals].contains(metric) || paths[metric] != nil || metric.hasPrefix(GoalMetric.foodPrefix)
    }
}

// MARK: - Progress

extension GoalLog {
    /// How far along a goal is on a day, 0…1. Energy is a target to be near, not a number to beat, so it only
    /// completes inside the usual band.
    func progress(_ goal: Goal, on day: Date) -> Double {
        if goal.isDone(on: day) { return 1 }
        guard goal.isAutomatic else { return 0 }
        let share = value(goal.metric, on: day) / goal.target
        if goal.metric == GoalMetric.calories {
            return calorieBand.contains(share) ? 1 : min(share, 0.95)
        }
        return share >= 0.995 ? 1 : max(0, min(share, 0.99))
    }

    func isDone(_ goal: Goal, on day: Date) -> Bool { progress(goal, on: day) >= 1 }

    /// Done by the log rather than by hand, so there's nothing to untick.
    func isDoneByLog(_ goal: Goal, on day: Date) -> Bool { !goal.isDone(on: day) && isDone(goal, on: day) }

    /// The days of the week a day is in.
    func week(of day: Date) -> [Date] {
        let start = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? cal.startOfDay(for: day)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// Days done in the week a day is in (for "3 days a week" goals).
    func doneInWeek(_ goal: Goal, of day: Date) -> Int {
        week(of: day).filter { goal.isDue(on: $0) && isDone(goal, on: $0) }.count
    }

    /// A day's goals: how many count for it and how many are done. A "3 days a week" goal only counts on the days
    /// it's done, so the other days don't look like misses.
    func tally(_ goals: [Goal], on day: Date) -> (done: Int, due: Int) {
        var done = 0, due = 0
        for goal in goals where goal.isDue(on: day) {
            let isDone = isDone(goal, on: day)
            if isDone { done += 1 }
            if isDone || !goal.isFlexible { due += 1 }
        }
        return (done, due)
    }

    /// A week's goals so far: due counts days up to `today`, and the whole of each flexible goal's weekly number.
    func weekTally(_ goals: [Goal], of day: Date, today: Date = .now) -> (done: Int, due: Int) {
        let days = week(of: day), now = cal.startOfDay(for: today)
        var done = 0, due = 0
        for goal in goals {
            let active = days.filter { goal.isDue(on: $0) }
            guard !active.isEmpty else { continue }
            let met = active.filter { isDone(goal, on: $0) }.count
            if goal.isFlexible {
                let wanted = min(goal.timesPerWeek, active.count)
                done += min(met, wanted); due += wanted
            } else {
                done += met; due += active.filter { $0 <= now || isDone(goal, on: $0) }.count
            }
        }
        return (done, due)
    }

    /// How long someone has kept a goal up: days done (weeks, for "3 days a week" goals). One missed day in any seven
    /// doesn't end a run (a single miss makes no real difference to a habit), and today not being done yet isn't a
    /// miss.
    func run(_ goal: Goal, today: Date = .now, lookback: Int = 120) -> Int {
        let now = cal.startOfDay(for: today)
        guard let oldest = cal.date(byAdding: .day, value: -lookback, to: now) else { return 0 }
        let first = max(goal.start, oldest)
        if goal.isFlexible {
            var weeks = 0
            var day = now
            while day >= first {
                if doneInWeek(goal, of: day) >= goal.timesPerWeek { weeks += 1 }
                else if !cal.isDate(day, equalTo: now, toGranularity: .weekOfYear) { break }
                guard let before = cal.date(byAdding: .day, value: -7, to: day) else { break }
                day = before
            }
            return weeks
        }
        var kept = 0, position = 0
        var lastMiss: Int?
        var day = now
        while day >= first {
            if goal.isDue(on: day) {
                if isDone(goal, on: day) {
                    kept += 1; position += 1
                } else if day != now {
                    if let miss = lastMiss, position - miss < 7 { break }
                    lastMiss = position
                    position += 1
                }
            }
            guard let before = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return kept
    }

    /// "6-day run", "3-week run", or nil when there isn't one worth saying.
    func runText(_ goal: Goal, today: Date = .now) -> String? {
        let n = run(goal, today: today)
        guard n >= 2, !goal.isOneOff else { return nil }
        return goal.isFlexible ? "\(n)-week run" : "\(n)-day run"
    }

    /// Done and due days over the last `days` (today counts only once it's done).
    func recent(_ goal: Goal, days: Int = 30, today: Date = .now) -> (done: Int, due: Int) {
        let now = cal.startOfDay(for: today)
        let past = (0..<days).compactMap { cal.date(byAdding: .day, value: -$0, to: now) }.filter { goal.isDue(on: $0) }
        let done = past.filter { isDone(goal, on: $0) }.count
        if goal.isFlexible { return (done, max(done, Int((Double(past.count) / 7 * Double(goal.timesPerWeek)).rounded()))) }
        return (done, past.filter { $0 != now || isDone(goal, on: $0) }.count)
    }

    /// Where a measured goal stands: "62 of 100 g", with what's left when it isn't done.
    func status(_ goal: Goal, on day: Date, unit: String) -> String {
        let v = value(goal.metric, on: day)
        return "\(GoalMetric.text(v < 10 ? (v * 10).rounded() / 10 : v.rounded())) of \(GoalMetric.text(goal.target)) \(unit)"
    }
}

// MARK: - Ideas

/// A ready-made goal to start from.
struct GoalTemplate: Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case food, drink, outside, habits
        var id: Self { self }
        var title: String {
            switch self {
            case .food: "Food"
            case .drink: "Drink"
            case .outside: "Outside"
            case .habits: "Habits"
            }
        }
    }

    var title: String
    var icon: String
    var kind: Kind = .food
    var metric = ""
    /// 0 uses the metric's suggested amount.
    var target: Double = 0
    var timesPerWeek = 0
    /// Why it's suggested ("Averaging 34% of your target").
    var reason = ""
    var id: String { title + metric }

    /// Everyday ideas about adding good things, never about eating less or changing a body.
    static let all: [GoalTemplate] = [
        .init(title: "Hit protein", icon: "bolt", metric: "pro"),
        .init(title: "Enough fiber", icon: "leaf", metric: "fib"),
        .init(title: "Eat vegetables", icon: "carrot", metric: "food:vegetables", target: 1),
        .init(title: "Eat fish", icon: "fish", metric: "food:fish", target: 1, timesPerWeek: 2),
        .init(title: "Eat fruit", icon: "apple.logo", metric: "food:fruit", target: 1),
        .init(title: "Cook at home", icon: "frying.pan", timesPerWeek: 4),
        .init(title: "Try a new food", icon: "sparkles", timesPerWeek: 1),
        .init(title: "Drink water", icon: "drop", kind: .drink, metric: GoalMetric.water),
        .init(title: "Water before coffee", icon: "cup.and.saucer", kind: .drink),
        .init(title: "Water with every meal", icon: "waterbottle", kind: .drink),
        .init(title: "Time outside", icon: "sun.max", kind: .outside, metric: GoalMetric.sun),
        .init(title: "Morning sun", icon: "sunrise", kind: .outside),
        .init(title: "Walk 30 min", icon: "figure.walk", kind: .outside),
        .init(title: "Log three meals", icon: "fork.knife", kind: .habits, metric: GoalMetric.meals, target: 3),
        .init(title: "Eat without screens", icon: "iphone.slash", kind: .habits),
        .init(title: "Plan tomorrow's meals", icon: "calendar", kind: .habits),
        .init(title: "Sleep by 10", icon: "moon", kind: .habits),
    ]

    /// Up to three goals worth adding, from what's run lowest over the last week. Needs three logged days, and leaves
    /// out anything there's a goal for already.
    static func suggested(meals: [MealEntry], goals: NutrientGoals, existing: [Goal], now: Date = .now) -> [GoalTemplate] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        guard let from = cal.date(byAdding: .day, value: -7, to: today) else { return [] }
        let week = meals.filter { $0.date >= from && $0.date < today }
        let days = Set(week.map { cal.startOfDay(for: $0.date) }).count
        guard days >= 3 else { return [] }
        let taken = Set(existing.map(\.metric))
        // Nutrients most foods record, so a low figure means the food, not missing data.
        let trusted: Set<String> = ["pro", "fib", "va", "vc", "vd", "ve", "ca", "fe", "mg", "k", "zn", "fol", "b12"]
        return buildNutrientList(from: week, goals: goals)
            .filter { trusted.contains($0.id) && !taken.contains($0.id) }
            .map { ($0, $0.goal > 0 ? $0.current / Double(days) / $0.goal : 1) }
            .filter { $0.1 < 0.8 }
            .sorted { $0.1 < $1.1 }
            .prefix(3)
            .map { n, share in
                let metric = GoalMetric.all(goals: goals).first { $0.id == n.id }
                return GoalTemplate(title: "More \(n.name.hasPrefix("Vitamin") ? n.name : n.name.lowercased())",
                                    icon: metric?.icon ?? "target", metric: n.id,
                                    reason: "Averaging \(Int((share * 100).rounded()))% of your target")
            }
    }
}
