import SwiftUI

// MARK: - What the brief says

/// The brief's three pages, worked out once when it opens: the week's score and what's going well, what ran short,
/// and one thing for today. Each is a short title and a line or two under it.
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
    let pages: [Page]

    static func make(meals: [MealEntry], goals: NutrientGoals, profile: UserProfile?, now: Date = .now) -> BriefModel {
        let week = WeekReview.lastSevenDays(meals: meals, goals: goals, now: now)
        let tier = week.awards.first { $0.id == "week" }?.tier ?? .none
        return BriefModel(week: week, tier: tier, pages: [
            scorePage(week, tier: tier),
            shortPage(week, meals: meals),
            todayPage(week, meals: meals, profile: profile),
        ])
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

    // MARK: 2. What ran short

    private static func shortPage(_ week: WeekReview, meals: [MealEntry]) -> Page {
        guard !week.isEmpty else {
            return Page(eyebrow: nil, title: "Nothing to read yet",
                        body: "Log a few days of meals and this shows what you're short on.")
        }
        if let worst = week.missed.first {
            let fix = FoodFinder.fixes(for: worst.id, goal: worst.goal, in: meals, limit: 1).first
            var body = fix.map { "\($0.name), which you already eat, covers \(Int(($0.share * 100).rounded()))% in one portion." }
                ?? NutrientExtras.quickSources[worst.id].map { "Try \($0)." }
                ?? "It averaged \(Int((worst.average * 100).rounded()))% of your target."
            let others = week.missed.dropFirst().prefix(2).map { NutrientWeek.inSentence($0.name) }
            if !others.isEmpty {
                let more = week.missed.count - 1 - others.count
                body += " Also low: " + others.joined(separator: " and ") + (more > 0 ? " and \(more) more." : ".")
            }
            return Page(eyebrow: nil, title: "Low on \(NutrientWeek.inSentence(worst.name))", body: body)
        }
        // No vitamin or mineral ran low: the weakest part of the score instead, if it's short.
        if let weakest = week.scoreParts.filter({ $0.id != "log" }).min(by: { $0.value < $1.value }), weakest.value < 0.85 {
            let title: String
            switch weakest.id {
            case "cal": title = "Calories were off target"
            case "pro": title = "Protein ran short"
            case "fib": title = "Fiber ran short"
            default: title = "\(weakest.title) ran short"
            }
            return Page(eyebrow: nil, title: title, body: weakest.detail + ".")
        }
        return Page(eyebrow: nil, title: "Nothing ran low",
                    body: "Every vitamin and mineral averaged at least 70% of its target this week.")
    }

    // MARK: 3. One thing for today

    private static func todayPage(_ week: WeekReview, meals: [MealEntry], profile: UserProfile?) -> Page {
        // The second page already covers the vitamin or mineral that ran lowest.
        let focus = week.focus(history: meals, direction: WeightDirection(profile: profile))
        if let item = focus.first(where: { !$0.id.hasPrefix("micro-") }) {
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
