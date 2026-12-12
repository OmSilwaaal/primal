import SwiftUI

// MARK: - Home layout

/// Home's tiles, in the order they show. Touch and hold any tile to rearrange them, as on the iPhone's Home Screen:
/// tiles jiggle, and a tile you drag snaps from slot to slot (it can't be dropped anywhere else, and what's inside a
/// tile never moves). The header with the date stays on top. Settings → Home layout puts the original order back.
enum HomeSection: String, CaseIterable, Identifiable {
    case ask, dates, calories, addFood, waterSun, meals

    var id: String { rawValue }

    /// Spoken by VoiceOver while rearranging.
    var name: String {
        switch self {
        case .ask: String(localized: "Ask")
        case .dates: String(localized: "Dates")
        case .calories: String(localized: "Calories")
        case .addFood: String(localized: "Add food")
        case .waterSun: String(localized: "Water and sun")
        case .meals: String(localized: "Meals")
        }
    }
}

enum HomeLayout {
    static let storageKey = "homeLayout"
    /// The original order: Add food sits right under the calorie ring.
    static let standard: [HomeSection] = [.ask, .dates, .calories, .addFood, .waterSun, .meals]

    /// The saved order, keeping every tile exactly once even if the app gained or lost one since it was saved.
    static func order(from stored: String) -> [HomeSection] {
        var seen = Set<HomeSection>()
        var order = stored.split(separator: ",").compactMap { HomeSection(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        // A tile the saved order doesn't have (one added since) goes right after the tile it follows in the
        // standard order: Add food lands under the calorie ring however Home was arranged.
        for (i, section) in standard.enumerated() where !seen.contains(section) {
            let after = i > 0 ? order.firstIndex(of: standard[i - 1]).map { $0 + 1 } : nil
            order.insert(section, at: after ?? 0)
            seen.insert(section)
        }
        return order
    }

    static func encode(_ order: [HomeSection]) -> String { order.map(\.rawValue).joined(separator: ",") }

    static var isCustomised: Bool {
        order(from: UserDefaults.standard.string(forKey: storageKey) ?? "") != standard
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: storageKey) }
}

// MARK: - Jiggle

extension View {
    /// The Home Screen's edit-mode wobble: a small, quick rock from side to side, each tile slightly out of step
    /// with its neighbours. Eases in and out; still under Reduce Motion.
    func jiggle(_ active: Bool, seed: Int) -> some View { modifier(Jiggle(active: active, seed: seed)) }
}

private struct Jiggle: ViewModifier {
    let active: Bool
    let seed: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = false

    /// Wide tiles rock by less than an app icon, so the edges move about as much.
    private var angle: Double { 0.55 + Double(seed % 3) * 0.08 }
    private var period: Double { 0.13 + Double(seed % 4) * 0.012 }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(active && !reduceMotion ? (tilt ? angle : -angle) : 0))
            .offset(y: active && !reduceMotion ? (tilt ? 0.6 : -0.6) : 0)
            .onChange(of: active, initial: true) { _, on in
                guard on, !reduceMotion else {
                    withAnimation(Motion.small) { tilt = false }
                    return
                }
                // Start each tile a little later than the last, so they never rock in unison.
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(seed % 5) * 0.03) {
                    withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) { tilt = true }
                }
            }
    }
}

// MARK: - Frames

struct HomeSectionFrames: PreferenceKey {
    static let defaultValue: [HomeSection: CGRect] = [:]
    static func reduce(value: inout [HomeSection: CGRect], nextValue: () -> [HomeSection: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - Edit bar

/// Over Home while rearranging: what to do, and Done.
struct HomeEditBar: View {
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.draw").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                .accessibilityHidden(true)
            Text("Hold and drag a tile to move it").font(.ui(size: 14, weight: .medium)).foregroundColor(Mono.text)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Button("Done", action: onDone)
                .font(.ui(size: 15, weight: .bold))
                .foregroundColor(Mono.onWhite)
                .padding(.horizontal, 16).frame(height: 36)
                .background(Capsule().fill(Mono.text))
                .frame(minHeight: 44)
                .buttonStyle(PressScaleStyle(scale: 0.94))
        }
        .padding(.leading, 18).padding(.trailing, 6)
        .frame(minHeight: 56)
        .vitalisGlass(Capsule(), interactive: false)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
    }
}

// MARK: - Add food bar

/// Right under the calorie ring: search foods, or talk.
struct AddFoodBar: View {
    let onSearch: () -> Void
    let onVoice: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.tap()
                onSearch()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.ui(size: 15, weight: .bold)).foregroundColor(Mono.onWhite)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Mono.text))
                    Text("Add food").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    Text("Search or scan").font(.ui(size: 14)).foregroundColor(Mono.label)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityLabel("Add food")
            .accessibilityHint("Opens food search")

            Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 26)
                .accessibilityHidden(true)

            Button {
                onVoice()
            } label: {
                Image(systemName: "mic").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    .frame(width: 54, height: 54)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel("Talk to add food")
            .accessibilityHint("Opens food search and starts listening")
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .vitalisGlass(Capsule(), interactive: true)
    }
}
