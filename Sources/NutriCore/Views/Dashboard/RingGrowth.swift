import SwiftUI

/// The calorie ring's scene, drawn in the same white line art as the tiles' drawings and matched to the session's
/// backdrop. Every scene shows something, and it plays each time Home comes into view:
///
/// • Forest — shrubs stand round the ring's outer edge. Each is a small bud until the arc reaches it, then sprouts
///   and keeps growing until the target is met, when they're all full grown.
/// • Desert — saguaro cacti, the same way.
/// • Ocean — waves swell out from the ring and fall away again (they don't stay).
/// • Fog — wisps of mist drift round the ring and fade (they don't stay either).
/// • Night — stars come out round the ring as the day fills.
///
/// Everything eases in and out, no bounce. Under Reduce Motion the scene appears at its size and the passing
/// effects don't play.
struct RingGrowth: View {
    let progress: Double
    let scene: Backdrop
    /// The ring's diameter and stroke, so the drawings stand on its outer edge.
    let ringSize: CGFloat
    let ringWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pageVisible) private var pageVisible
    @State private var shown: Double = 0
    @State private var pass: Double = 0

    private var outerRadius: CGFloat { ringSize / 2 + ringWidth / 2 + 2 }

    var body: some View {
        Group {
            switch scene {
            case .forest: Plants(progress: shown, count: 12, radius: outerRadius, kind: .shrub)
            case .desert: Plants(progress: shown, count: 9, radius: outerRadius, kind: .cactus)
            case .ocean: Waves(phase: pass, radius: outerRadius)
            case .fog: Mist(phase: pass, radius: outerRadius)
            case .night: Stars(progress: shown, radius: outerRadius)
            }
        }
        .frame(width: ringSize + 150, height: ringSize + 150)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Grows in as Home first shows: after the launch intro if it's still playing, so it isn't hidden under it.
        .onAppear { if !LaunchHandoff.isPlaying { play(from: 0) } }
        .onReceive(NotificationCenter.default.publisher(for: LaunchHandoff.revealing)) { _ in play(from: 0) }
        // Back on Home: grow in again, so the scene is seen.
        .onChange(of: pageVisible) { _, visible in if visible { play(from: 0) } }
        .onChange(of: progress) { _, _ in play(from: shown) }
    }

    /// Grows the plants or stars from `start` to today's progress and plays the passing effects once.
    private func play(from start: Double) {
        if reduceMotion {
            shown = progress
            return
        }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            shown = start
            pass = 0
        }
        // Next frame, so the reset lands first and the change animates from it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: start == 0 ? 1.8 : 1.2)) { shown = progress }
            withAnimation(.easeInOut(duration: 2.6)) { pass = 1 }
        }
    }
}

// MARK: - Plants

private enum PlantKind { case shrub, cactus }

/// Plants evenly round the ring, starting at the top and going clockwise like the arc. Each is a bud until the arc
/// passes it, then sprouts and keeps growing until the ring is full.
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
                let angle = -Double.pi / 2 + 2 * Double.pi * start
                let base = CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
                var local = context
                local.translateBy(x: base.x, y: base.y)
                // Stand it on the ring, pointing outwards, growing from its base.
                local.rotate(by: .radians(angle + .pi / 2))

                guard progress > start else {
                    // Not reached yet: a small bud, waiting.
                    local.scaleBy(x: 1.5, y: 1.5)
                    local.stroke(Self.bud(), with: .color(Mono.text.opacity(0.6)),
                                 style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                    continue
                }
                // Drawn in stroke by stroke just after the arc reaches it, then growing from 45% to full size
                // until the ring is complete.
                let drawn = min(1, (progress - start) / 0.05)
                let grow = 0.45 + 0.55 * min(1, (progress - start) / max(0.0001, 1 - start))
                local.scaleBy(x: grow, y: grow)
                let height: CGFloat = (kind == .shrub ? 36 : 38) * (0.85 + 0.3 * CGFloat((i * 37) % 10) / 10)
                let path = kind == .shrub ? Self.shrub(height: height, seed: i) : Self.cactus(height: height, seed: i)
                local.stroke(path.trimmedPath(from: 0, to: drawn), with: .color(Mono.text.opacity(0.95)),
                             style: StrokeStyle(lineWidth: 1.7 / grow, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// A short stem with two tiny leaves.
    static func bud() -> Path {
        var p = Path()
        p.move(to: .zero)
        p.addLine(to: CGPoint(x: 0, y: -6))
        p.move(to: CGPoint(x: 0, y: -4))
        p.addQuadCurve(to: CGPoint(x: -4, y: -8), control: CGPoint(x: -4, y: -4))
        p.move(to: CGPoint(x: 0, y: -4))
        p.addQuadCurve(to: CGPoint(x: 4, y: -8), control: CGPoint(x: 4, y: -4))
        return p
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

    /// A saguaro: a rounded trunk and one or two arms that turn upwards, with a rib.
    static func cactus(height h: CGFloat, seed: Int) -> Path {
        var p = Path()
        let w = h * 0.16
        p.move(to: CGPoint(x: -w, y: 0))
        p.addLine(to: CGPoint(x: -w, y: -h + w))
        p.addArc(center: CGPoint(x: 0, y: -h + w), radius: w, startAngle: .degrees(180), endAngle: .degrees(0),
                 clockwise: false)
        p.addLine(to: CGPoint(x: w, y: 0))
        func arm(_ side: CGFloat, at t: CGFloat, length: CGFloat) {
            let y = -h * t
            p.move(to: CGPoint(x: side * w, y: y))
            p.addLine(to: CGPoint(x: side * (w + length), y: y))
            p.addQuadCurve(to: CGPoint(x: side * (w + length + w * 0.6), y: y - h * 0.28),
                           control: CGPoint(x: side * (w + length + w * 0.7), y: y))
        }
        arm(-1, at: 0.42, length: h * 0.12)
        if seed % 3 != 0 { arm(1, at: 0.58, length: h * 0.1) }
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
                let strength = sin(Double.pi * t)   // up and back down
                let r = radius + 4 + CGFloat(t) * 26
                let amplitude = 3.4 * CGFloat(strength)
                let turns = 14.0 + Double(k) * 3
                var path = Path()
                for s in 0...180 {
                    let a = 2 * Double.pi * Double(s) / 180
                    let rr = r + amplitude * CGFloat(sin(turns * a + t * 4))
                    let point = CGPoint(x: centre.x + rr * cos(a), y: centre.y + rr * sin(a))
                    if s == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(Mono.text.opacity(0.85 * strength)),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

// MARK: - Mist

/// Soft arcs of mist that drift a little way round the ring while they fade in and out. `phase` runs 0 → 1.
private struct Mist: View, Animatable {
    var phase: Double
    let radius: CGFloat

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            guard phase > 0, phase < 1 else { return }
            let strength = sin(Double.pi * phase)
            for k in 0..<5 {
                let start = Double(k) / 5 * 2 * .pi + phase * 0.6
                let r = radius + 8 + CGFloat(k % 3) * 9
                var path = Path()
                path.addArc(center: centre, radius: r, startAngle: .radians(start),
                            endAngle: .radians(start + 0.55 + Double(k % 2) * 0.25), clockwise: false)
                context.stroke(path, with: .color(Mono.text.opacity(0.6 * strength)),
                               style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: k % 2 == 0 ? [] : [10, 6]))
            }
        }
    }
}

// MARK: - Stars

/// Small four-pointed stars round the ring, one coming out as the arc reaches it (faint pin-pricks before).
private struct Stars: View, Animatable {
    var progress: Double
    let radius: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let count = 14
            for i in 0..<count {
                let start = (Double(i) + 0.35) / Double(count)
                let angle = -Double.pi / 2 + 2 * Double.pi * start
                let r = radius + 10 + CGFloat((i * 53) % 4) * 7
                let at = CGPoint(x: centre.x + r * cos(angle), y: centre.y + r * sin(angle))
                let lit = min(1, max(0, (progress - start) / 0.06))
                let s = 2 + 5 * CGFloat(lit) * (0.8 + 0.4 * CGFloat((i * 31) % 5) / 5)
                var star = Path()
                star.move(to: CGPoint(x: at.x, y: at.y - s))
                star.addQuadCurve(to: CGPoint(x: at.x + s, y: at.y), control: at)
                star.addQuadCurve(to: CGPoint(x: at.x, y: at.y + s), control: at)
                star.addQuadCurve(to: CGPoint(x: at.x - s, y: at.y), control: at)
                star.addQuadCurve(to: CGPoint(x: at.x, y: at.y - s), control: at)
                context.stroke(star, with: .color(Mono.text.opacity(0.3 + 0.65 * lit)),
                               style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            }
        }
    }
}
