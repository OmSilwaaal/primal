import SwiftUI

/// What a widget can show, and how it looks: chosen by touching and holding the widget, then Edit.
enum TodayStat: String, CaseIterable, Sendable {
    case calories, protein, carbs, fat, water, sun, burned

    var name: LocalizedStringResource {
        switch self {
        case .calories: "Calories"; case .protein: "Protein"; case .carbs: "Carbs"; case .fat: "Fat"
        case .water: "Water"; case .sun: "Sunlight"; case .burned: "Burned"
        }
    }
    var icon: String {
        switch self {
        case .calories: "circle.dashed"; case .protein: "bolt"; case .carbs: "leaf"; case .fat: "drop.halffull"
        case .water: "drop"; case .sun: "sun.max"; case .burned: "flame"
        }
    }

    /// The day so far, its target (nil: nothing to reach) and the unit.
    func reading(_ s: WidgetSnapshot) -> (now: Double, goal: Double?, unit: String) {
        switch self {
        case .calories: (s.calories, s.calorieGoal, "kcal")
        case .protein: (s.protein ?? 0, s.proteinGoal, "g")
        case .carbs: (s.carbs ?? 0, s.carbGoal, "g")
        case .fat: (s.fat ?? 0, s.fatGoal, "g")
        case .water: (s.waterLitres, s.waterGoalLitres, "L")
        case .sun: (s.sunMinutes, s.sunGoalMinutes, "min")
        case .burned: (s.burned ?? 0, nil, "kcal")
        }
    }
    func share(_ s: WidgetSnapshot) -> Double {
        let r = reading(s)
        guard let goal = r.goal, goal > 0 else { return 0 }
        return min(1, r.now / goal)
    }
    func format(_ v: Double) -> String { self == .water ? String(format: "%.1f", v) : Int(v.rounded()).formatted() }
}

enum TodayLook: String, CaseIterable, Sendable {
    case aurora, ink, paper
    var name: LocalizedStringResource { switch self { case .aurora: "Aurora"; case .ink: "Ink"; case .paper: "Paper" } }

    private static let paperColor = Color(red: 242 / 255, green: 241 / 255, blue: 236 / 255)
    private static let inkColor = Color(red: 10 / 255, green: 11 / 255, blue: 10 / 255)
    var text: Color { self == .paper ? Self.inkColor : Self.paperColor }
    var accent: Color { self == .paper ? Color(red: 74 / 255, green: 104 / 255, blue: 34 / 255) : Color(red: 214 / 255, green: 240 / 255, blue: 84 / 255) }

    @ViewBuilder var background: some View {
        switch self {
        case .ink: Self.inkColor
        case .paper: Self.paperColor
        case .aurora:
            ZStack {
                Self.inkColor
                RadialGradient(colors: [Color(red: 0.16, green: 0.42, blue: 0.29).opacity(0.95), .clear], center: .topTrailing, startRadius: 0, endRadius: 210)
                RadialGradient(colors: [Color(red: 0.10, green: 0.27, blue: 0.33).opacity(0.8), .clear], center: .bottomLeading, startRadius: 0, endRadius: 170)
            }
        }
    }
}

/// The widget's face, small or medium. Kept apart from WidgetKit so the app's tests can draw it.
struct TodayFace: View {
    let snapshot: WidgetSnapshot
    var main: TodayStat = .calories
    var rows: [TodayStat] = [.protein, .water, .sun]
    var look: TodayLook = .aurora
    var wide = false
    /// Opens Add food (medium only: a small widget is one link).
    var addURL: URL?

    #if os(watchOS)
    private static let start: LocalizedStringKey = "Open Avalon on your iPhone first"
    #else
    private static let start: LocalizedStringKey = "Open Avalon to see today"
    #endif

    static func font(_ size: CGFloat) -> Font { .custom("Inter-Medium", fixedSize: size) }

    var body: some View {
        if snapshot.isEmpty {
            VStack(spacing: 10) {
                AlgizMark().fill(look.text).frame(width: 26, height: 34)
                Text(Self.start).font(Self.font(12)).foregroundColor(look.text).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if wide {
            HStack(spacing: 20) {
                ring(118, 9)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(shown(addURL == nil ? 4 : 3), id: \.self) { bar($0) }
                    if let addURL {
                        Link(destination: addURL) {
                            Label("Add food", systemImage: "plus").font(Self.font(12)).foregroundColor(look == .paper ? .white : .black)
                                .frame(maxWidth: .infinity).frame(height: 28)
                                .background(look.text, in: Capsule())
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 9) {
                ring(94, 8)
                HStack {
                    ForEach(shown(2), id: \.self) { stat in
                        let r = stat.reading(snapshot)
                        Label { Text("\(stat.format(r.now)) \(r.unit)") } icon: { Image(systemName: stat.icon).font(.system(size: 9, weight: .light)) }
                            .labelStyle(Tight())
                            .frame(maxWidth: .infinity)
                    }
                }
                .font(Self.font(11)).foregroundColor(look.text).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }

    /// The chosen rows, without repeats or the number already in the ring.
    private func shown(_ limit: Int) -> [TodayStat] {
        var seen: Set<TodayStat> = [main]
        return Array(rows.filter { seen.insert($0).inserted }.prefix(limit))
    }

    private func ring(_ size: CGFloat, _ width: CGFloat) -> some View {
        let r = main.reading(snapshot)
        // What's left while there's a target to reach; how much so far otherwise.
        let left = r.goal.map { $0 - r.now }
        return ZStack {
            Circle().stroke(look.text.opacity(0.14), lineWidth: width)
            Circle().trim(from: 0, to: main.share(snapshot))
                .stroke(look.text, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                AlgizMark().fill(look.accent).frame(width: 8, height: 11).padding(.bottom, 2)
                Text(main.format(left.map(abs) ?? r.now)).font(Self.font(size * 0.23)).lineLimit(1).minimumScaleFactor(0.5)
                Text(left == nil ? "\(r.unit)" : left! >= 0 ? "\(r.unit) left" : "\(r.unit) over").font(Self.font(9)).opacity(0.7)
            }
            .foregroundColor(look.text).padding(.horizontal, width + 5)
        }
        .padding(width / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(main.name))
        .accessibilityValue("\(main.format(r.now)) \(r.unit)" + (r.goal.map { " of \(main.format($0))" } ?? ""))
    }

    private func bar(_ stat: TodayStat) -> some View {
        let r = stat.reading(snapshot)
        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: stat.icon).font(.system(size: 10, weight: .light)).frame(width: 13)
                Text(stat.name).opacity(0.75)
                Spacer(minLength: 4)
                Text(stat.format(r.now) + (r.goal.map { " / \(stat.format($0))" } ?? "") + " \(r.unit)")
            }
            .font(Self.font(11)).lineLimit(1).minimumScaleFactor(0.7)
            if r.goal != nil {
                GeometryReader { g in
                    Capsule().fill(look.text.opacity(0.14))
                    Capsule().fill(look.accent).frame(width: max(3, g.size.width * stat.share(snapshot)))
                }
                .frame(height: 3)
            }
        }
        .foregroundColor(look.text)
        .accessibilityElement(children: .combine)
    }

    private struct Tight: LabelStyle {
        func makeBody(configuration: Configuration) -> some View { HStack(spacing: 3) { configuration.icon; configuration.title } }
    }
}
