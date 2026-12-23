import SwiftUI

/// The sun sheet's drawing, the counterpart of the water sheet's glasses. A sun with 24 rays, five minutes each, so
/// the whole circle is the two hours the ruler goes up to and half of it is one hour. They light up clockwise from
/// the top, each growing out as its five minutes fill; the sun climbs and warms with them over a rippling horizon.
enum SunMath {
    static let minutesPerRay = 5.0
    static let rays = 24

    /// How much of ray `i` is lit, 0…1.
    static func share(of minutes: Double, ray i: Int) -> Double { min(max(minutes / minutesPerRay - Double(i), 0), 1) }

    /// The amount against the day's goal: "50% of your 30 min goal".
    static func percent(_ minutes: Double, goal: Int) -> Int { Int((minutes / Double(max(1, goal)) * 100).rounded()) }
}

struct SunRays: View {
    let minutes: Double
    let goal: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                SunDrawing(minutes: minutes, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: minutes)
            }
            .frame(height: 132)
            Text("\(SunMath.percent(minutes, goal: goal))% of your \(goal) min goal")
                .font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)   // the ruler speaks the amount
    }
}

/// The whole picture in one drawing: one redraw a frame, away from the main thread.
private struct SunDrawing: View, Animatable {
    var minutes: Double
    let time: Double
    var animatableData: Double {
        get { minutes }
        set { minutes = newValue }
    }
    private static let ink = Color(hex: "#F2F1EC")

    var body: some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            let amount = min(1, max(0, minutes / (SunMath.minutesPerRay * Double(SunMath.rays))))
            let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            // Climbs a little as the time adds up.
            let centre = CGPoint(x: size.width / 2, y: 56 - 6 * amount)
            let radius = 21.0

            // Its glow, wider and stronger with the minutes, breathing slowly.
            let glow = 34 + 26 * amount + 1.5 * sin(time * 1.3)
            ctx.fill(Path(ellipseIn: CGRect(x: centre.x - glow, y: centre.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [Self.ink.opacity(0.08 + 0.16 * amount), .clear]),
                                           center: centre, startRadius: radius * 0.6, endRadius: glow))

            let disc = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            ctx.fill(disc, with: .color(Self.ink.opacity(0.06 + 0.24 * amount)))
            ctx.stroke(disc, with: .color(Self.ink), style: line)

            for i in 0..<SunMath.rays {
                let lit = SunMath.share(of: minutes, ray: i)
                let angle = Double(i) / Double(SunMath.rays) * 2 * .pi - .pi / 2
                let x = cos(angle), y = sin(angle)
                // Every other ray is longer, and a slow shimmer runs round the lit ones.
                let full = i.isMultiple(of: 2) ? 14.0 : 9.0
                let shimmer = 1.4 * sin(time * 2 - Double(i) * 0.55) * lit
                let from = radius + 8, to = from + 3 + (full - 3 + shimmer) * lit
                var ray = Path()
                ray.move(to: CGPoint(x: centre.x + from * x, y: centre.y + from * y))
                ray.addLine(to: CGPoint(x: centre.x + to * x, y: centre.y + to * y))
                ctx.stroke(ray, with: .color(Self.ink.opacity(0.28 + 0.72 * lit)), style: line)
            }

            // The horizon: three lines catching the light, wider as there's more of it.
            for i in 0..<3 {
                let half = (62 + 58 * amount) * (1 - 0.27 * Double(i))
                let y = 110.0 + 8 * Double(i)
                var wave = Path()
                for step in 0...36 {
                    let t = Double(step) / 36
                    let edge = sin(.pi * t)   // still at both ends
                    let point = CGPoint(x: centre.x - half + 2 * half * t,
                                        y: y + 1.9 * edge * sin(t * 6 * .pi - time * 1.6 - Double(i) * 0.8))
                    if step == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                }
                ctx.stroke(wave, with: .color(Self.ink.opacity((0.45 + 0.45 * amount) * (1 - 0.28 * Double(i)))), style: line)
            }
        }
    }
}
