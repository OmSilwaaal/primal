import SwiftUI

// MARK: - What the brief says

/// The brief's three pages, worked out once when it opens: the week's score and what's going well,
/// yesterday's goals (hit or not), and one thing for today. Each is a short title and a line or two under it.
struct BriefModel {
    struct Page {
        /// A small line over the title (the trophy's tier), or nil.
        let eyebrow: String?
        let title: String
        let body: String
    }

    /// The seven full days before today.
    let week: WeekReview
    /// The one trophy: the week's eating-well score, in tiers.
    let tier: AwardTier
    var pages: [Page]
    /// Yesterday's goals, each hit or not (the second page).
    var goalResults: [GoalResult] {
        didSet { pages[1] = Self.goalsPage(goalResults) }
    }
    /// One small fact per page, under its text: a different one on each page, drawn fresh each time the brief opens.
    let facts: [String]

    static func make(meals: [MealEntry], goals: NutrientGoals, profile: UserProfile?, results: [GoalResult],
                     now: Date = .now) -> BriefModel {
        let week = WeekReview.lastSevenDays(meals: meals, goals: goals, now: now)
        let tier = week.awards.first { $0.id == "week" }?.tier ?? .none
        let pages = [
            scorePage(week, tier: tier),
            goalsPage(results),
            todayPage(week, meals: meals, profile: profile),
        ]
        return BriefModel(week: week, tier: tier, pages: pages, goalResults: results, facts: HealthFacts.draw(pages.count))
    }

    // MARK: 1. The score and what's going well

    private static func scorePage(_ week: WeekReview, tier: AwardTier) -> Page {
        guard !week.isEmpty else {
            return Page(eyebrow: nil, title: "No score yet",
                        body: "Log your meals and your trophy fills in as the week goes.")
        }
        let eyebrow = tier == .none ? "Last 7 days" : "\(tier.title) week"
        let title = "You scored \(week.score)"
        if week.loggedDays < 3 {
            return Page(eyebrow: eyebrow, title: title, body: week.verdictDetail)
        }
        let good = week.scoreParts
            .filter { $0.value >= 0.75 }
            .sorted { $0.value > $1.value }
            .prefix(2)
            .map { praise($0, week) }
        let body = good.isEmpty
            ? "Every meal you log sharpens this. A steady day today lifts the whole week."
            : "Going well: " + good.joined(separator: ", and ") + "."
        return Page(eyebrow: eyebrow, title: title, body: body)
    }

    private static func praise(_ part: ScorePart, _ week: WeekReview) -> String {
        switch part.id {
        case "cal":
            return "calories on target \(week.caloriesOnTargetDays) of \(week.loggedDays) days"
        case "pro":
            let pro = week.nutrient("pro")
            return "protein at \(Int((pro?.averageAmount ?? 0).rounded())) g of \(Int(pro?.goal ?? 0)) g a day"
        case "micro":
            let covered = week.micros.filter { $0.average >= 0.7 }.count
            return "\(covered) of \(week.micros.count) vitamins and minerals covered"
        case "fib":
            let fib = week.nutrient("fib")
            return "fiber at \(Int((fib?.averageAmount ?? 0).rounded())) g of \(Int(fib?.goal ?? 0)) g a day"
        default:
            return "logged \(week.loggedDays) of \(week.days.count) days"
        }
    }

    // MARK: 2. Yesterday's goals

    /// One of yesterday's goals: hit, or not. No part marks.
    struct GoalResult: Identifiable, Equatable {
        let id: UUID
        let title: String
        let icon: String
        let hit: Bool
    }

    /// The goals that counted yesterday, in the order they were made. A "3 days a week" goal only counts on a day it
    /// was done, so it's never called a miss. With no goals set, the everyday targets stand in.
    static func results(goals: [Goal], targets: NutrientGoals, log: GoalLog, now: Date = .now) -> [GoalResult] {
        let cal = Calendar.current
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) else { return [] }
        let own = goals.sorted { $0.created < $1.created }
        let all = own.isEmpty ? everyday(targets, from: yesterday) : own
        return all.filter { $0.isDue(on: yesterday) }.compactMap { goal in
            let hit = log.isDone(goal, on: yesterday)
            return hit || !goal.isFlexible ? GoalResult(id: goal.id, title: goal.title, icon: goal.icon, hit: hit) : nil
        }
    }

    private static func everyday(_ t: NutrientGoals, from day: Date) -> [Goal] {
        [Goal(title: "Calories", icon: "flame", start: day, metric: GoalMetric.calories, target: t.calories),
         Goal(title: "Protein", icon: "bolt", start: day, metric: "pro", target: t.protein),
         Goal(title: "Fiber", icon: "leaf", start: day, metric: "fib", target: t.fiber),
         Goal(title: "Water", icon: "drop", start: day, metric: GoalMetric.water, target: WaterSheet.goalMl / 1000)]
    }

    static func goalsPage(_ results: [GoalResult]) -> Page {
        let hit = results.filter(\.hit).count
        guard !results.isEmpty else {
            return Page(eyebrow: nil, title: "No goals yesterday", body: "Nothing was due. Today's goals are on Home.")
        }
        if hit == results.count {
            return Page(eyebrow: nil, title: hit == 1 ? "You hit your goal" : hit == 2 ? "You hit both goals" : "You hit all \(hit) goals", body: "A full day yesterday. Same again today.")
        }
        if hit == 0 {
            return Page(eyebrow: nil, title: results.count == 1 ? "You didn't hit your goal" : "You didn't hit your goals", body: "That was yesterday. Today starts fresh.")
        }
        return Page(eyebrow: nil, title: "You hit \(hit) of \(results.count) goals", body: "That was yesterday. Today starts fresh.")
    }

    // MARK: 3. One thing for today

    private static func todayPage(_ week: WeekReview, meals: [MealEntry], profile: UserProfile?) -> Page {
        // First of all the vitamin or mineral that ran lowest, if one did.
        if let item = week.focus(history: meals, direction: WeightDirection(profile: profile)).first {
            return Page(eyebrow: nil, title: item.title, body: item.detail)
        }
        let goals = week.goals
        return Page(eyebrow: nil, title: "Keep the rhythm",
                    body: "Aim for \(Int(goals.calories).formatted()) kcal and \(Int(goals.protein)) g of protein today.")
    }
}

// MARK: - The score, part by part (the third page's graphic)

/// "What's behind it": each part of the eating-well score as a bar, drawn in when it comes on screen.
struct BriefScoreCard: View {
    let week: WeekReview
    let drawn: Bool

    var body: some View {
        // The details drop out on a short screen rather than the card overflowing.
        ViewThatFits(in: .vertical) {
            card(details: true)
            card(details: false)
        }
    }

    private func card(details: Bool) -> some View {
        VStack(alignment: .leading, spacing: details ? 12 : 16) {
            Text("What's behind it").font(.ui(size: 15, weight: .semibold)).foregroundColor(.white.opacity(0.7))
            ForEach(week.scoreParts) { part in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(part.title).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                        Spacer()
                        Text("\(Int((part.value * 100).rounded()))%").font(.ui(size: 16, weight: .semibold))
                            .foregroundColor(Mono.text).monospacedDigit()
                    }
                    Bar(value: part.value, color: partColor(part.value), drawn: drawn)
                    if details {
                        Text(part.detail).font(.ui(size: 12)).foregroundColor(.white.opacity(0.55))
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(part.title), \(Int((part.value * 100).rounded())) percent. \(part.detail)")
            }
        }
        .padding(18)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.white.opacity(0.06)) }
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1) }
    }
}

// MARK: - Yesterday's goals (the second page's graphic)

/// Yesterday's goals, one to a row, each simply hit or not.
struct BriefGoalsCard: View {
    let results: [BriefModel.GoalResult]

    /// As many rows as the space takes; the rest are counted underneath.
    private static let most = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Yesterday's goals").font(.ui(size: 15, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                .padding(.bottom, 6)
            if results.isEmpty {
                Text("None were due.").font(.ui(size: 16)).foregroundColor(.white.opacity(0.62)).padding(.vertical, 10)
            }
            ForEach(results.prefix(Self.most)) { row($0) }
            if results.count > Self.most {
                Text("and \(results.count - Self.most) more").font(.ui(size: 13)).foregroundColor(.white.opacity(0.62))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.white.opacity(0.06)) }
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1) }
    }

    private func row(_ r: BriefModel.GoalResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: r.icon).font(.system(size: 16, weight: .light))
                .foregroundColor(Mono.text).frame(width: 24)
            Text(r.title).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            Text(r.hit ? "Hit" : "Didn't hit").font(.ui(size: 15, weight: .semibold))
                .foregroundColor(r.hit ? .ncMoss : .white.opacity(0.62))
            Image(systemName: r.hit ? "checkmark" : "xmark").font(.system(size: 13, weight: .semibold))
                .foregroundColor(r.hit ? .ncMoss : .white.opacity(0.62)).frame(width: 16)
        }
        .frame(height: 42)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(r.title), \(r.hit ? "hit" : "didn't hit")")
    }
}

/// A part's 0…1 as a colour: Moss when it's there, sand on the way, Ember when it's well short.
private func partColor(_ v: Double) -> Color { v >= 0.85 ? .ncMoss : v >= 0.55 ? .ncOrange : .ncEmber }

private struct Bar: View {
    let value: Double
    let color: Color
    var drawn = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(color).frame(width: geo.size.width * min(max(value, 0), 1) * (drawn ? 1 : 0))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Tier colours

extension AwardTier {
    /// The tier's metal in 2D (the eyebrow, the background's light): a light and a dark stop.
    var colors: (light: Color, dark: Color) {
        switch self {
        case .none: (Color(hex: "#6B6E73"), Color(hex: "#2E3033"))
        case .bronze: (Color(hex: "#F0B48A"), Color(hex: "#8A4F2A"))
        case .silver: (Color(hex: "#F4F6F9"), Color(hex: "#8E949C"))
        case .gold: (Color(hex: "#FFE29A"), Color(hex: "#B8862B"))
        case .diamond: (Color(hex: "#E9FBFF"), Color(hex: "#6FC3E6"))
        }
    }
}


// MARK: - Fun facts

/// One-line facts about what eating well does for you, one under each page's text. Kept to claims backed by major
/// reviews or health bodies (WHO, NIH, The Lancet), worded so they don't overstate, and short enough for one line.
enum HealthFacts {
    static let all: [String] = [
        "Eating well young could add up to a decade of life.",
        "Oily fish is packed with heart-friendly omega-3s.",
        "Vitamin D helps you absorb calcium for strong bones.",
        "Your body stores little vitamin C, so top it up daily.",
        "Potassium helps counter salt's effect on blood pressure.",
        "Magnesium powers over 300 reactions in your body.",
        "About 20% of your water comes from food.",
        "Your brain burns about 20% of your energy.",
        "Protein keeps you fuller than carbs or fat.",
        "Zinc helps wounds heal and keeps immunity strong.",
        "Folate helps your body build new cells.",
        "Vitamin A helps your eyes see in the dark.",
        "Too little sleep makes you hungrier.",
        "Yogurt and kefir can diversify your gut bacteria.",
        "Iodine keeps your thyroid and metabolism running.",
        "Strong muscles help keep blood sugar steady.",
        "Low iron is the world's most common nutrient gap.",
        "Swapping soda for water is linked to less diabetes.",
        "Calcium helps your muscles move and nerves fire.",
        "B12 keeps your nerves and blood cells healthy.",
        "Healthy eating lowers your risk of type 2 diabetes.",
        "Eating well is linked to a lower risk of some cancers.",
        "Liver is the richest food source of vitamin A.",
        "Heme iron from red meat is absorbed far more easily.",
        "Oysters carry more zinc than any other food.",
        "Egg yolks are packed with choline for your brain.",
        "Milk and cheese are rich in bone-building calcium.",
        "Meat gives you all nine essential amino acids.",
        "Oily fish is one of the few foods with vitamin D.",
        "Vitamin B12 is found naturally only in animal foods.",
        "Aged cheese and egg yolks carry vitamin K2.",
        "Butter and cream help you absorb vitamins A, D and K.",
    ]

    /// `count` different facts, in random order.
    static func draw(_ count: Int) -> [String] {
        let safe = FoodSafety.isCareful ? all.filter { !$0.hasPrefix("Liver") && !$0.hasPrefix("Oysters") } : all
        return Array(safe.shuffled().prefix(count))
    }
}
