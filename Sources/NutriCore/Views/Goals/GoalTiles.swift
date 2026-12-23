import SwiftUI
import SwiftData

/// Home's goals tile: a ring for each of the day's goals and how many are done. Loads its own rows, so a goal changing
/// redraws this tile and not the page.
struct HomeGoalsTile: View {
    let day: Date
    let daylight: [Date: Double]
    @Query(sort: \Goal.created) private var goals: [Goal]
    @Query private var meals: [MealEntry]
    @Query private var hydrations: [DailyHydration]
    @Query private var suns: [SunSession]

    init(day: Date, daylight: [Date: Double]) {
        self.day = day
        self.daylight = daylight
        // The whole week, for "3 days a week" goals.
        let cal = Calendar.current
        let week = cal.dateInterval(of: .weekOfYear, for: day)
        let from = week?.start ?? cal.startOfDay(for: day), to = week?.end ?? .distantFuture
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= from && $0.date < to })
        _hydrations = Query(filter: #Predicate<DailyHydration> { $0.date >= from && $0.date < to })
        _suns = Query(filter: #Predicate<SunSession> { $0.start >= from && $0.start < to })
    }

    private static let shown = 5

    var body: some View {
        let log = GoalLog(meals: meals, hydrations: hydrations, sun: suns, daylight: daylight)
        let all = goals.filter { $0.isDue(on: day) }.map { (goal: $0, progress: log.progress($0, on: day)) }
        // Always in the same order, so finishing one never moves the rest. With more than fit, what's still to do
        // gets the room.
        let kept = Set((all.filter { $0.progress < 1 } + all.filter { $0.progress >= 1 }).prefix(Self.shown).map(\.goal.id))
        let due = all.filter { kept.contains($0.goal.id) }
        let tally = log.tally(goals, on: day)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "target").font(.ui(size: 13, weight: .semibold))
                Text("Goals").font(.bentoLabel)
                Spacer()
                if tally.due > 0 {
                    Text("\(tally.done) of \(tally.due) done").font(.ui(size: 13, weight: .medium)).monospacedDigit().contentTransition(.numericText())
                }
                Image(systemName: "chevron.right").font(.ui(size: 11, weight: .semibold))
            }
            .foregroundColor(Mono.label)
            if due.isEmpty {
                Text(goals.isEmpty ? "Set a goal for protein, water, time outside or a habit of your own." : "Nothing due on this day.")
                    .font(.bentoBody).foregroundColor(Mono.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(due, id: \.goal.id) { item in
                        VStack(spacing: 7) {
                            GoalRing(progress: item.progress, icon: item.goal.icon, size: 46)
                            Text(item.goal.title).font(.ui(size: 11, weight: .medium)).foregroundColor(Mono.label)
                                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .bentoTile()
        // Friends see the goals that get met, if that's been turned on (this week's, so only from this week's tile).
        .task(id: met(log)) {
            if Calendar.current.isDate(day, equalTo: .now, toGranularity: .weekOfYear) { SocialService.shared.shareGoals(goals, log: log) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(due.isEmpty ? "Goals" : "Goals, \(tally.done) of \(tally.due) done")
    }
}

private extension HomeGoalsTile {
    /// Stands in for the account id, which this comparison doesn't need.
    static let anyone = UUID()
    /// Changes whenever a goal is met, unmet, hidden or renamed this week.
    func met(_ log: GoalLog) -> [SharedGoal] { SharedGoal.met(goals, log: log, userId: Self.anyone) }
}

/// Profile's goals tile: how many of today's are done, over a dot for each day of the month (lime when everything due
/// was done, white when some was). Before there are goals, the dots are the days near the energy target.
struct GoalsMonthTile: View {
    let meals: [MealEntry]
    let calorieGoal: Double
    @Query(sort: \Goal.created) private var goals: [Goal]
    @Query private var hydrations: [DailyHydration]
    @Query private var suns: [SunSession]

    init(meals: [MealEntry], calorieGoal: Double) {
        self.meals = meals
        self.calorieGoal = calorieGoal
        let start = MonthMath.start(of: .now).addingTimeInterval(-7 * 86_400)   // the week the 1st falls in
        _hydrations = Query(filter: #Predicate<DailyHydration> { $0.date >= start })
        _suns = Query(filter: #Predicate<SunSession> { $0.start >= start })
    }

    var body: some View {
        let log = GoalLog(meals: meals, hydrations: hydrations, sun: suns)
        let month = MonthMath.start(of: .now)
        let today = Calendar.current.startOfDay(for: .now)
        let days = MonthMath.days(in: month)
        let onTarget = goals.isEmpty ? days.filter { near(log, $0) }.count : 0
        let tally = log.tally(goals, on: today)
        VStack(alignment: .leading, spacing: 0) {
            Text("Goals").font(.ui(size: 17, weight: .medium)).foregroundColor(.white.opacity(0.85))
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(goals.isEmpty ? onTarget : tally.done)").font(.display(34)).foregroundColor(.white)
                    .contentTransition(.numericText())
                Text(goals.isEmpty ? (onTarget == 1 ? "day on target" : "days on target") : tally.due == 0 ? "done today" : "of \(tally.due) today")
                    .font(.ui(size: 13)).foregroundColor(.white.opacity(0.7))
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 8)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(9), spacing: 6), count: 7), alignment: .leading, spacing: 6) {
                ForEach(0..<MonthMath.leadingBlanks(month), id: \.self) { _ in Color.clear.frame(height: 9) }
                ForEach(days, id: \.self) { day in
                    Circle().fill(color(log, day, today: today)).frame(width: 9, height: 9)
                        .overlay { if day == today { Circle().stroke(.white, lineWidth: 1.5).padding(-2.5) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(goals.isEmpty ? "Goals this month, \(onTarget) days on target"
                            : "Goals this month, \(tally.done) of \(tally.due) done today")
    }

    private func near(_ log: GoalLog, _ day: Date) -> Bool {
        DayGoal(kcal: log.value(GoalMetric.calories, on: day), goal: calorieGoal) == .onTarget
    }

    private func color(_ log: GoalLog, _ day: Date, today: Date) -> Color {
        if day > today { return .white.opacity(0.14) }
        if goals.isEmpty { return near(log, day) ? .ncMoss : .white.opacity(0.3) }
        let t = log.tally(goals, on: day)
        if t.done == 0 { return .white.opacity(0.3) }
        return t.done >= t.due ? .vitalisLime : .white.opacity(0.75)
    }
}
