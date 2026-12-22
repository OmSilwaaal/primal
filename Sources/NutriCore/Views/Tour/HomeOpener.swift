import SwiftUI

/// First light: how the app opens for someone new, once they've chosen the tour or not. On the launch screen's ink a
/// horizon draws itself out from the middle, a sun rises over it line by line with water below; then the ink parts
/// along the horizon and the app is behind it. About two seconds, once. Reduce Motion gets a short fade.
struct HomeOpener: View {
    /// The ink covers everything: what's behind can change unseen.
    let covered: () -> Void
    let finished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ink = false
    @State private var horizon: CGFloat = 0
    @State private var sun: CGFloat = 0
    @State private var rays: CGFloat = 0
    @State private var water: CGFloat = 0
    @State private var parted = false

    private static let line = Color(hex: "#F2F1EC")
    private static let ground = Color(red: 10 / 255, green: 11 / 255, blue: 10 / 255)
    private let stroke = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.height / 2
            VStack(spacing: 0) {
                Self.ground
                    .overlay(alignment: .bottom) { sky.frame(width: 240, height: 130) }
                    .overlay(alignment: .bottom) { edge }
                    .frame(height: half).clipped()
                    .offset(y: parted ? -half - 4 : 0)
                Self.ground
                    .overlay(alignment: .top) { waves.frame(width: 240, height: 70).padding(.top, 14) }
                    .overlay(alignment: .top) { edge }
                    .frame(height: half).clipped()
                    .offset(y: parted ? half + 4 : 0)
            }
        }
        .ignoresSafeArea()
        .opacity(ink ? 1 : 0)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
        .task { await play() }
    }

    /// The horizon, one on each half so it parts with them.
    private var edge: some View {
        Capsule().fill(Self.line).frame(height: 1.6).scaleEffect(x: horizon, anchor: .center)
    }

    private var sky: some View {
        ZStack {
            // The sun comes up from behind the horizon (this half is clipped there).
            Circle().stroke(Self.line, style: stroke).frame(width: 92, height: 92)
                .offset(y: 65 + 48 * (1 - sun))
                .opacity(sun > 0 ? 1 : 0)
            ForEach(0..<7, id: \.self) { i in
                SunRay(angle: .degrees(180 + 22.5 * Double(i + 1)))
                    .trim(from: 0, to: rays)
                    .stroke(Self.line, style: stroke)
                    .opacity(rays > 0 ? 1 : 0)
                    .animation(.smooth(duration: 0.45).delay(0.035 * Double(abs(i - 3))), value: rays)
            }
        }
    }

    private var waves: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { i in
                OpenerWave()
                    .trim(from: 0.5 - water / 2, to: 0.5 + water / 2)
                    .stroke(Self.line.opacity(0.85 - 0.25 * Double(i)), style: stroke)
                    .frame(width: 150 - 38 * CGFloat(i), height: 8)
                    .opacity(water > 0 ? 1 : 0)
                    .animation(.smooth(duration: 0.55).delay(0.08 * Double(i)), value: water)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func play() async {
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        withAnimation(.easeInOut(duration: 0.28)) { ink = true }
        await wait(300)
        covered()
        if reduceMotion {
            await wait(200)
            withAnimation(.easeInOut(duration: 0.35)) { ink = false }
            await wait(360)
            finished()
            return
        }
        withAnimation(.smooth(duration: 0.7)) { horizon = 1 }
        await wait(220)
        withAnimation(.smooth(duration: 0.85)) { sun = 1 }
        water = 1
        await wait(430)
        rays = 1
        await wait(720)
        Haptics.tap()
        withAnimation(.timingCurve(0.65, 0, 0.2, 1, duration: 0.75)) { parted = true }
        await wait(760)
        finished()
    }
}

/// One ray, outwards from just off the sun, whose centre is at the bottom middle.
private struct SunRay: Shape {
    let angle: Angle
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.maxY), x = cos(angle.radians), y = sin(angle.radians)
        var p = Path()
        p.move(to: CGPoint(x: c.x + 60 * x, y: c.y + 60 * y))
        p.addLine(to: CGPoint(x: c.x + 84 * x, y: c.y + 84 * y))
        return p
    }
}

private struct OpenerWave: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0...48 {
            let t = CGFloat(i) / 48
            let point = CGPoint(x: rect.minX + rect.width * t, y: rect.midY + rect.height / 2 * sin(t * 4 * .pi))
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        return p
    }
}
