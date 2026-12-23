import SwiftUI
import SwiftData

// MARK: - Day status

/// How a day went against the calorie goal: on target is 90–110% of it (the same band as Home's date wheel).
enum DayGoal {
    case onTarget, offTarget, none

    init(kcal: Double, goal: Double) {
        guard kcal > 0, goal > 0 else { self = .none; return }
        self = CalorieTarget.onTarget.contains(kcal / goal) ? .onTarget : .offTarget
    }

    var dot: Color {
        switch self {
        case .onTarget: .ncMoss
        case .offTarget: .ncEmber
        case .none: .clear
        }
    }

    var spoken: String {
        switch self {
        case .onTarget: "calorie goal hit"
        case .offTarget: "logged, off target"
        case .none: "nothing logged"
        }
    }
}

enum MonthMath {
    static var cal: Calendar { Calendar.current }

    static func start(of date: Date) -> Date { cal.dateInterval(of: .month, for: date)?.start ?? cal.startOfDay(for: date) }

    static func adding(_ months: Int, to month: Date) -> Date {
        cal.date(byAdding: .month, value: months, to: month) ?? month
    }

    static func days(in month: Date) -> [Date] {
        let count = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: month) }
    }

    /// Empty cells before the 1st so it falls under its weekday.
    static func leadingBlanks(_ month: Date) -> Int {
        (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
    }

    /// One-letter weekday headings in the locale's order (M T W T F S S, or S M T … where weeks start on Sunday).
    static var weekdaySymbols: [String] {
        let s = cal.veryShortWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }
}

// MARK: - Month grid

/// One month as a grid: weekday letters, then each day's number with dots under it — first the calorie target (Moss
/// when hit, Ember when food was logged but off target), then one per goal due that day (lime when done, an outline
/// while it isn't). Today sits in a white circle; days still to come are faint. With `selected`, tapping a day picks
/// it and it gets a ring. Reads only that month's meals.
struct MonthCalendar: View {
    let month: Date
    let goal: Double
    var large = false
    var goals: [Goal] = []
    var log: GoalLog? = nil
    var selected: Binding<Date>? = nil
    @Query private var meals: [MealEntry]

    init(month: Date, goal: Double, large: Bool = false, goals: [Goal] = [], log: GoalLog? = nil,
         selected: Binding<Date>? = nil) {
        self.month = month
        self.goal = goal
        self.large = large
        self.goals = goals
        self.log = log
        self.selected = selected
        let start = month, end = MonthMath.adding(1, to: month)
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start && $0.date < end })
    }

    private var kcalByDay: [Date: Double] {
        var out: [Date: Double] = [:]
        for meal in meals { out[MonthMath.cal.startOfDay(for: meal.date), default: 0] += meal.calories }
        return out
    }

    var body: some View {
        let byDay = kcalByDay
        let today = MonthMath.cal.startOfDay(for: .now)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        VStack(spacing: large ? 10 : 6) {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(Array(MonthMath.weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.mono(large ? 11 : 9, .semibold)).foregroundColor(Mono.label)
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: columns, spacing: large ? 8 : 3) {
                ForEach(0..<MonthMath.leadingBlanks(month), id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(MonthMath.days(in: month), id: \.self) { day in
                    cell(day, status: DayGoal(kcal: byDay[day] ?? 0, goal: goal), today: day == today, future: day > today)
                }
            }
        }
    }

    private func isDone(_ goal: Goal, _ day: Date) -> Bool { log?.isDone(goal, on: day) ?? goal.isDone(on: day) }

    @ViewBuilder private func cell(_ day: Date, status: DayGoal, today: Bool, future: Bool) -> some View {
        let n = MonthMath.cal.component(.day, from: day)
        let size: CGFloat = large ? 34 : 20
        // "3 days a week" goals show on the days they were done, not as a miss on every other day.
        let due = goals.filter { $0.isDue(on: day) && (!$0.isFlexible || isDone($0, day)) }
        let done = due.filter { isDone($0, day) }.count
        let isSelected = selected.map { MonthMath.cal.isDate($0.wrappedValue, inSameDayAs: day) } ?? false
        let dot: CGFloat = large ? 5 : 4
        let face = VStack(spacing: large ? 4 : 1) {
            Text("\(n)")
                .font(large ? .ui(size: 15, weight: today ? .bold : .medium) : .mono(10, today ? .semibold : .medium))
                .monospacedDigit()
                .foregroundColor(today ? Mono.onWhite : Mono.text.opacity(future ? 0.3 : 0.9))
                .frame(width: size, height: size)
                .background { if today { Circle().fill(Mono.text) } }
                .overlay { if isSelected && !today { Circle().strokeBorder(Mono.text, lineWidth: 1.5) } }
            HStack(spacing: 2) {
                if status != .none { Circle().fill(status.dot).frame(width: dot, height: dot) }
                ForEach(Array(due.prefix(3).enumerated()), id: \.offset) { _, g in
                    if isDone(g, day) {
                        Circle().fill(Color.vitalisLime).frame(width: dot, height: dot)
                    } else {
                        Circle().strokeBorder(Color.vitalisLime.opacity(future ? 0.45 : 0.8), lineWidth: 1).frame(width: dot, height: dot)
                    }
                }
            }
            .frame(height: dot)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue((today ? "today, " : "") + status.spoken + (due.isEmpty ? "" : ", \(done) of \(due.count) goals done"))
        if let selected {
            Button {
                Haptics.selection()
                withAnimation(Motion.small) { selected.wrappedValue = MonthMath.cal.startOfDay(for: day) }
            } label: { face }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            face
        }
    }
}

/// The month name with previous / next buttons.
struct MonthSwitcher: View {
    @Binding var month: Date
    var large = false

    var body: some View {
        HStack(spacing: 4) {
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(large ? .ui(size: 17, weight: .semibold) : .ui(size: 14, weight: .semibold))
                .foregroundColor(Mono.text)
                .contentTransition(.opacity)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            step(-1, "chevron.left", "Previous month")
            step(1, "chevron.right", "Next month")
        }
    }

    private func step(_ by: Int, _ icon: String, _ label: String) -> some View {
        Button {
            Haptics.selection()
            withAnimation(Motion.page) { month = MonthMath.adding(by, to: month) }
        } label: {
            Image(systemName: icon).font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .accessibilityLabel(label)
    }
}

extension View {
    /// Swipe left / right to move a month; the grid slides in from the side it came from.
    func monthSwipe(_ month: Binding<Date>) -> some View {
        gesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height), abs(value.translation.width) > 40
            else { return }
            Haptics.selection()
            withAnimation(Motion.page) {
                month.wrappedValue = MonthMath.adding(value.translation.width < 0 ? 1 : -1, to: month.wrappedValue)
            }
        })
    }
}
