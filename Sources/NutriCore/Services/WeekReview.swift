import Foundation

// MARK: - A week of eating, worked out
//
// One place that turns the log into what a person can act on: each nutrient day by day, the eating-well score and
// what's behind it, the vitamins and minerals most often missed (with foods from their own log that would fix them),
// what to focus on today, and the week's awards. The Data tab's open cards and the daily brief both read it, so they
// always agree. Days with nothing logged are left out of averages: not logging isn't the same as not eating.

/// One nutrient across the week.
struct NutrientWeek: Identifiable {
    let id: String
    let name: String
    let unit: String
    let icon: String
    let group: NutrientGroup
    let goal: Double
    /// The amount eaten each day, oldest first.
    let amounts: [Double]
    /// Whether anything at all was logged that day.
    let logged: [Bool]

    /// Each day's share of the target, nil on days with nothing logged.
    var shares: [Double?] { zip(amounts, logged).map { $1 && goal > 0 ? $0 / goal : nil } }
    var loggedDays: Int { logged.filter { $0 }.count }
    /// The average amount over the logged days.
    var averageAmount: Double {
        let values = zip(amounts, logged).filter(\.1).map(\.0)
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
    /// The average share of the target over the logged days (uncapped).
    var average: Double { goal > 0 ? averageAmount / goal : 0 }
    var daysMet: Int { shares.compactMap { $0 }.filter { $0 >= 0.9 }.count }
    var daysLow: Int { shares.compactMap { $0 }.filter { $0 < 0.5 }.count }

    enum Trend { case up, down, steady }
    /// The last three logged days against the ones before them; needs four logged days to say anything.
    var trend: Trend {
        let s = shares.compactMap { $0 }
        guard s.count >= 4 else { return .steady }
        let recent = s.suffix(3).reduce(0, +) / 3
        let earlier = s.dropLast(3).reduce(0, +) / Double(s.count - 3)
        if recent - earlier > 0.15 { return .up }
        if earlier - recent > 0.15 { return .down }
        return .steady
    }

    /// The name mid-sentence: "vitamin D", "thiamin (B1)", "omega-3" (letters and numbers that name it stay as they are).
    static func inSentence(_ name: String) -> String {
        name.split(separator: " ").map { word in
            let w = String(word)
            return w.count <= 4 && w.uppercased() == w ? w : w.lowercased()
        }.joined(separator: " ")
    }

    /// As a `NutrientInfo` holding the daily average, so the Data tab's rows can show the week the same way as a day.
    var asAverage: NutrientInfo {
        NutrientInfo(id: id, name: name, unit: unit, icon: icon, group: group, current: averageAmount, goal: goal)
    }
}

/// A food from the person's own log that is rich in a nutrient: what one of their usual portions gives.
struct FoodFix: Identifiable, Hashable {
    let name: String
    /// What one logged portion gave, on average.
    let perServing: Double
    /// That as a share of the daily target.
    let share: Double
    let lastEaten: Date
    var id: String { name }
}

enum FoodFinder {
    /// The foods in `history` that give the most of a nutrient per portion, as eaten: at least a tenth of the
    /// target, best first. Same naming as the Data tab's "where it came from" (first part of the name, capitalised).
    static func fixes(for id: String, goal: Double, in history: [MealEntry], limit: Int = 3) -> [FoodFix] {
        guard goal > 0 else { return [] }
        var groups: [String: (total: Double, count: Int, last: Date)] = [:]
        for meal in history {
            let amount = NutrientInfo.amount(id, in: meal)
            guard amount > 0 else { continue }
            let name = displayName(meal.foodName)
            let old = groups[name] ?? (0, 0, .distantPast)
            groups[name] = (old.total + amount, old.count + 1, max(old.last, meal.date))
        }
        return groups.map { name, g in
            let per = g.total / Double(g.count)
            return FoodFix(name: name, perServing: per, share: per / goal, lastEaten: g.last)
        }
        .filter { $0.share >= 0.1 }
        .sorted { $0.share > $1.share }
        .prefix(limit)
        .map { $0 }
    }

    /// The food's name as it reads in a sentence: the part before any comma, first letter capitalised only.
    static func displayName(_ foodName: String) -> String {
        let first = foodName.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? foodName
        guard let initial = first.first else { return "Food" }
        return initial.uppercased() + first.dropFirst()
    }
}

/// One part of the eating-well score: 0…1, its weight, and what it means in a line.
struct ScorePart: Identifiable {
    let id: String
    let title: String
    let value: Double
    let weight: Double
    let detail: String
}

/// Something worth doing today, worked out from the week.
struct FocusItem: Identifiable {
    enum Tone { case good, watch, low }
    let id: String
    let icon: String
    let tone: Tone
    let title: String
    let detail: String
}

enum AwardTier: Int, Comparable, CaseIterable {
    case none, bronze, silver, gold, diamond
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .none: "Not yet"
        case .bronze: "Bronze"
        case .silver: "Silver"
        case .gold: "Gold"
        case .diamond: "Diamond"
        }
    }

    var next: AwardTier? { AwardTier(rawValue: rawValue + 1) }
}

/// One of the week's awards: its tier, why, and what the next tier would take.
struct Award: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let tier: AwardTier
    let reason: String
    /// "1 more day for gold", nil at diamond.
    let next: String?
}

struct WeekReview {
    /// The days covered, oldest first (start of each day).
    let days: [Date]
    let dayMeals: [[MealEntry]]
    let goals: NutrientGoals
    /// Every nutrient the app tracks, in `buildNutrientList`'s order.
    let nutrients: [NutrientWeek]
    private let byID: [String: NutrientWeek]

    func nutrient(_ id: String) -> NutrientWeek? { byID[id] }
    var loggedDays: Int { dayMeals.filter { !$0.isEmpty }.count }
    var allMeals: [MealEntry] { dayMeals.flatMap { $0 } }
    var isEmpty: Bool { loggedDays == 0 }

    // MARK: Building

    /// The `count` days ending with `end` (inclusive).
    static func make(meals: [MealEntry], goals: NutrientGoals, ending end: Date, count: Int = 7) -> WeekReview {
        let cal = Calendar.current
        let last = cal.startOfDay(for: end)
        let days = (0..<count).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: last) }
        return make(meals: meals, goals: goals, days: days)
    }

    /// The seven days before today: complete days only, so a morning's half-logged today doesn't drag the week down.
    static func lastSevenDays(meals: [MealEntry], goals: NutrientGoals, now: Date = .now) -> WeekReview {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
        return make(meals: meals, goals: goals, ending: yesterday)
    }

    static func make(meals: [MealEntry], goals: NutrientGoals, days: [Date]) -> WeekReview {
        let ranges = days.map { DashboardView.dayRange($0) }
        var buckets = Array(repeating: [MealEntry](), count: days.count)
        if let lower = ranges.first?.lowerBound, let upper = ranges.last?.upperBound {
            for meal in meals where meal.date >= lower && meal.date < upper {
                if let i = ranges.firstIndex(where: { $0.contains(meal.date) }) { buckets[i].append(meal) }
            }
        }
        let lists = buckets.map { buildNutrientList(from: $0, goals: goals) }
        let logged = buckets.map { !$0.isEmpty }
        let template = lists.first ?? buildNutrientList(from: [], goals: goals)
        let nutrients = template.indices.map { i in
            let n = template[i]
            return NutrientWeek(id: n.id, name: n.name, unit: n.unit, icon: n.icon, group: n.group, goal: n.goal,
                                amounts: lists.map { $0[i].current }, logged: logged)
        }
        return WeekReview(days: days, dayMeals: buckets, goals: goals, nutrients: nutrients,
                          byID: Dictionary(uniqueKeysWithValues: nutrients.map { ($0.id, $0) }))
    }

    // MARK: Calories and protein

    /// Logged days within 10% of the calorie target.
    var caloriesOnTargetDays: Int {
        nutrient("cal")?.shares.compactMap { $0 }.filter { abs($0 - 1) <= 0.1 }.count ?? 0
    }
    var proteinMetDays: Int { nutrient("pro")?.daysMet ?? 0 }

    /// The logged day closest to the calorie target.
    var bestDay: (date: Date, share: Double)? {
        guard let cal = nutrient("cal") else { return nil }
        return zip(days, cal.shares).compactMap { d, s in s.map { (d, $0) } }
            .min { abs($0.1 - 1) < abs($1.1 - 1) }
    }

    /// Vitamins and minerals with a real target (K2's 100 mcg is only a reference point).
    var micros: [NutrientWeek] { nutrients.filter { $0.group != .macros && $0.id != "k2" } }

    /// The vitamins and minerals that averaged under 70% of their target, most missed first.
    var missed: [NutrientWeek] {
        guard loggedDays > 0 else { return [] }
        return micros.filter { $0.average < 0.7 }.sorted { $0.average < $1.average }
    }

    // MARK: Eating-well score

    var scoreParts: [ScorePart] {
        let logged = max(loggedDays, 1)
        let cal = nutrient("cal"), pro = nutrient("pro"), fib = nutrient("fib")
        let calValue = (cal?.shares.compactMap { $0 } ?? []).map { max(0, 1 - abs($0 - 1) / 0.35) }
        let micro = micros
        let covered = micro.filter { $0.average >= 0.7 }.count
        return [
            ScorePart(id: "cal", title: "Calories on target",
                      value: calValue.isEmpty ? 0 : calValue.reduce(0, +) / Double(calValue.count), weight: 25,
                      detail: "\(caloriesOnTargetDays) of \(loggedDays) logged days within 10% of \(Int(goals.calories).formatted()) kcal"),
            ScorePart(id: "pro", title: "Protein",
                      value: min(pro?.average ?? 0, 1), weight: 20,
                      detail: "Averaged \(Int((pro?.averageAmount ?? 0).rounded())) g of \(Int(goals.protein)) g a day"),
            ScorePart(id: "micro", title: "Vitamins and minerals",
                      value: micro.isEmpty ? 0 : micro.map { min($0.average, 1) }.reduce(0, +) / Double(micro.count),
                      weight: 25,
                      detail: "\(covered) of \(micro.count) averaged 70% of their target or more"),
            ScorePart(id: "fib", title: "Fiber",
                      value: min(fib?.average ?? 0, 1), weight: 15,
                      detail: "Averaged \(Int((fib?.averageAmount ?? 0).rounded())) g of \(Int(goals.fiber)) g a day"),
            ScorePart(id: "log", title: "Logging",
                      value: Double(loggedDays) / Double(max(days.count, 1)), weight: 15,
                      detail: "\(loggedDays) of \(days.count) days logged" + (logged < 4 ? ", so this is a rough picture" : "")),
        ]
    }

    /// 0–100.
    var score: Int {
        guard loggedDays > 0 else { return 0 }
        return Int(scoreParts.reduce(0) { $0 + $1.value * $1.weight }.rounded())
    }

    var verdict: String {
        if loggedDays < 3 { return "Not enough logged yet" }
        switch score {
        case 80...: return "Eating really well"
        case 65..<80: return "Eating well"
        case 50..<65: return "A mixed week"
        default: return "Room to improve"
        }
    }

    /// The strongest and weakest parts of the score, in a sentence.
    var verdictDetail: String {
        if loggedDays < 3 {
            return "Log meals on a few more days and this turns into a real read of how you're eating."
        }
        let parts = scoreParts.filter { $0.id != "log" }
        guard let best = parts.max(by: { $0.value < $1.value }), let worst = parts.min(by: { $0.value < $1.value }) else {
            return ""
        }
        if worst.value >= 0.85 { return "Every part of your eating was close to target. Keep the same rhythm." }
        return "Strongest: \(best.title.lowercased()). Most room to grow: \(worst.title.lowercased())."
    }

    // MARK: Today's focus

    /// Up to three things worth doing today, most useful first. `history` is the longer log, for food ideas;
    /// `losing`/`gaining` follow the profile's goal weight so calorie advice points the right way.
    func focus(history: [MealEntry], direction: WeightDirection = .maintain) -> [FocusItem] {
        guard loggedDays > 0 else {
            return [FocusItem(id: "start", icon: "fork.knife", tone: .watch, title: "Log your first meal",
                              detail: "Avalon builds your week from what you log: every vitamin, mineral and macro.")]
        }
        var items: [FocusItem] = []

        if let worst = missed.first {
            let fix = FoodFinder.fixes(for: worst.id, goal: worst.goal, in: history, limit: 1).first
            let detail = fix.map { "\($0.name), which you already eat, covers \(Int(($0.share * 100).rounded()))% in one portion." }
                ?? "Low on \(worst.daysLow) of \(worst.loggedDays) days. " + (NutrientExtras.quickSources[worst.id].map { "Try \($0)." } ?? "")
            items.append(FocusItem(id: "micro-\(worst.id)", icon: worst.icon, tone: .low,
                                   title: "Get more \(NutrientWeek.inSentence(worst.name))", detail: detail))
        }

        if let pro = nutrient("pro"), pro.average < 0.85 {
            let gap = max(0, pro.goal - pro.averageAmount)
            items.append(FocusItem(id: "pro", icon: "bolt.fill", tone: .watch, title: "Lift protein a little",
                                   detail: "You averaged \(Int(pro.averageAmount.rounded())) g of \(Int(pro.goal)) g. About \(Int((gap / 3).rounded())) g more at each meal closes the gap."))
        }

        if let cal = nutrient("cal") {
            let avg = cal.average
            let pct = Int((abs(avg - 1) * 100).rounded())
            switch (avg, direction) {
            case (1.1..., .lose):
                items.append(FocusItem(id: "cal", icon: "flame.fill", tone: .watch, title: "Ease calories back",
                                       detail: "You ran \(pct)% over your target on average, which slows progress toward your goal weight."))
            case (1.1..., _):
                items.append(FocusItem(id: "cal", icon: "flame.fill", tone: .watch, title: "Calories ran high",
                                       detail: "You averaged \(pct)% over your \(Int(cal.goal)) kcal target."))
            case (..<0.85, .gain):
                items.append(FocusItem(id: "cal", icon: "flame.fill", tone: .watch, title: "Eat a bit more",
                                       detail: "You averaged \(pct)% under target, which makes gaining harder. A snack between meals helps."))
            case (..<0.85, _):
                items.append(FocusItem(id: "cal", icon: "flame.fill", tone: .watch, title: "Calories ran low",
                                       detail: "You averaged \(pct)% under your \(Int(cal.goal)) kcal target. Very low days make the next ones harder."))
            default:
                items.append(FocusItem(id: "cal", icon: "checkmark.seal.fill", tone: .good, title: "Calories are on track",
                                       detail: "\(caloriesOnTargetDays) of \(loggedDays) days within 10% of target. Same rhythm today."))
            }
        }

        if let fib = nutrient("fib"), fib.average < 0.6 {
            items.append(FocusItem(id: "fib", icon: "leaf.fill", tone: .watch, title: "Add plants",
                                   detail: "Fiber averaged \(Int(fib.averageAmount.rounded())) g of \(Int(fib.goal)) g. Beans, berries, oats or greens add it quickly."))
        }

        // Good news first when it's earned, otherwise what needs attention.
        return Array(items.sorted { rank($0.tone) < rank($1.tone) }.prefix(3))
    }

    private func rank(_ tone: FocusItem.Tone) -> Int {
        switch tone { case .low: 0; case .watch: 1; case .good: 2 }
    }

    // MARK: Awards

    var awards: [Award] {
        let logged = loggedDays
        let microsCovered = micros.isEmpty ? 0 : Double(micros.filter { $0.average >= 0.7 }.count) / Double(micros.count)
        return [
            award("week", "Week overall", "rune", value: Double(score), steps: [40, 60, 75, 90],
                  reason: "Eating-well score of \(score)", unit: { "\(Int($0)) more points" }),
            award("steady", "Consistency", "calendar", value: Double(logged), steps: [3, 5, 6, 7],
                  reason: "Logged \(logged) of \(days.count) days", unit: { "\(Int($0)) more \($0 == 1 ? "day" : "days") logged" }),
            award("target", "On target", "scope", value: Double(caloriesOnTargetDays), steps: [2, 4, 5, 6],
                  reason: "\(caloriesOnTargetDays) days within 10% of your calories",
                  unit: { "\(Int($0)) more \($0 == 1 ? "day" : "days") on target" }),
            award("protein", "Protein", "bolt.fill", value: Double(proteinMetDays), steps: [2, 4, 5, 6],
                  reason: "Hit your protein on \(proteinMetDays) \(proteinMetDays == 1 ? "day" : "days")",
                  unit: { "\(Int($0)) more protein \($0 == 1 ? "day" : "days")" }),
            award("micros", "Micronutrients", "sparkles", value: microsCovered * 100, steps: [40, 60, 75, 90],
                  reason: "\(Int((microsCovered * 100).rounded()))% of vitamins and minerals averaged 70%+",
                  unit: { "\(Int($0.rounded()))% more of them covered" }),
        ]
    }

    private func award(_ id: String, _ title: String, _ icon: String, value: Double, steps: [Double], reason: String,
                       unit: (Double) -> String) -> Award {
        let reached = steps.lastIndex { value >= $0 }
        let tier = AwardTier(rawValue: (reached ?? -1) + 1) ?? .none
        let next: String? = tier.next.flatMap { nextTier in
            guard nextTier.rawValue - 1 < steps.count else { return nil }
            return "\(unit(steps[nextTier.rawValue - 1] - value)) for \(nextTier.title.lowercased())"
        }
        return Award(id: id, title: title, icon: icon, tier: tier, reason: reason, next: next)
    }

    /// The best tier across the awards (the trophy that leads).
    var topTier: AwardTier { awards.map(\.tier).max() ?? .none }
}

/// Which way the profile's goal weight points.
enum WeightDirection {
    case lose, maintain, gain

    init(profile: UserProfile?) {
        guard let p = profile else { self = .maintain; return }
        let gap = p.goalWeightKg - p.weightKg
        self = gap < -1 ? .lose : gap > 1 ? .gain : .maintain
    }
}

// MARK: - Weeks for awards

enum AwardWeeks {
    /// The calendar week before this one (Monday or Sunday start, as the phone is set).
    static func lastWeek(now: Date = .now) -> [Date] {
        let cal = Calendar.current
        let thisStart = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        let start = cal.date(byAdding: .day, value: -7, to: thisStart) ?? thisStart
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// This calendar week up to and including today.
    static func thisWeek(now: Date = .now) -> [Date] {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        let today = cal.startOfDay(for: now)
        let count = (cal.dateComponents([.day], from: start, to: today).day ?? 0) + 1
        return (0..<max(1, count)).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// "Dec 8 – 14".
    static func label(_ days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        let cal = Calendar.current
        let start = first.formatted(.dateTime.month(.abbreviated).day())
        let end = cal.isDate(first, equalTo: last, toGranularity: .month)
            ? last.formatted(.dateTime.day()) : last.formatted(.dateTime.month(.abbreviated).day())
        return "\(start) – \(end)"
    }
}
