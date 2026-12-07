import SwiftUI
import MapKit

// PROTOTYPE (branch map-foodshed-prototype): you on the map as the Algiz rune. Distance rings, their labels and a
// supply line to the open place were tried here too and taken out as distracting.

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
