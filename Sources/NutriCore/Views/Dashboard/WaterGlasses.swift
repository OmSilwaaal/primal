import SwiftUI

/// Six glasses in the app's line drawing that fill with the amount on the water ruler. One glass is 250 ml, so the
/// six together are the 1.5 L the ruler goes up to, and each of its long lines is one more full glass.
enum GlassMath {
    static let millilitres = 250.0
    static let count = 6
    /// The base is narrower than the rim, as on a real tumbler.
    static let baseToRim = 0.72

    /// How full glass `i` is by volume, 0…1, with `ml` poured in from the first glass on.
    static func share(of ml: Double, glass i: Int) -> Double { min(max(ml / millilitres - Double(i), 0), 1) }

    /// How high the water stands (0…1 of the glass) for a share of its volume. A tapered glass holds less near its
    /// base, so half the water stands a little over half way up.
    static func height(volume v: Double) -> Double {
        let r0 = baseToRim, a = r0 * r0 * r0
        return (cbrt(a + min(max(v, 0), 1) * (1 - a)) - r0) / (1 - r0)
    }

    /// "1", "0.8", "2.4".
    static func label(_ ml: Double) -> String {
        (ml / millilitres).formatted(.number.precision(.fractionLength(0...1)))
    }
}

struct WaterGlasses: View {
    let millilitres: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                GlassRow(millilitres: millilitres, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: millilitres)
            }
            .frame(height: 58)
            Text(millilitres == GlassMath.millilitres ? "1 glass of 250 ml" : "\(GlassMath.label(millilitres)) glasses of 250 ml")
                .font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)   // the ruler speaks the amount
    }
}

/// All six in one drawing, so filling them is one redraw a frame however many are moving.
private struct GlassRow: View, Animatable {
    var millilitres: Double
    let time: Double
    var animatableData: Double {
        get { millilitres }
        set { millilitres = newValue }
    }
    private static let ink = Color(hex: "#F2F1EC")

    var body: some View {
        Canvas(rendersAsynchronously: true) { ctx, size in
            let n = GlassMath.count
            let h = size.height - 4
            let rim = min(38, size.width / CGFloat(n) * 0.72)
            let gap = (size.width - rim * CGFloat(n)) / CGFloat(n + 1)
            for i in 0..<n {
                draw(&ctx, i, CGRect(x: gap + (rim + gap) * CGFloat(i), y: 2, width: rim, height: h))
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ i: Int, _ box: CGRect) {
        let share = GlassMath.share(of: millilitres, glass: i)
        let inset = box.width * (1 - GlassMath.baseToRim) / 2
        let round: CGFloat = 5
        // The tumbler: open at the top, down one side, round the base and up the other.
        var glass = Path()
        glass.move(to: CGPoint(x: box.minX, y: box.minY))
        glass.addArc(tangent1End: CGPoint(x: box.minX + inset, y: box.maxY), tangent2End: CGPoint(x: box.midX, y: box.maxY), radius: round)
        glass.addArc(tangent1End: CGPoint(x: box.maxX - inset, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: round)
        glass.addLine(to: CGPoint(x: box.maxX, y: box.minY))

        if share > 0.001 {
            // Full stands just under the rim.
            let top = box.maxY - box.height * 0.9 * GlassMath.height(volume: share)
            // The surface rolls gently, calmer when there's next to nothing in or it's brim-full.
            let roll = 1.5 * min(1, share * 5) * (share > 0.999 ? 0.55 : 1)
            func wave(_ y: CGFloat, _ depth: Double) -> Path {
                var p = Path()
                var x = box.minX
                while x <= box.maxX + 0.1 {
                    let yy = y + roll * sin(Double(x - box.minX) / Double(box.width) * 2 * .pi - time * 2.2 - Double(i) * 0.9 - depth * 0.7)
                    if x == box.minX { p.move(to: CGPoint(x: x, y: yy)) } else { p.addLine(to: CGPoint(x: x, y: yy)) }
                    x += box.width / 16
                }
                return p
            }
            ctx.drawLayer { water in
                water.clip(to: glass)
                var body = wave(top, 0)
                body.addLine(to: CGPoint(x: box.maxX, y: box.maxY + 2))
                body.addLine(to: CGPoint(x: box.minX, y: box.maxY + 2))
                body.closeSubpath()
                water.fill(body, with: .color(Self.ink.opacity(0.16)))
                water.stroke(wave(top, 0), with: .color(Self.ink), lineWidth: 1.4)
                // Lines under the surface, fading with depth, like the Water tile's drawing.
                var y = top + 8, depth = 1.0
                while y < box.maxY - 3 {
                    water.stroke(wave(y, depth), with: .color(Self.ink.opacity(0.5 / depth)), lineWidth: 1)
                    y += 8; depth += 1
                }
            }
        }
        ctx.stroke(glass, with: .color(Self.ink.opacity(0.4 + 0.6 * min(1, share * 3))),
                   style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }
}
