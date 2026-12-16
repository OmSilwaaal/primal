import SwiftUI

// MARK: - What the brief says

/// Everything the brief shows, worked out once when it opens.
struct BriefModel {
    let name: String
    let greeting: String
    /// Yesterday in a sentence.
    let headline: String
    /// The seven full days before today.
    let week: WeekReview
    let focus: [FocusItem]
    /// Days in a row with something logged.
    let streak: Int
    /// For each missed nutrient, the best food the person already eats for it.
    let fixes: [String: FoodFix]
    /// Last calendar week (the awards) and this week so far (what the next tier would take).
    let lastWeek: WeekReview
    let thisWeek: WeekReview
    /// Where the targets come from, in a line.
    let targetsNote: String

    static func make(meals: [MealEntry], goals: NutrientGoals, profile: UserProfile?, now: Date = .now) -> BriefModel {
        let cal = Calendar.current
        let week = WeekReview.lastSevenDays(meals: meals, goals: goals, now: now)

        let hour = cal.component(.hour, from: now)
        let greeting = hour < 5 ? "Good evening" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"

        // Yesterday, in numbers that mean something.
        let yesterday = cal.date(byAdding: .day, value: -1, to: now) ?? now
        let yRange = DashboardView.dayRange(yesterday)
        let yMeals = meals.filter { yRange.contains($0.date) }
        let headline: String
        if yMeals.isEmpty {
            headline = "Nothing was logged yesterday, so today's a fresh start."
        } else {
            let kcal = yMeals.totalCalories, pro = yMeals.totalProtein
            let pct = Int((kcal / max(goals.calories, 1) * 100).rounded())
            let protein = pro >= goals.protein * 0.9 ? "and hit your protein" : "with \(Int(pro.rounded())) g of your \(Int(goals.protein)) g protein"
            headline = "Yesterday you ate \(kcal.formatted(.number.precision(.fractionLength(0)))) kcal, \(pct)% of your target, \(protein)."
        }

        // The streak: back from today (or yesterday, if today has nothing yet).
        var streak = 0
        var day = cal.startOfDay(for: now)
        if !meals.contains(where: { DashboardView.dayRange(day).contains($0.date) }) {
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        }
        while meals.contains(where: { DashboardView.dayRange(day).contains($0.date) }) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }

        var fixes: [String: FoodFix] = [:]
        for n in week.missed.prefix(4) {
            if let fix = FoodFinder.fixes(for: n.id, goal: n.goal, in: meals, limit: 1).first { fixes[n.id] = fix }
        }

        let activity = (profile?.activityLevel ?? "moderate").activityDisplayName.components(separatedBy: " (").first?.lowercased() ?? "moderate"
        let targetsNote = "Your \(Int(goals.calories).formatted()) kcal and \(Int(goals.protein)) g protein targets come from your height, weight, age and \(activity) activity. Change them in Profile."

        return BriefModel(
            name: profile?.name.components(separatedBy: " ").first ?? "",
            greeting: greeting,
            headline: headline,
            week: week,
            focus: week.focus(history: meals, direction: WeightDirection(profile: profile)),
            streak: streak,
            fixes: fixes,
            lastWeek: WeekReview.make(meals: meals, goals: goals, days: AwardWeeks.lastWeek(now: now)),
            thisWeek: WeekReview.make(meals: meals, goals: goals, days: AwardWeeks.thisWeek(now: now)),
            targetsNote: targetsNote)
    }
}

// MARK: - Shared pieces

private enum BriefStyle {
    static let panel = RoundedRectangle(cornerRadius: 22, style: .continuous)

    static func label(_ text: String) -> some View {
        Text(text).font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase).foregroundColor(Mono.label)
    }
}

private extension View {
    /// The brief's panels: the Data sheet's rows, a touch lighter, on the photo.
    func briefPanel(tint: Color? = nil) -> some View {
        self
            .background { BriefStyle.panel.fill((tint ?? .white).opacity(tint == nil ? 0.06 : 0.12)) }
            .overlay { BriefStyle.panel.strokeBorder((tint ?? .white).opacity(tint == nil ? 0.1 : 0.35), lineWidth: 1) }
    }
}

extension FocusItem.Tone {
    var color: Color {
        switch self {
        case .good: .ncMoss
        case .watch: .ncOrange
        case .low: .ncEmber
        }
    }
}

/// A part's 0…1 as a colour: Moss when it's there, sand on the way, Ember when it's well short.
private func partColor(_ v: Double) -> Color { v >= 0.85 ? .ncMoss : v >= 0.55 ? .ncOrange : .ncEmber }

private struct Bar: View {
    let value: Double
    let color: Color
    var height: CGFloat = 6
    var drawn = true

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule().fill(color).frame(width: geo.size.width * min(max(value, 0), 1) * (drawn ? 1 : 0))
            }
        }
        .frame(height: height)
    }
}

// MARK: - 1. Today

struct TodayPage: View {
    let model: BriefModel
    let shown: Bool
    /// Opens the awards page.
    let showAwards: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.greeting),").font(.ui(size: 20, weight: .medium)).foregroundColor(Mono.label)
                Text(model.name.isEmpty ? "welcome back." : "\(model.name).")
                    .font(.display(46)).foregroundColor(Mono.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
            }
            .briefRise(shown, order: 1)

            Text(model.headline).font(.ui(size: 17)).foregroundColor(.white.opacity(0.88))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .briefRise(shown, order: 2)

            VStack(alignment: .leading, spacing: 10) {
                BriefStyle.label("Today's focus")
                ForEach(model.focus) { item in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: item.icon).font(.ui(size: 16, weight: .semibold))
                            .foregroundColor(item.tone.color)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(item.tone.color.opacity(0.16)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                            Text(item.detail).font(.ui(size: 14)).foregroundColor(.white.opacity(0.75))
                                .lineSpacing(1.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .briefPanel()
                    .accessibilityElement(children: .combine)
                }
            }
            .briefRise(shown, order: 3)

            Spacer(minLength: 0)

            awardsTeaser.briefRise(shown, order: 4)

            HStack(spacing: 10) {
                stat("\(model.streak)", "day streak")
                stat("\(model.week.loggedDays)/\(model.week.days.count)", "days logged")
                stat(model.week.isEmpty ? "—" : "\(model.week.score)", "week score")
            }
            .briefRise(shown, order: 4)
        }
        .padding(.horizontal, Bento.margin)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    /// Last week's best award as a coin, and a way through to the trophy.
    private var awardsTeaser: some View {
        let best = model.lastWeek.awards.max { a, b in a.tier < b.tier || (a.tier == b.tier && b.id == "week") }
        let tier = best?.tier ?? .none
        return Button(action: showAwards) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [tier.colors.light, tier.colors.dark],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1).padding(3)
                    AlgizMark().fill(Color.black.opacity(0.7)).frame(width: 13, height: 17)
                }
                .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tier == .none ? "Last week's awards" : "You earned \(tier.title.lowercased()) last week")
                        .font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    Text(best.map { tier == .none ? "See what each award takes" : "\($0.title) · see your trophy" } ?? "")
                        .font(.ui(size: 13)).foregroundColor(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.5))
            }
            .padding(14)
            .briefPanel(tint: tier == .none ? nil : tier.colors.light)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows last week's awards")
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.ui(size: 24, weight: .bold)).foregroundColor(Mono.text).monospacedDigit()
            Text(label).font(.mono(10, .semibold)).tracking(0.6).textCase(.uppercase).foregroundColor(Mono.label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .briefPanel()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 2. The week, explained

struct WeekPage: View {
    let model: BriefModel
    let shown: Bool
    @State private var drawn = false

    private var week: WeekReview { model.week }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BriefStyle.label("Your week · \(AwardWeeks.label(week.days))")
                .briefRise(shown, order: 1)

            HStack(alignment: .center, spacing: 16) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    DotMatrixText(text: week.isEmpty ? "—" : "\(week.score)", pitch: 6)
                    Text("/ 100").font(.mono(12, .semibold)).foregroundColor(Mono.label)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(week.verdict).font(.ui(size: 20, weight: .bold)).foregroundColor(Mono.text)
                    Text(week.verdictDetail).font(.ui(size: 14)).foregroundColor(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Eating-well score \(week.score) out of 100. \(week.verdict). \(week.verdictDetail)")
            .briefRise(shown, order: 2)

            VStack(alignment: .leading, spacing: 12) {
                Text("What's behind it").font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                ForEach(week.scoreParts) { part in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(part.title).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                            Spacer()
                            Text("\(Int((part.value * 100).rounded()))%").font(.ui(size: 15, weight: .semibold))
                                .foregroundColor(Mono.text).monospacedDigit()
                        }
                        Bar(value: part.value, color: partColor(part.value), height: 5, drawn: drawn)
                        Text(part.detail).font(.ui(size: 12)).foregroundColor(.white.opacity(0.65))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
            .briefPanel()
            .briefRise(shown, order: 3)

            if let cal = week.nutrient("cal"), cal.loggedDays > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Calories against your target").font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                    WeekBars(shares: cal.shares, days: week.days, ceiling: 1.4, barWidth: 14, color: WeekBars.closeness)
                        .frame(height: 84)
                }
                .padding(16)
                .briefPanel()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Calories: \(week.caloriesOnTargetDays) of \(week.loggedDays) days within 10 percent of target")
                .briefRise(shown, order: 4)
            }

            Text(model.targetsNote).font(.ui(size: 12)).foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
                .briefRise(shown, order: 5)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Bento.margin)
        .padding(.top, 14)
        .onChange(of: shown, initial: true) { _, on in
            guard on, !drawn else { return }
            withAnimation(Motion.draw.delay(0.3)) { drawn = true }
        }
    }
}

// MARK: - 3. Missed this week

struct MissedPage: View {
    let model: BriefModel
    let shown: Bool

    var body: some View {
        let missed = Array(model.week.missed.prefix(4))
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                BriefStyle.label("Missed this week")
                Text(model.week.isEmpty ? "Nothing to read yet"
                     : missed.isEmpty ? "Nothing missed"
                     : "\(model.week.missed.count) ran low")
                    .font(.display(32)).foregroundColor(Mono.text)
                    .accessibilityAddTraits(.isHeader)
                Text(model.week.isEmpty
                     ? "Log a few days of meals and Avalon will show which vitamins and minerals you're short on."
                     : missed.isEmpty
                     ? "Every vitamin and mineral averaged 70% of its target or more over the last 7 days."
                     : "Vitamins and minerals that averaged under 70% of your target over the last 7 days, and the easiest fix for each.")
                    .font(.ui(size: 15)).foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .briefRise(shown, order: 1)

            ForEach(Array(missed.enumerated()), id: \.element.id) { i, n in
                card(n).briefRise(shown, order: 2 + i)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Bento.margin)
        .padding(.top, 14)
    }

    private func card(_ n: NutrientWeek) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(n.name).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                Spacer(minLength: 8)
                WeekDots(shares: n.shares)
                Text("\(Int((n.average * 100).rounded()))%").font(.ui(size: 17, weight: .bold))
                    .foregroundColor(.ncEmber).monospacedDigit()
                    .frame(minWidth: 44, alignment: .trailing)
            }
            if let short = NutrientGuide.facts(for: n.id)?.short {
                Text(short).font(.ui(size: 13)).foregroundColor(.white.opacity(0.65))
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.turn.down.right").font(.ui(size: 12, weight: .semibold))
                    .foregroundColor(.vitalisLime).padding(.top, 2)
                Group {
                    if let fix = model.fixes[n.id] {
                        Text("\(fix.name), which you already eat: \(Int((fix.share * 100).rounded()))% in one portion")
                    } else if let quick = NutrientExtras.quickSources[n.id] {
                        Text("Try \(quick)")
                    }
                }
                .font(.ui(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .briefPanel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(n.name): averaged \(Int((n.average * 100).rounded())) percent, low \(n.daysLow) of \(n.loggedDays) days")
    }
}

// MARK: - 4. Awards

extension AwardTier {
    /// The tier's metal, for the 2D coins: a light and a dark stop.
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

struct AwardsPage: View {
    let model: BriefModel
    let shown: Bool
    /// On screen: the trophy renders and follows the phone only then.
    let active: Bool
    /// Opens on the best award (the one Today's teaser names); the week overall if there's a tie.
    @State private var selected: String
    @State private var scene: TrophyScene?
    /// Demo only: the tier being previewed on the selected award (nil shows the tier it earned).
    @State private var preview: AwardTier?

    init(model: BriefModel, shown: Bool, active: Bool) {
        self.model = model
        self.shown = shown
        self.active = active
        let awards = model.lastWeek.awards
        let best = awards.max { a, b in a.tier < b.tier || (a.tier == b.tier && b.id == "week") }
        _selected = State(initialValue: best?.id ?? "week")
    }

    private var awards: [Award] { model.lastWeek.awards }
    private var award: Award { awards.first { $0.id == selected } ?? awards[0] }

    var body: some View {
        let award = award
        let tier = preview ?? award.tier
        let thisWeek = model.thisWeek.awards.first { $0.id == award.id }
        VStack(spacing: 10) {
            BriefStyle.label("Last week's awards · \(AwardWeeks.label(model.lastWeek.days))")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Bento.margin)
                .briefRise(shown, order: 1)

            ZStack {
                if let scene {
                    TrophyView(scene: scene, tier: shownTier(tier), active: active)
                        .transition(.opacity)
                }
            }
                .frame(maxWidth: .infinity)
                .frame(height: Self.demo ? 270 : 300)
                .briefRise(shown, order: 2)
                .accessibilityElement()
                .accessibilityLabel("\(tier.title) trophy")

            VStack(spacing: 6) {
                Text(tier.title)
                    .font(.mono(13, .semibold)).tracking(3.2).textCase(.uppercase)
                    .foregroundStyle(LinearGradient(colors: [tier.colors.light, tier.colors.dark],
                                                    startPoint: .top, endPoint: .bottom))
                Text(award.title).font(.display(28)).foregroundColor(Mono.text)
                Text(preview == nil ? award.reason : "Preview: \(award.title) at \(tier.title.lowercased()).")
                    .font(.ui(size: 15)).foregroundColor(.white.opacity(0.78))
            }
            .multilineTextAlignment(.center)
            .contentTransition(.opacity)
            .animation(Motion.small, value: award.id)
            .animation(Motion.small, value: tier)
            .accessibilityElement(children: .combine)
            .briefRise(shown, order: 3)

            HStack(spacing: 8) {
                ForEach(awards) { a in coin(a) }
            }
            .padding(.horizontal, Bento.margin)
            .padding(.top, 6)
            .briefRise(shown, order: 4)

            if Self.demo {
                tierPreview(earned: award.tier, showing: tier)
                    .padding(.horizontal, Bento.margin)
                    .briefRise(shown, order: 5)
            }

            if let thisWeek, !Self.demo || preview == nil {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.forward").font(.ui(size: 12, weight: .bold)).foregroundColor(.vitalisLime)
                    Text(thisWeek.next.map { "This week so far: \($0)." } ?? "This week so far: already at diamond.")
                        .font(.ui(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.88))
                        .contentTransition(.opacity)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .briefPanel()
                .animation(Motion.small, value: award.id)
                .briefRise(shown, order: 5)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 14)
        // The trophy is built in the background once the brief's entrance has settled, long before it's swiped to.
        .task(id: shown) {
            guard shown, scene == nil else { return }
            try? await Task.sleep(for: .milliseconds(900))
            let built = await TrophyScene.load()
            withAnimation(Motion.small) { scene = built }
        }
    }

    /// The trophy's tier; in debug builds `-briefTier bronze|silver|gold|diamond|none` shows that one, for screenshots.
    private func shownTier(_ tier: AwardTier) -> AwardTier {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-briefTier"), i + 1 < args.count,
           let forced = AwardTier.allCases.first(where: { "\($0)" == args[i + 1] }) { return forced }
        #endif
        return tier
    }

    /// Demo builds let every award be looked at in every tier.
    private static var demo: Bool { DailyBriefGate.showsEveryLaunch }

    /// Demo only: a row of tiers to try on the selected award; the one it earned is marked with a dot.
    private func tierPreview(earned: AwardTier, showing: AwardTier) -> some View {
        VStack(spacing: 8) {
            Text("Demo · preview every tier")
                .font(.mono(10, .semibold)).tracking(0.8).textCase(.uppercase)
                .foregroundColor(Mono.label)
            HStack(spacing: 6) {
                ForEach(AwardTier.allCases, id: \.self) { t in
                    let on = t == showing
                    Button {
                        guard !on else { return }
                        Haptics.selection()
                        withAnimation(Motion.small) { preview = t == earned ? nil : t }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(LinearGradient(colors: [t.colors.light, t.colors.dark],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 9, height: 9)
                            Text(t == .none ? "None" : t.title)
                                .font(.ui(size: 12, weight: .semibold))
                                .foregroundColor(on ? Mono.text : Mono.label)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(on ? 0.14 : 0.05)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0.3 : 0.08), lineWidth: 1))
                        .overlay(alignment: .top) {
                            if t == earned { Circle().fill(Color.vitalisLime).frame(width: 4, height: 4).offset(y: -2) }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview \(t.title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    /// One award as a small metal coin in its tier, its name under it.
    private func coin(_ a: Award) -> some View {
        let on = a.id == selected
        let tier = on ? (preview ?? a.tier) : a.tier
        return Button {
            guard !on else { return }
            Haptics.selection()
            withAnimation(Motion.small) { selected = a.id; preview = nil }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [tier.colors.light, tier.colors.dark],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1).padding(3)
                    if a.icon == "rune" {
                        AlgizMark().fill(Color.black.opacity(0.7)).frame(width: 14, height: 18)
                    } else {
                        Image(systemName: a.icon).font(.ui(size: 15, weight: .bold)).foregroundColor(.black.opacity(0.7))
                    }
                }
                .frame(width: 46, height: 46)
                .opacity(tier == .none ? 0.55 : 1)
                .scaleEffect(on ? 1.08 : 1)
                .shadow(color: tier.colors.light.opacity(on ? 0.55 : 0), radius: 10)
                Text(a.title).font(.mono(9, .semibold)).tracking(0.4).textCase(.uppercase)
                    .foregroundColor(on ? Mono.text : Mono.label)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if on { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(a.title), \(a.tier.title)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
