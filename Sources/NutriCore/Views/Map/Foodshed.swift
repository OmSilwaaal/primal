import SwiftUI
import MapKit

// PROTOTYPE (branch map-foodshed-prototype): the map as your foodshed — the distances food can travel by foot, bike
// and car marked around you (labels only; drawn rings and a supply line were tried and found distracting), and the
// Algiz rune as you.

/// A distance from you worth marking: "10 KM · A BIKE RIDE".
struct FoodshedRing: Identifiable {
    let km: Double
    let label: String
    var id: Double { km }
}

extension PlaceKind {
    /// Farms are a drive out; shops and markets are local.
    var rings: [FoodshedRing] {
        let marks: [(Double, String)] = self == .farm
            ? [(10, "A BIKE RIDE"), (25, "A SHORT DRIVE"), (50, "A DAY TRIP")]
            : [(2, "A WALK"), (5, "A BIKE RIDE"), (20, "A SHORT DRIVE")]
        return marks.map { FoodshedRing(km: $0.0, label: $0.1) }
    }
}

enum Foodshed {
    /// The point on the ring `km` from `center` at `bearing` degrees (0 = north, clockwise).
    static func point(from center: CLLocationCoordinate2D, km: Double, bearing: Double) -> CLLocationCoordinate2D {
        let b = bearing * .pi / 180, m = km * 1000
        return CLLocationCoordinate2D(latitude: center.latitude + m * cos(b) / 111_320,
                                      longitude: center.longitude + m * sin(b) / (111_320 * cos(center.latitude * .pi / 180)))
    }

    /// Where a ring's label sits: the top of the ring if that's clear, otherwise the nearest spot round the ring where
    /// the label covers no pin and stays on screen. Worked out in screen points, since a pin's width on the ground
    /// depends on the zoom. Nil if there's no such spot (zoom out and it appears), and
    /// nil until the map has reported what it shows.
    static func labelPoint(around center: CLLocationCoordinate2D, ring: FoodshedRing, avoiding pins: [CLLocationCoordinate2D],
                           region: MKCoordinateRegion?, size: CGSize) -> CLLocationCoordinate2D? {
        guard let region, size.width > 0, region.span.longitudeDelta > 0, region.span.latitudeDelta > 0 else { return nil }
        func screen(_ c: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(x: (c.longitude - region.center.longitude) / region.span.longitudeDelta * size.width + size.width / 2,
                    y: (region.center.latitude - c.latitude) / region.span.latitudeDelta * size.height + size.height / 2)
        }
        // The label chip (mono 9 pt with tracking, ~6.6 pt a character) and a distance pin (sits above its point).
        let label = CGSize(width: CGFloat(labelText(ring).count) * 6.6 + 16, height: 20)
        let pinSize = CGSize(width: 104, height: 34)
        let pinBoxes = pins.map { p -> CGRect in
            let s = screen(p)
            return CGRect(x: s.x - pinSize.width / 2, y: s.y - pinSize.height, width: pinSize.width, height: pinSize.height)
                .insetBy(dx: -6, dy: -4)
        }
        // Clear of the header at the top and the category wheel and tab bar at the bottom.
        let usable = CGRect(x: 8, y: 150, width: size.width - 16, height: max(0, size.height - 150 - 260))
        let bearings: [Double] = [0] + stride(from: 10.0, through: 180, by: 10).flatMap { [-$0, $0] }
        for bearing in bearings {
            let c = point(from: center, km: ring.km, bearing: bearing)
            let s = screen(c)
            let box = CGRect(x: s.x - label.width / 2, y: s.y - label.height / 2, width: label.width, height: label.height)
            if usable.contains(box) && !pinBoxes.contains(where: { $0.intersects(box) }) { return c }
        }
        return nil
    }

    /// Whether two regions are the same view, give or take a pixel's worth of drift.
    static func same(_ a: MKCoordinateRegion?, _ b: MKCoordinateRegion) -> Bool {
        guard let a else { return false }
        let tol = b.span.latitudeDelta / 1000
        return abs(a.center.latitude - b.center.latitude) < tol && abs(a.center.longitude - b.center.longitude) < tol
            && abs(a.span.latitudeDelta - b.span.latitudeDelta) < tol && abs(a.span.longitudeDelta - b.span.longitudeDelta) < tol
    }

    /// "10 KM · A BIKE RIDE", "2 KM · A WALK".
    static func labelText(_ ring: FoodshedRing) -> String {
        let km = ring.km.rounded() == ring.km ? "\(Int(ring.km))" : String(format: "%.1f", ring.km)
        return "\(km) KM · \(ring.label)"
    }
}

/// The ring's label: small mono caps on a dark chip, so it reads over streets and over satellite.
struct FoodshedLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.mono(9, .semibold)).tracking(1.2)
            .foregroundColor(.ncPrimary.opacity(0.85))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color.ncBg.opacity(0.78)))
            .overlay(Capsule().strokeBorder(Color.ncPrimary.opacity(0.35), lineWidth: 0.6))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// Camera frames, observed only by `RuneOverlay`.
@Observable final class CameraTick { var frame = 0 }

/// The rune at your spot on screen, moved with every camera frame.
struct RuneOverlay: View {
    let proxy: MapProxy
    let coordinate: CLLocationCoordinate2D
    let tick: CameraTick

    var body: some View {
        let _ = tick.frame
        if let at = proxy.convert(coordinate, to: .local) {
            RuneMarker().position(at).allowsHitTesting(false)
        }
    }
}

/// You, as the Algiz rune: a dark disc with a hairline edge and a slow outward pulse (still when Reduce Motion is on).
struct RuneMarker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle().stroke(Color.ncPrimary.opacity(pulse ? 0 : 0.55), lineWidth: 1)
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 2.1 : 1)
            }
            Circle().fill(Color.ncBg).frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(Color.ncPrimary, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            AlgizMark().fill(Color.ncPrimary).frame(width: 13, height: 17)
        }
        .frame(width: 72, height: 72)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 2.6).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Your location")
    }
}
