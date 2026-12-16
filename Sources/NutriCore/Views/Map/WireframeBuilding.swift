import SwiftUI

/// A small white wireframe of the kind of place you've zoomed into, turning slowly and bobbing a little, like a
/// model on a turntable: a barn and silo for a farm, a shop with an awning for a butcher, a market stall's canopy,
/// a greenhouse for an organic shop. Drawn in the same thin white line as the app's line art. Under Reduce Motion it
/// holds still at a three-quarter view.
///
/// Drawn as shapes that SwiftUI animates itself (one steady turn every 14 s, repeating), not with a timeline and a
/// canvas: those don't draw inside a map pin, which is where this lives.
struct WireframeBuilding: View {
    let kind: PlaceKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turn: Double = 0

    var body: some View {
        ZStack {
            WireframeShape(lines: Self.ground, turn: reduceMotion ? 0.1 : turn, still: reduceMotion, bobs: false)
                .stroke(Mono.text.opacity(0.25), lineWidth: 1)
            WireframeShape(lines: Self.model(kind), turn: reduceMotion ? 0.1 : turn, still: reduceMotion, bobs: true)
                .stroke(Mono.text.opacity(0.92), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        }
        .onAppear {
            guard !reduceMotion else { return }
            turn = 0
            withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) { turn = 1 }
        }
        .accessibilityHidden(true)
    }

    /// The ground: a faint ring the model turns on.
    private static let ground: [Line] = [(0...48).map { s in
        let a = Double(s) / 48 * 2 * .pi
        return SIMD3(cos(a) * 1.25, -0.0001, sin(a) * 1.25)
    }]

    // MARK: Models

    /// Polylines in model space: x and z across the ground (about −1…1), y up.
    private typealias Line = [SIMD3<Double>]

    private static func box(_ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ h: Double) -> [Line] {
        let b = [SIMD3(x0, 0, z0), SIMD3(x1, 0, z0), SIMD3(x1, 0, z1), SIMD3(x0, 0, z1)]
        let t = b.map { SIMD3($0.x, h, $0.z) }
        return [b + [b[0]], t + [t[0]]] + (0..<4).map { [b[$0], t[$0]] }
    }

    /// A pitched roof along x, eaves at `h`, ridge at `ridge`.
    private static func gable(_ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ h: Double, _ ridge: Double) -> [Line] {
        let zm = (z0 + z1) / 2
        return [
            [SIMD3(x0, h, z0), SIMD3(x0, ridge, zm), SIMD3(x0, h, z1)],
            [SIMD3(x1, h, z0), SIMD3(x1, ridge, zm), SIMD3(x1, h, z1)],
            [SIMD3(x0, ridge, zm), SIMD3(x1, ridge, zm)],
        ]
    }

    private static func cylinder(x: Double, z: Double, r: Double, h: Double, dome: Bool) -> [Line] {
        func ring(_ y: Double, _ radius: Double) -> Line {
            (0...20).map { i in
                let a = Double(i) / 20 * 2 * .pi
                return SIMD3(x + cos(a) * radius, y, z + sin(a) * radius)
            }
        }
        var lines = [ring(0, r), ring(h, r)]
        lines += stride(from: 0.0, to: 2 * .pi, by: .pi / 2).map { a in
            [SIMD3(x + cos(a) * r, 0, z + sin(a) * r), SIMD3(x + cos(a) * r, h, z + sin(a) * r)]
        }
        if dome {
            lines += [ring(h + r * 0.45, r * 0.7)]
            lines += stride(from: 0.0, to: 2 * .pi, by: .pi / 2).map { a in
                [SIMD3(x + cos(a) * r, h, z + sin(a) * r), SIMD3(x + cos(a) * r * 0.7, h + r * 0.45, z + sin(a) * r * 0.7),
                 SIMD3(x, h + r * 0.7, z)]
            }
        }
        return lines
    }

    private static func model(_ kind: PlaceKind) -> [Line] {
        switch kind {
        case .farm:
            // A barn with a pitched roof and a big door, and a silo beside it.
            var m = box(-0.85, 0.35, -0.5, 0.5, 0.6) + gable(-0.85, 0.35, -0.5, 0.5, 0.6, 1.0)
            m += [[SIMD3(-0.45, 0, 0.5), SIMD3(-0.45, 0.42, 0.5), SIMD3(-0.05, 0.42, 0.5), SIMD3(-0.05, 0, 0.5)],
                  [SIMD3(-0.45, 0.42, 0.5), SIMD3(-0.05, 0, 0.5)], [SIMD3(-0.05, 0.42, 0.5), SIMD3(-0.45, 0, 0.5)]]
            m += cylinder(x: 0.72, z: 0, r: 0.24, h: 1.05, dome: true)
            return m
        case .butcher:
            // A shop with a flat roof, a shop window and a sloped awning.
            var m = box(-0.8, 0.8, -0.45, 0.45, 0.85)
            m += [[SIMD3(-0.8, 0.95, 0.45), SIMD3(0.8, 0.95, 0.45)],   // parapet sign
                  [SIMD3(-0.8, 0.85, 0.45), SIMD3(-0.8, 0.95, 0.45)], [SIMD3(0.8, 0.85, 0.45), SIMD3(0.8, 0.95, 0.45)]]
            m += [[SIMD3(-0.7, 0.62, 0.45), SIMD3(-0.7, 0.62, 0.8), SIMD3(0.7, 0.62, 0.8), SIMD3(0.7, 0.62, 0.45)],
                  [SIMD3(-0.7, 0.62, 0.8), SIMD3(-0.7, 0.55, 0.8)], [SIMD3(0.7, 0.62, 0.8), SIMD3(0.7, 0.55, 0.8)],
                  [SIMD3(-0.2, 0.62, 0.8), SIMD3(-0.2, 0.55, 0.8)], [SIMD3(0.25, 0.62, 0.8), SIMD3(0.25, 0.55, 0.8)]]
            m += [[SIMD3(-0.6, 0.15, 0.45), SIMD3(-0.6, 0.5, 0.45), SIMD3(0.05, 0.5, 0.45), SIMD3(0.05, 0.15, 0.45),
                   SIMD3(-0.6, 0.15, 0.45)],
                  [SIMD3(0.25, 0, 0.45), SIMD3(0.25, 0.5, 0.45), SIMD3(0.6, 0.5, 0.45), SIMD3(0.6, 0, 0.45)]]
            return m
        case .market:
            // Two stalls with peaked canopies on poles, and a counter in each.
            var m: [Line] = []
            for (cx, cz) in [(-0.5, 0.15), (0.5, -0.15)] as [(Double, Double)] {
                let r = 0.42
                let corners = [SIMD3(cx - r, 0.7, cz - r), SIMD3(cx + r, 0.7, cz - r), SIMD3(cx + r, 0.7, cz + r),
                               SIMD3(cx - r, 0.7, cz + r)]
                m += corners.map { [SIMD3($0.x, 0, $0.z), $0] }
                m += [corners + [corners[0]]]
                m += corners.map { [$0, SIMD3(cx, 1.05, cz)] }
                m += box(cx - r * 0.85, cx + r * 0.85, cz - 0.1, cz + 0.1, 0.32)
            }
            return m
        case .organic:
            // A greenhouse: arched ribs along its length, joined by lines along the top.
            var m: [Line] = []
            let ribs = stride(from: -0.9, through: 0.9, by: 0.3).map { x -> Line in
                (0...12).map { i in
                    let a = Double(i) / 12 * .pi
                    return SIMD3(x, sin(a) * 0.75, cos(a) * 0.55)
                }
            }
            m += ribs
            for i in stride(from: 0, through: 12, by: 3) {
                m.append(ribs.map { $0[i] })
            }
            // A sprout at the door.
            m += [[SIMD3(-1.1, 0, 0.2), SIMD3(-1.1, 0.3, 0.2)],
                  [SIMD3(-1.1, 0.2, 0.2), SIMD3(-1.22, 0.3, 0.2)], [SIMD3(-1.1, 0.25, 0.2), SIMD3(-0.98, 0.34, 0.2)]]
            return m
        }
    }
}

/// Model-space polylines seen from a camera that circles them: `turn` runs 0 → 1 for one full turn. The gentle bob
/// and nod go with the turn (three bobs and two nods a turn), so it loops without a seam.
private struct WireframeShape: Shape {
    let lines: [[SIMD3<Double>]]
    var turn: Double
    let still: Bool
    /// The model bobs; the ground it turns on stays put.
    let bobs: Bool

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let yaw = still ? 0.6 : turn * 2 * .pi
        let bob = still || !bobs ? 0 : sin(yaw * 3) * 0.05
        let pitch = 0.42 + (still ? 0 : sin(yaw * 2) * 0.04)
        let scale = min(rect.width, rect.height) * 0.36
        let centre = CGPoint(x: rect.midX, y: rect.midY + scale * 0.25)

        func project(_ p: SIMD3<Double>) -> CGPoint {
            // Turn about the vertical axis, then tip towards the viewer.
            let x1 = p.x * cos(yaw) + p.z * sin(yaw)
            let z1 = -p.x * sin(yaw) + p.z * cos(yaw)
            let y1 = p.y + bob
            let y2 = y1 * cos(pitch) - z1 * sin(pitch)
            let z2 = y1 * sin(pitch) + z1 * cos(pitch)
            let perspective = 3.2 / (3.2 + z2)
            return CGPoint(x: centre.x + x1 * scale * perspective, y: centre.y - y2 * scale * perspective)
        }

        var path = Path()
        for line in lines {
            guard let first = line.first else { continue }
            path.move(to: project(first))
            for p in line.dropFirst() { path.addLine(to: project(p)) }
        }
        return path
    }
}
