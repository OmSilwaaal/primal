import SwiftUI

/// A nutrient's seven days as bars against its target (the dashed line). Each bar takes its status colour: Moss met,
/// Paper on track, Ember low. Days with nothing logged show a short hollow mark instead of an empty bar, so they don't
/// read as zero. Bars grow in when they first appear.
struct WeekBars: View {
    /// Each day's share of the target, oldest first; nil where nothing was logged.
    let shares: [Double?]
    let days: [Date]
    /// The top of the chart, as a share of the target.
    var ceiling: Double = 1.5
    var barWidth: CGFloat = 12
    /// Each bar's colour from its share; by default the nutrient status (more is better). Calories pass `closeness`.
    var color: (Double) -> Color = { NutrientStatus(percent: $0 * 100).color }

    /// For targets where over is as off as under (calories): Moss within 10%, sand within 25%, Ember beyond.
    static func closeness(_ share: Double) -> Color {
        let off = abs(share - 1)
        return off <= 0.1 ? .ncMoss : off <= 0.25 ? .ncOrange : .ncEmber
    }
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let plot = geo.size.height - 18
            let goalY = plot * (1 - 1 / ceiling)
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: goalY))
                    p.addLine(to: CGPoint(x: geo.size.width, y: goalY))
                }
                .stroke(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(shares.enumerated()), id: \.offset) { i, share in
                        VStack(spacing: 5) {
                            ZStack(alignment: .bottom) {
                                Color.clear
                                if let share {
                                    Capsule()
                                        .fill(color(share))
                                        .frame(width: barWidth, height: max(barWidth, plot * min(share, ceiling) / ceiling * (drawn ? 1 : 0)))
                                } else {
                                    Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                                        .frame(width: barWidth, height: barWidth)
                                }
                            }
                            .frame(height: plot)
                            Text(days.indices.contains(i) ? days[i].formatted(.dateTime.weekday(.narrow)) : "")
                                .font(.mono(10, .semibold)).foregroundColor(.white.opacity(0.6))
                                .frame(height: 13)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .onAppear {
            if reduceMotion { drawn = true } else { withAnimation(Motion.draw.delay(0.05)) { drawn = true } }
        }
    }
}

/// Seven dots, one a day: filled in its status colour, hollow where nothing was logged.
struct WeekDots: View {
    let shares: [Double?]
    var size: CGFloat = 7

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                if let share {
                    Circle().fill(NutrientStatus(percent: share * 100).color).frame(width: size, height: size)
                } else {
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1).frame(width: size, height: size)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
