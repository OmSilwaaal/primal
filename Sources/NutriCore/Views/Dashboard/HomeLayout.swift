import SwiftUI
import SwiftData

// MARK: - Home layout

/// Home's tiles, in the order they show. Touch and hold any tile to rearrange them, as on the iPhone's Home Screen:
/// the tile lifts and follows your finger, and the others glide from slot to slot out of its way (a tile can only go
/// into a slot, and what's inside a tile never moves). Letting go places it and ends rearranging. The header with the
/// date stays on top. Settings → Home layout puts the original order back.
enum HomeSection: String, CaseIterable, Identifiable {
    case dates, calories, addFood, waterSun, goals, meals

    var id: String { rawValue }

    /// Spoken by VoiceOver while rearranging.
    var name: String {
        switch self {
        case .dates: String(localized: "Dates")
        case .calories: String(localized: "Calories")
        case .addFood: String(localized: "Add food")
        case .waterSun: String(localized: "Water and sun")
        case .goals: String(localized: "Goals")
        case .meals: String(localized: "Meals")
        }
    }
}

enum HomeLayout {
    static let storageKey = "homeLayout"
    /// The original order: Add food sits right under the calorie ring.
    static let standard: [HomeSection] = [.dates, .calories, .addFood, .waterSun, .goals, .meals]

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
                        .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                    Text("Search, scan or type").font(.ui(size: 14)).foregroundColor(Mono.label)
                        .lineLimit(1).minimumScaleFactor(0.5)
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

// MARK: - Hold to lift

/// Home's touch-and-hold, done with UIKit's own long-press recogniser on the page's scroll view. iOS then settles
/// scroll versus hold itself, as on the Home Screen: a finger that moves straight away scrolls the page, and one held
/// still for a moment lifts the tile under it, which then follows the finger until it lets go. (A SwiftUI hold-then-
/// drag gesture on each tile took the page's scrolling away from any swipe that started on a tile.)
///
/// Put it behind the tiles' stack, which is where its locations are measured from (the stack's coordinate space).
struct HomeHoldRecognizer: UIViewRepresentable {
    /// Whether a hold at this point may lift something (no: the meals' rows keep their own menu outside editing).
    var canBegin: (CGPoint) -> Bool
    var began: (CGPoint) -> Void
    var moved: (CGPoint) -> Void
    var ended: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.coordinator = context.coordinator
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.anchor = view
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// Finds the scroll view it sits in once it's on screen, and puts the recogniser on it.
    final class AnchorView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { coordinator?.detach(); return }
            var view = superview
            while let v = view, !(v is UIScrollView) { view = v.superview }
            if let scroll = view as? UIScrollView { coordinator?.attach(to: scroll) }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HomeHoldRecognizer?
        weak var anchor: UIView?
        private weak var scrollView: UIScrollView?
        private lazy var press: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            press.minimumPressDuration = 0.35
            press.allowableMovement = 10
            press.delegate = self
            return press
        }()

        func attach(to scroll: UIScrollView) {
            guard scrollView !== scroll else { return }
            detach()
            scroll.addGestureRecognizer(press)
            scrollView = scroll
        }

        func detach() {
            scrollView?.removeGestureRecognizer(press)
            scrollView = nil
        }

        @objc private func handle(_ press: UILongPressGestureRecognizer) {
            guard let anchor, let parent else { return }
            let point = press.location(in: anchor)
            switch press.state {
            case .began:
                // Hold the page still while the tile is carried (SwiftUI's own scrollDisabled lands a frame later).
                scrollView?.isScrollEnabled = false
                parent.began(point)
            case .changed:
                parent.moved(point)
            default:
                scrollView?.isScrollEnabled = true
                parent.ended()
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let anchor, let parent else { return false }
            // Not while the page is still coasting from a flick: that touch is stopping it.
            if let scroll = scrollView, scroll.isDecelerating || scroll.isDragging { return false }
            return parent.canBegin(gesture.location(in: anchor))
        }

        /// The page's own touches (buttons, the scroll, the dates' wheel) carry on alongside until the hold lands.
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

// MARK: - Carrying a tile

/// Where the carried tile's centre is, in the tiles' stack, and where on it the finger took hold. Observable on its
/// own, so moving it redraws only the carried tile (see `LiftOffset`).
@Observable final class HomeDrag {
    var centre: CGFloat = 0
    var grab: CGFloat?
}

/// Puts the carried tile under the finger. Only a lifted tile reads the position, so only it follows each move.
struct LiftOffset: ViewModifier {
    let drag: HomeDrag
    let lifted: Bool
    let slotCentre: CGFloat

    func body(content: Content) -> some View {
        content.offset(y: lifted ? drag.centre - slotCentre : 0)
    }
}

// MARK: - Caches

/// Goes up each time meals are saved, so a cache can tell it's stale without re-reading every meal. (Adding or
/// removing a meal also changes the count; edits go through `MealLogger`, which saves straight away.)
@MainActor enum MealLogVersion {
    private(set) static var value = 0
    private static var observer: NSObjectProtocol?

    /// Starts listening (once; called from the app's start and before any cache is read).
    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { value &+= 1 }
        }
    }

    /// Marks the log changed (for tests, and for changes that skip a save).
    static func bump() { value &+= 1 }
}

/// The selected day's meals, kept until the day, the number of meals or a save changes. Home redraws often (a
/// toast, the weather, a tile animating), and finding the day's meals meant reading every meal logged.
@MainActor final class HomeDayMemo {
    private var key: (day: Date, count: Int, version: Int)?
    private var cached: [MealEntry] = []

    func meals(on day: Date, from all: [MealEntry]) -> [MealEntry] {
        MealLogVersion.start()
        let range = DashboardView.dayRange(day)
        if let key, key.day == range.lowerBound, key.count == all.count, key.version == MealLogVersion.value {
            return cached
        }
        cached = all.filter { range.contains($0.date) }
        key = (range.lowerBound, all.count, MealLogVersion.value)
        return cached
    }
}
