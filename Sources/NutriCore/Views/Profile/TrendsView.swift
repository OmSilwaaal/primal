import Charts
import SwiftData
import SwiftUI

// MARK: - What's drawn

/// The stats Trends draws, each with its own colour. The colours never move from one stat to another, and stay apart
/// for colour-blind eyes on the dark backdrop.
enum TrendStat: String, CaseIterable, Identifiable {
    case water, nutrients, weight, outside, protein, energy
    var id: Self { self }

    var name: String {
        switch self {
        case .weight: String(localized: "Weight")
        case .energy: String(localized: "Energy")
        case .protein: String(localized: "Protein")
        case .water: String(localized: "Water")
        case .outside: String(localized: "Time outside")
        case .nutrients: String(localized: "Vitamins and minerals")
        }
    }

    var color: Color {
        switch self {
        case .water: Color(hex: "#3987E5")
        case .nutrients: Color(hex: "#008300")
        case .weight: Color(hex: "#D55181")
        case .outside: Color(hex: "#C98500")
        case .protein: Color(hex: "#199E70")
        case .energy: Color(hex: "#D95926")
        }
    }

    var unit: String {
        switch self {
        case .weight: Units.weightUnit
        case .energy: "kcal"
        case .protein: "g"
        case .water: "L"
        case .outside: "min"
        case .nutrients: "%"
        }
    }

    /// "2,140", "2.3", "71.4".
    func text(_ v: Double) -> String {
        switch self {
        case .weight, .water: v.formatted(.number.precision(.fractionLength(1)))
        default: Int(v.rounded()).formatted()
        }
    }
}

struct TrendPoint: Identifiable, Equatable {
    let date: Date
    /// In the stat's own unit.
    let value: Double
    var id: Date { date }
}

/// One line: a point for each day (or week) with something logged. Days with nothing are left out, not drawn as zero.
struct TrendSeries: Identifiable, Equatable {
    let stat: TrendStat
    let target: Double
    var points: [TrendPoint]
    var id: TrendStat { stat }

    /// A value as a percentage of the target, which is what lets every stat share one scale.
    func share(_ value: Double) -> Double { target > 0 ? value / target * 100 : 0 }
    var average: Double { points.isEmpty ? 0 : points.reduce(0) { $0 + $1.value } / Double(points.count) }

    /// Every stat's days from `start` on, oldest first. Today's totals are still going up, so they'd always look like
    /// a drop: those lines end yesterday. Weight is a measurement, so today's counts.
    static func build(log: GoalLog, meals: [MealEntry], weights: [(date: Date, value: Double)], goalWeight: Double,
                      goals: NutrientGoals, sunGoal: Int, from start: Date, today: Date = .now) -> [TrendSeries] {
        let cal = Calendar.current
        let now = cal.startOfDay(for: today)
        var days: [Date] = []
        var day = cal.startOfDay(for: start)
        while day < now {
            days.append(day)
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        func points(_ value: (Date) -> Double) -> [TrendPoint] {
            days.compactMap { d in
                let v = value(d)
                return v > 0 ? TrendPoint(date: d, value: v) : nil
            }
        }
        let byDay = Dictionary(grouping: meals) { cal.startOfDay(for: $0.date) }
        // One a day: the day's last weigh-in.
        var weighed: [Date: Double] = [:]
        for w in weights.sorted(by: { $0.date < $1.date }) where w.date >= start { weighed[cal.startOfDay(for: w.date)] = w.value }
        return TrendStat.allCases.map { stat in
            switch stat {
            case .energy: TrendSeries(stat: stat, target: goals.calories, points: points { log.value(GoalMetric.calories, on: $0) })
            case .protein: TrendSeries(stat: stat, target: goals.protein, points: points { log.value("pro", on: $0) })
            case .water: TrendSeries(stat: stat, target: WaterSheet.goalMl / 1000, points: points { log.value(GoalMetric.water, on: $0) })
            case .outside: TrendSeries(stat: stat, target: Double(sunGoal), points: points { log.value(GoalMetric.sun, on: $0) })
            case .nutrients: TrendSeries(stat: stat, target: 100, points: points { d in
                guard let eaten = byDay[d] else { return 0 }
                return Double(DataGroupSummary.score(buildNutrientList(from: eaten, goals: goals).filter { $0.group != .macros }))
            })
            case .weight: TrendSeries(stat: stat, target: goalWeight,
                                      points: weighed.map { TrendPoint(date: $0.key, value: $0.value) }.sorted { $0.date < $1.date })
            }
        }
    }

    /// Each point as the average of the week ending on it, which shows where a month is heading instead of every
    /// day's ups and downs.
    func smoothed() -> TrendSeries {
        var out = self
        out.points = points.map { p in
            let from = Calendar.current.date(byAdding: .day, value: -6, to: p.date) ?? p.date
            let week = points.filter { $0.date >= from && $0.date <= p.date }
            return TrendPoint(date: p.date, value: week.reduce(0) { $0 + $1.value } / Double(week.count))
        }
        return out
    }

    /// A point a week, the average of its days: three months of daily lines is too busy to read.
    func weekly(from start: Date) -> TrendSeries {
        let cal = Calendar.current
        let first = cal.startOfDay(for: start)
        let weeks = Dictionary(grouping: points) { (cal.dateComponents([.day], from: first, to: $0.date).day ?? 0) / 7 }
        var out = self
        out.points = weeks.sorted { $0.key < $1.key }.compactMap { week, days in
            cal.date(byAdding: .day, value: week * 7, to: first).map {
                TrendPoint(date: $0, value: days.reduce(0) { $0 + $1.value } / Double(days.count))
            }
        }
        return out
    }
}

/// Dates for a chart's bottom axis: a few whole days spread evenly from the first to the last, so the labels never
/// run into each other however many points there are.
enum ChartDates {
    static func marks(from first: Date, to last: Date, count: Int = 4) -> [Date] {
        let cal = Calendar.current
        let days = max(0, cal.dateComponents([.day], from: first, to: last).day ?? 0)
        let steps = min(max(1, count - 1), days)
        guard steps > 0 else { return [first] }
        return (0...steps).compactMap {
            cal.date(byAdding: .day, value: Int((Double($0 * days) / Double(steps)).rounded()), to: first)
        }
    }

    /// The axis itself. The first and last labels sit inside the chart rather than hanging over its edges.
    @AxisContentBuilder static func axis(from first: Date, to last: Date, count: Int = 4) -> some AxisContent {
        let marks = marks(from: first, to: last, count: count)
        let long = last.timeIntervalSince(first) > 300 * 86_400
        AxisMarks(values: marks) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.white.opacity(0.06))
            AxisValueLabel(anchor: marks.count < 2 ? .top : value.index == 0 ? .topLeading
                           : value.index == marks.count - 1 ? .topTrailing : .top) {
                if let date = value.as(Date.self) {
                    Text(long ? date.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
                              : date.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.ui(size: 11)).foregroundColor(.white.opacity(0.7)).fixedSize()
                }
            }
        }
    }
}

// MARK: - The sheet

/// Trends: every stat as its own line on one chart, each measured against its target so they can share a scale. Tap a
/// stat to see it alone in its own unit; drag across the chart to read a day. Below, what ran lowest.
struct TrendsSheet: View {
    let profile: UserProfile
    let sunGoal: Int
    @Query private var meals: [MealEntry]
    @Query private var hydrations: [DailyHydration]
    @Query private var suns: [SunSession]
    @Query private var readings: [BiomarkerReading]
    @State private var daylight: [Date: Double] = [:]
    @State private var daily: [TrendSeries] = []
    @State private var loaded = false
    @State private var span: Span = .month
    @State private var focus: TrendStat?
    @State private var picked: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Span: String, CaseIterable, Identifiable {
        case week = "1W", month = "1M", quarter = "3M"
        var id: Self { self }
        var days: Int { switch self { case .week: 7; case .month: 30; case .quarter: 91 } }
        var spoken: String {
            switch self {
            case .week: String(localized: "One week")
            case .month: String(localized: "One month")
            case .quarter: String(localized: "Three months")
            }
        }
    }

    init(profile: UserProfile, sunGoal: Int) {
        self.profile = profile
        self.sunGoal = sunGoal
        let start = Self.start(Span.quarter)
        let weight = BiomarkerKind.weight.rawValue
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start })
        _hydrations = Query(filter: #Predicate<DailyHydration> { $0.date >= start })
        _suns = Query(filter: #Predicate<SunSession> { $0.start >= start })
        _readings = Query(filter: #Predicate<BiomarkerReading> { $0.date >= start && $0.kind == weight })
    }

    private static func start(_ span: Span) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        return Calendar.current.date(byAdding: .day, value: -span.days, to: today) ?? today
    }

    /// The range's first day, or the first day with anything logged if that's later: no empty half of a chart.
    private var start: Date {
        let from = Self.start(span)
        guard span != .week, let first = daily.flatMap({ $0.points.map(\.date) }).filter({ $0 >= from }).min() else { return from }
        let week = Self.start(.week)
        return min(max(from, first), week)
    }
    private var end: Date { Calendar.current.startOfDay(for: .now) }

    /// The lines for the range showing; stats with nothing logged in it are left out.
    private var lines: [TrendSeries] {
        daily.map { s in
            // Averaged before it's cut, so the first days of the month have the week before them to go on.
            var cut = span == .month ? s.smoothed() : s
            cut.points = cut.points.filter { $0.date >= start }
            return span == .quarter ? cut.weekly(from: start) : cut
        }
        .filter { !$0.points.isEmpty }
    }

    var body: some View {
        let lines = lines
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Trends").font(.display(24)).foregroundColor(.white)
                    .padding(.top, 14)
                    .accessibilityAddTraits(.isHeader)
                chartCard(lines)
                if !lines.isEmpty { legend(lines) }
                lowest
                Text("Averages count the days you logged. Today joins once it's over. Targets follow NIH dietary reference intakes for your age and sex.")
                    .font(.ui(size: 12)).foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .task {
            build()
            loaded = true
            let outside = await HealthKitManager.shared.dailyDaylightMinutes(days: Span.quarter.days)
            guard !outside.isEmpty, !Task.isCancelled else { return }
            daylight = outside
            build()
        }
    }

    /// Worked out once, not on every touch of the chart.
    private func build() {
        daily = TrendSeries.build(
            log: GoalLog(meals: meals, hydrations: hydrations, sun: suns, daylight: daylight), meals: meals,
            weights: readings.map { ($0.date, Units.weight($0.value)) }, goalWeight: Units.weight(profile.goalWeightKg),
            goals: NutrientGoals.from(profile), sunGoal: sunGoal, from: Self.start(.quarter))
    }

    // MARK: Chart

    private func chartCard(_ lines: [TrendSeries]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 4) {
                ForEach(Span.allCases) { s in
                    let on = span == s
                    Button {
                        Haptics.selection()
                        withAnimation(reduceMotion ? nil : Motion.small) { span = s; picked = nil }
                    } label: {
                        Text(s.rawValue).font(.display(12)).foregroundColor(on ? Mono.onWhite : .white)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background { if on { Capsule().fill(Color.white) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.spoken)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .liquidGlassPanel(in: Capsule())

            if lines.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "chart.xyaxis.line").font(.ui(size: 22)).foregroundColor(.white.opacity(0.8))
                    Text("Nothing to draw yet").font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                    Text("Log food, water, time outside or your weight. Each gets its own line after its first full day.")
                        .font(.ui(size: 13)).foregroundColor(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 240, alignment: .leading)
                .opacity(loaded ? 1 : 0)
            } else {
                Text(caption(lines)).font(.ui(size: 13)).foregroundColor(.white.opacity(0.72))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                chart(lines).frame(height: 250)
            }
        }
        .padding(16)
        .background(shape.fill(Color.black.opacity(0.42)))   // steady under the lines, whatever the photo is
        .liquidGlassPanel(in: shape)
    }

    private func shown(_ lines: [TrendSeries]) -> [TrendSeries] {
        let alone = lines.filter { $0.stat == focus }
        return alone.isEmpty ? lines : alone
    }

    private func caption(_ lines: [TrendSeries]) -> String {
        if let picked {
            let day = picked.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return span == .quarter ? String(localized: "Week of \(picked.formatted(.dateTime.month(.abbreviated).day()))") : day
        }
        let how = switch span {
        case .week: String(localized: "each day")
        case .month: String(localized: "7-day average")
        case .quarter: String(localized: "weekly average")
        }
        if let focus, lines.contains(where: { $0.stat == focus }) { return "\(focus.name), \(focus.unit), \(how)" }
        return String(localized: "Percent of target (dashed), \(how)")
    }

    private func domain(_ shown: [TrendSeries], alone: Bool) -> ClosedRange<Double> {
        guard alone, let line = shown.first else {
            // A day far past its target would flatten every other line, so the scale stops at 200%.
            let top = shown.flatMap { s in s.points.map { s.share($0.value) } }.max() ?? 100
            return 0...min(200, max(125, (top / 25).rounded(.up) * 25))
        }
        let values = line.points.map(\.value) + (line.target > 0 ? [line.target] : [])
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        if line.stat == .weight { return (lo - 1)...(hi + 1) }
        return 0...(hi * 1.12)
    }

    private func chart(_ lines: [TrendSeries]) -> some View {
        let shown = shown(lines)
        let alone = focus != nil && shown.count == 1 && shown[0].stat == focus
        let domain = domain(shown, alone: alone)
        func y(_ s: TrendSeries, _ v: Double) -> Double { min(domain.upperBound, alone ? v : s.share(v)) }
        return Chart {
            RuleMark(y: .value("Target", alone ? shown[0].target : 100))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.white.opacity(0.55))
                .annotation(position: .top, alignment: .leading, spacing: 3) {
                    if alone { Text("Target").font(.ui(size: 11)).foregroundColor(.white.opacity(0.7)) }
                }
            ForEach(shown) { s in
                ForEach(s.points) { p in
                    LineMark(x: .value("Date", p.date), y: .value(s.stat.name, y(s, p.value)),
                             series: .value("Stat", s.stat.rawValue))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(s.stat.color)
                        .accessibilityLabel("\(s.stat.name), \(p.date.formatted(date: .abbreviated, time: .omitted))")
                        .accessibilityValue("\(s.stat.text(p.value)) \(s.stat.unit)")
                    // Dots where there's room for them, and on a line too short to show without one.
                    if span == .week || s.points.count == 1 {
                        PointMark(x: .value("Date", p.date), y: .value(s.stat.name, y(s, p.value)))
                            .symbolSize(34).foregroundStyle(s.stat.color)
                            .accessibilityHidden(true)
                    }
                }
            }
            if let picked {
                RuleMark(x: .value("Day", picked))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.white.opacity(0.45))
                ForEach(shown) { s in
                    if let p = s.points.first(where: { $0.date == picked }) {
                        PointMark(x: .value("Day", picked), y: .value(s.stat.name, y(s, p.value)))
                            .symbol {
                                Circle().fill(s.stat.color).frame(width: 9, height: 9)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartYScale(domain: domain)
        .chartXAxis { ChartDates.axis(from: start, to: end, count: typeSize.isAccessibilitySize ? 2 : 4) }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(alone ? v.formatted(.number.precision(.fractionLength(0...1))) : "\(Int(v))%")
                            .font(.ui(size: 11)).foregroundColor(.white.opacity(0.7))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    // Sideways only, so the sheet still scrolls with a finger on the chart.
                    .gesture(DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            if picked == nil, abs(value.translation.height) > abs(value.translation.width) { return }
                            pick(at: value.location.x, proxy: proxy, geo: geo, lines: shown)
                        }
                        .onEnded { _ in withAnimation(reduceMotion ? nil : Motion.small) { picked = nil } })
            }
        }
    }

    private func pick(at x: CGFloat, proxy: ChartProxy, geo: GeometryProxy, lines: [TrendSeries]) {
        guard let plot = proxy.plotFrame, let date: Date = proxy.value(atX: x - geo[plot].origin.x) else { return }
        // The nearest day that has something on it.
        let days = lines.flatMap { $0.points.map(\.date) }
        let nearest = days.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
        if nearest != picked { Haptics.selection(); picked = nearest }
    }

    // MARK: The stats

    /// Names each line, with its average (or the day being read). Tapping one shows it alone.
    private func legend(_ lines: [TrendSeries]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { i, s in
                let on = focus == s.stat
                Button {
                    Haptics.selection()
                    withAnimation(reduceMotion ? nil : Motion.small) { focus = on ? nil : s.stat }
                } label: {
                    HStack(spacing: 12) {
                        Capsule().fill(s.stat.color).frame(width: 18, height: 4)
                        Text(s.stat.name).font(.ui(size: 15, weight: on ? .semibold : .regular)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        Text(value(s)).font(.ui(size: 15, weight: .medium)).monospacedDigit().foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .opacity(focus == nil || on ? 1 : 0.45)
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1) } }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(on ? "Shows every line again" : "Shows only this line")
            }
        }
        .padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black.opacity(0.42)))
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func value(_ s: TrendSeries) -> String {
        if let picked {
            guard let p = s.points.first(where: { $0.date == picked }) else { return "—" }
            return "\(s.stat.text(p.value)) \(s.stat.unit)"
        }
        // The latest weigh-in says more than an average of them.
        let v = s.stat == .weight ? s.points.last?.value ?? 0 : s.average
        if s.stat == .nutrients { return "\(s.stat.text(v))%" }
        return s.target > 0 ? String(localized: "\(s.stat.text(v)) of \(s.stat.text(s.target)) \(s.stat.unit)")
                            : "\(s.stat.text(v)) \(s.stat.unit)"
    }

    // MARK: What ran low

    @ViewBuilder private var lowest: some View {
        let from = Self.start(.week), today = end
        let week = meals.filter { $0.date >= from && $0.date < today }
        if !week.isEmpty {
            let logged = Double(Set(week.map { Calendar.current.startOfDay(for: $0.date) }).count)
            let low = buildNutrientList(from: week, goals: NutrientGoals.from(profile))
                .filter { $0.group != .macros }
                .map { NutrientInfo(id: $0.id, name: $0.name, unit: $0.unit, icon: $0.icon, group: $0.group,
                                    current: $0.current / logged, goal: $0.goal) }
                .sorted { $0.progress < $1.progress }
                .prefix(3)
            Text("Lowest this week").font(.display(17)).foregroundColor(.white)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(low.enumerated()), id: \.element.id) { i, n in
                    HStack {
                        Text(n.name).font(.ui(size: 15)).foregroundColor(.white.opacity(0.85))
                        Spacer(minLength: 8)
                        Text("\(n.percentage)% of target").font(.ui(size: 15, weight: .medium)).foregroundColor(.white)
                    }
                    .frame(minHeight: 50)
                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}
