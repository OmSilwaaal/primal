import SwiftUI

/// Where the year stands, for the Seasonal card: the hemisphere's year from its coldest month (so the temperature
/// curve is a hump with summer in the middle), today's place on it, the meteorological season starts, hours of
/// daylight and the days until the next season. Latitude from the phone's last fix, else a temperate 40° N.
struct SeasonClock {
    let date: Date
    let latitude: Double?

    private var lat: Double { latitude ?? 40 }
    private var south: Bool { lat < 0 }
    var season: Season { Season(date: date, latitude: latitude) }

    /// The month the curve starts at: January in the north, July in the south.
    private var firstMonth: Int { south ? 7 : 1 }

    /// 0 ... 1 through the hemisphere's year.
    var progress: Double {
        let cal = Calendar.current
        let year = cal.component(.year, from: date)
        var start = cal.date(from: DateComponents(year: year, month: firstMonth, day: 1)) ?? date
        if start > date { start = cal.date(byAdding: .year, value: -1, to: start) ?? start }
        let end = cal.date(byAdding: .year, value: 1, to: start) ?? date
        return date.timeIntervalSince(start) / end.timeIntervalSince(start)
    }

    /// Typical temperature through the year, 0 (coldest, ~3 weeks into the year) ... 1 (warmest, mid-summer).
    static func warmth(_ x: Double) -> Double { (1 - cos(2 * .pi * (x - 0.055))) / 2 }

    /// Where each season starts on the curve, with its name.
    var seasonStarts: [(x: Double, name: String)] {
        // Meteorological seasons: the 1st of March, June, September and December (two, five, eight, eleven months in).
        let kinds: [Season.Kind] = south ? [.autumn, .winter, .spring, .summer] : [.spring, .summer, .autumn, .winter]
        return zip([2.0, 5, 8, 11], kinds).map { (months, kind) in (months / 12, Self.name(kind)) }
    }

    static func name(_ kind: Season.Kind) -> String {
        switch kind {
        case .spring: "Spring"
        case .summer: "Summer"
        case .autumn: Locale.current.region?.identifier == "US" ? "Fall" : "Autumn"
        case .winter: "Winter"
        }
    }

    /// Hours of daylight today (sunrise equation).
    var daylightHours: Double {
        let day = Double(Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 172)
        let declination = 23.44 * sin(2 * .pi * (284 + day) / 365) * .pi / 180
        let phi = lat * .pi / 180
        let x = max(-1, min(1, -tan(phi) * tan(declination)))
        return 2 * acos(x) * 180 / .pi / 15
    }

    /// How many days the current season has run, today included.
    var dayOfSeason: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: date)
        var days = 1
        while days < 100, let d = cal.date(byAdding: .day, value: -days, to: today),
              Season(date: d, latitude: latitude).kind == season.kind { days += 1 }
        return days
    }

    /// Days until the next season starts, and its name.
    var nextSeason: (days: Int, name: String) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: date)
        for offset in 1...100 {
            guard let d = cal.date(byAdding: .day, value: offset, to: today) else { break }
            let s = Season(date: d, latitude: latitude)
            if s.kind != season.kind { return (offset, Self.name(s.kind)) }
        }
        return (0, season.name)
    }

    /// What to eat now, in a couple of sentences.
    var advice: String {
        if FoodSafety.isCareful {
            return switch season.kind {
            case .winter: "Warming, filling food: slow-cooked beef, bone broth and well-cooked fish, with cooked eggs for vitamin D."
            case .spring: "Lighter food as the days lengthen: cooked eggs, spring lamb and salmon, with pasteurised milk and cheese."
            case .summer: "Eat with the heat: grilled fish and beef, cooked through, with butter. Drink more."
            case .autumn: "Harvest food: slow-cooked venison, duck and pork, with hard aged cheese as it turns cold."
            }
        }
        return switch season.kind {
        case .winter:
            "Warming, filling food: slow-cooked beef, bone broth and shellfish, with oily fish and egg yolks for vitamin D."
        case .spring:
            "Lighter food as the days lengthen: eggs, spring lamb and salmon at their best, with fresh milk and cheese."
        case .summer:
            "Eat with the heat: raw and grilled fish, crab and grass-fed beef, with pasture butter. Drink more."
        case .autumn:
            "Harvest food: oysters, venison, duck and organ meats, with aged cheese as it turns cold."
        }
    }
}

/// The Seasonal card's face, after a weather card: the season as a pill, the temperature now large in dot numerals
/// (hours of daylight without the weather), the year's temperature curve with today on it, three figures, and what to
/// eat this season.
struct SeasonalFace: View {
    let summary: DataGroupSummary
    let size: CGSize

    var body: some View {
        let clock = SeasonClock(date: .now, latitude: SeasonalGuide.latitude)
        VStack(spacing: 0) {
            SeasonGraph(clock: clock)

            HStack(alignment: .top, spacing: 0) {
                figure("\(clock.dayOfSeason)", "Days into \(clock.season.name.lowercased())", clock.season.symbol)
                figure("\(summary.seasonalEaten)/\(summary.seasonal.count)", "Eaten lately", "leaf")
                let next = clock.nextSeason
                figure("\(next.days) d", "To \(next.name.lowercased())", "calendar")
            }
            .padding(.top, 12)

            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.top, 12)

            VStack(alignment: .leading, spacing: 8) {
                Text("Eat this \(clock.season.name.lowercased())")
                    .font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                    .foregroundColor(.white.opacity(0.75))
                Text(clock.advice)
                    .font(.ui(size: 13)).foregroundColor(.white.opacity(0.9))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
    }

    private func figure(_ value: String, _ label: String, _ icon: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.ui(size: 16, weight: .semibold)).monospacedDigit().foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 4) {
                Image(systemName: icon).font(.ui(size: 10, weight: .medium))
                Text(label).font(.ui(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundColor(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The year as a temperature hump: gold from the year's start to today with a soft glow beneath, faint after it, a
/// The season graph: the season, the temperature now (or the day's daylight) in dot numbers with a caption, and the
/// year's arc. The Seasonal card's top, and the weather sheet from Home's header.
struct SeasonGraph: View {
    let clock: SeasonClock
    var pitch: CGFloat = 6
    var arcHeight: CGFloat = 84
    @ObservedObject private var weather = WeatherService.shared

    var body: some View {
        VStack(spacing: 0) {
            Text(clock.season.name)
                .font(.ui(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.9))
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            DotMatrixText(text: bigNumber(clock), pitch: pitch)
                .padding(.top, 10)
            Text(caption(clock))
                .font(.ui(size: 13)).foregroundColor(.white.opacity(0.7))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.top, 6)
            SeasonArc(clock: clock)
                .frame(height: arcHeight)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clock.season.name). \(caption(clock))")
    }

    private func bigNumber(_ clock: SeasonClock) -> String {
        if let current = weather.current {
            return "\(Int(current.temperatureValue.rounded()))°"
        }
        return String(format: "%.1f", clock.daylightHours)
    }

    private func caption(_ clock: SeasonClock) -> String {
        guard let current = weather.current else { return String(localized: "hours of daylight today") }
        let feel = switch current.celsius {
        case ..<5: String(localized: "Cold")
        case ..<14: String(localized: "Cool")
        case ..<24: String(localized: "Mild")
        default: String(localized: "Warm")
        }
        return "\(current.summary) · \(feel) · " + String(format: String(localized: "%.1f h of daylight"), clock.daylightHours)
    }

}

/// dot where each season starts and a glowing dot for today.
struct SeasonArc: View {
    let clock: SeasonClock
    static let gold = Color(red: 0.96, green: 0.78, blue: 0.36)

    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 10
            let w = size.width - inset * 2, h = size.height - 30
            func point(_ x: Double) -> CGPoint {
                CGPoint(x: inset + w * x, y: 8 + h * (1 - SeasonClock.warmth(x)))
            }
            func curve(_ from: Double, _ to: Double) -> Path {
                var p = Path()
                let steps = max(2, Int((to - from) * 120))
                for i in 0...steps {
                    let pt = point(from + (to - from) * Double(i) / Double(steps))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                return p
            }
            let now = clock.progress

            // The rest of the year, faint and dashed.
            ctx.stroke(curve(now, 1), with: .color(.white.opacity(0.28)),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
            // The year so far: a glow under the line, then the gold line.
            var area = curve(0, now)
            area.addLine(to: CGPoint(x: point(now).x, y: size.height - 22))
            area.addLine(to: CGPoint(x: point(0).x, y: size.height - 22))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [Self.gold.opacity(0.28), Self.gold.opacity(0)]),
                                                 startPoint: CGPoint(x: 0, y: 8), endPoint: CGPoint(x: 0, y: size.height - 22)))
            ctx.stroke(curve(0, now), with: .linearGradient(Gradient(colors: [Self.gold.opacity(0.5), Self.gold]),
                                                            startPoint: point(0), endPoint: point(now)),
                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

            // Where each season starts, labelled underneath.
            for start in clock.seasonStarts {
                let c = point(start.x)
                let passed = start.x <= now
                ctx.fill(Circle().path(in: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)),
                         with: .color(passed ? Self.gold : .white.opacity(0.7)))
                ctx.draw(Text(start.name).font(.ui(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.55)),
                         at: CGPoint(x: c.x, y: size.height - 8))
            }
            // Today: a glowing dot.
            let t = point(now)
            ctx.fill(Circle().path(in: CGRect(x: t.x - 11, y: t.y - 11, width: 22, height: 22)),
                     with: .color(Self.gold.opacity(0.22)))
            ctx.fill(Circle().path(in: CGRect(x: t.x - 5.5, y: t.y - 5.5, width: 11, height: 11)), with: .color(.white))
            ctx.fill(Circle().path(in: CGRect(x: t.x - 3.5, y: t.y - 3.5, width: 7, height: 7)), with: .color(Self.gold))
        }
        .accessibilityElement()
        .accessibilityLabel("The year's temperature curve, \(Int((clock.progress * 100).rounded()))% through the year, in \(clock.season.name.lowercased())")
    }
}
