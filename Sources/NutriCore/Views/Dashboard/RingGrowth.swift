import SwiftUI

/// The calorie ring's scene, drawn in the same white line art as the tiles' drawings and matched to the session's
/// backdrop:
///
/// • Forest — shrubs sprout from the ring's outer edge as the arc reaches them, and keep growing until the target
///   is met, when they're all full grown.
/// • Desert — saguaro cacti, the same way.
/// • Ocean — waves that swell out from the ring and fall away again whenever the total changes (they don't stay).
/// • Fog and night — none; the ring stays plain.
///
/// Everything eases in and out on the app's no-bounce curve. Under Reduce Motion the plants simply appear at their
/// size and the waves don't play.
struct RingGrowth: View {
    let progress: Double
    let scene: Backdrop
    /// The ring's diameter and stroke, so the plants stand on its outer edge.
    let ringSize: CGFloat
    let ringWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0
    @State private var swell: Double = 0

    private var outerRadius: CGFloat { ringSize / 2 + ringWidth / 2 + 1 }

    var body: some View {
        Group {
            switch scene {
            case .forest: Plants(progress: shown, count: 11, radius: outerRadius, kind: .shrub)
            case .desert: Plants(progress: shown, count: 8, radius: outerRadius, kind: .cactus)
            case .ocean: Waves(phase: swell, radius: outerRadius)
            case .fog, .night: EmptyView()
            }
        }
        .frame(width: ringSize + 130, height: ringSize + 130)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            // Grows in from nothing when Home opens, a little behind the ring's own sweep.
            if reduceMotion { shown = progress } else {
                withAnimation(Motion.glide(1.6).delay(0.15)) { shown = progress }
            }
            playWaves()
        }
        .onChange(of: progress) { _, new in
            if reduceMotion { shown = new } else { withAnimation(Motion.glide(1.2)) { shown = new } }
            playWaves()
        }
    }

    /// One swell out and back, about two seconds.
    private func playWaves() {
        guard scene == .ocean, !reduceMotion else { return }
        // Back to the start at once (not animated), then swell out on the next frame.
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { swell = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(Motion.glide(2.4)) { swell = 1 }
        }
    }
}

// MARK: - Plants

private enum PlantKind { case shrub, cactus }

/// Plants evenly round the ring, starting at the top and going clockwise like the arc. Each sprouts when the arc
/// passes it and keeps growing until the ring is full.
private struct Plants: View, Animatable {
    var progress: Double
    let count: Int
    let radius: CGFloat
    let kind: PlantKind

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            for i in 0..<count {
                let start = (Double(i) + 0.35) / Double(count)
                guard progress > start else { continue }
                // Drawn in, stroke by stroke, just after the arc reaches it; then it keeps growing, from under half
                // size to full, until the ring is complete.
                let drawn = min(1, (progress - start) / 0.05)
                let grow = 0.45 + 0.55 * min(1, (progress - start) / max(0.0001, 1 - start))
                let angle = -Double.pi / 2 + 2 * Double.pi * start
                let base = CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))

                var local = context
                local.translateBy(x: base.x, y: base.y)
                // Stand the plant on the ring, pointing outwards, growing from its base.
                local.rotate(by: .radians(angle + .pi / 2))
                local.scaleBy(x: grow, y: grow)
                let height: CGFloat = (kind == .shrub ? 30 : 32) * (0.85 + 0.3 * CGFloat((i * 37) % 10) / 10)
                let path = kind == .shrub ? Self.shrub(height: height, seed: i) : Self.cactus(height: height, seed: i)
                local.opacity = min(1, drawn * 2)
                local.stroke(path.trimmedPath(from: 0, to: drawn), with: .color(Mono.text.opacity(0.85)),
                             style: StrokeStyle(lineWidth: 1.5 / grow, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// A stem with leaves either side, curling slightly. Base at the origin, growing up (−y).
    static func shrub(height h: CGFloat, seed: Int) -> Path {
        var p = Path()
        let lean: CGFloat = seed % 2 == 0 ? 2.5 : -2.5
        p.move(to: .zero)
        p.addQuadCurve(to: CGPoint(x: lean, y: -h), control: CGPoint(x: -lean, y: -h * 0.5))
        // Leaves: pairs up the stem, smaller towards the top.
        for (k, t) in [0.35, 0.58, 0.8].enumerated() {
            let y = -h * CGFloat(t)
            let size = h * (0.42 - CGFloat(k) * 0.08)
            let x = lean * CGFloat(t) * 0.6
            for side in [-1.0, 1.0] as [CGFloat] {
                p.move(to: CGPoint(x: x, y: y))
                p.addQuadCurve(to: CGPoint(x: x + side * size, y: y - size * 0.55),
                               control: CGPoint(x: x + side * size * 0.55, y: y + size * 0.12))
                p.addQuadCurve(to: CGPoint(x: x, y: y),
                               control: CGPoint(x: x + side * size * 0.45, y: y - size * 0.6))
            }
        }
        return p
    }

    /// A saguaro: a rounded trunk and one or two arms that turn upwards, with a few ribs.
    static func cactus(height h: CGFloat, seed: Int) -> Path {
        var p = Path()
        let w = h * 0.16
        // Trunk, up one side, round the top, down the other.
        p.move(to: CGPoint(x: -w, y: 0))
        p.addLine(to: CGPoint(x: -w, y: -h + w))
        p.addArc(center: CGPoint(x: 0, y: -h + w), radius: w, startAngle: .degrees(180), endAngle: .degrees(0),
                 clockwise: false)
        p.addLine(to: CGPoint(x: w, y: 0))
        // Arms.
        func arm(_ side: CGFloat, at t: CGFloat, length: CGFloat) {
            let y = -h * t
            p.move(to: CGPoint(x: side * w, y: y))
            p.addLine(to: CGPoint(x: side * (w + length), y: y))
            p.addQuadCurve(to: CGPoint(x: side * (w + length + w * 0.6), y: y - h * 0.28),
                           control: CGPoint(x: side * (w + length + w * 0.7), y: y))
        }
        arm(-1, at: 0.42, length: h * 0.12)
        if seed % 3 != 0 { arm(1, at: 0.58, length: h * 0.1) }
        // A rib down the middle.
        p.move(to: CGPoint(x: 0, y: -h + w * 0.6))
        p.addLine(to: CGPoint(x: 0, y: -h * 0.12))
        return p
    }
}

// MARK: - Waves

/// Two wavy rings that swell out from the calorie ring and fade, one just behind the other. `phase` runs 0 → 1.
private struct Waves: View, Animatable {
    var phase: Double
    let radius: CGFloat

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            for (k, delay) in [0.0, 0.22].enumerated() {
                let t = min(1, max(0, (phase - delay) / (1 - delay)))
                guard t > 0, t < 1 else { continue }
                // Up and back down: strongest in the middle of its run.
                let strength = sin(Double.pi * t)
                let r = radius + 4 + CGFloat(t) * 22
                let amplitude = 3.2 * CGFloat(strength)
                let turns = 14.0 + Double(k) * 3
                var path = Path()
                let steps = 180
                for s in 0...steps {
                    let a = 2 * Double.pi * Double(s) / Double(steps)
                    let rr = r + amplitude * CGFloat(sin(turns * a + t * 4))
                    let point = CGPoint(x: centre.x + rr * cos(a), y: centre.y + rr * sin(a))
                    if s == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(Mono.text.opacity(0.8 * strength)),
                               style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
