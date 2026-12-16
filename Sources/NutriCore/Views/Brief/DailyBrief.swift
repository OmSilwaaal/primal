import SwiftUI
import SwiftData

// MARK: - The daily brief
//
// The opener: after the launch animation, the ᛉ glides up into the brief's header and the day's brief rises in
// beneath it: today's focus, the week explained, the nutrients missed, and the week's awards with a trophy that
// moves with the phone. Swipe sideways between them; swipe up anywhere and the whole brief lifts away under the
// finger, carrying on at the finger's speed, while Home fades in behind it.
//
// Smoothness: the drag only ever writes to `BriefMotion`, which is read by two small modifiers (the brief's lift and
// pager offset, and Home's fade). Nothing else re-renders while a finger is down, and the brief's pages are laid out
// once.

/// The brief's moving parts, read only by the modifiers that draw them.
@MainActor @Observable final class BriefMotion {
    static let shared = BriefMotion()
    /// 0 = the brief covering the screen, 1 = lifted off the top. Slightly negative while pulled down (resisting).
    var lift: CGFloat = 0
    /// The pager's sideways drag, in points.
    var pagerDrag: CGFloat = 0
}

enum DailyBriefGate {
    /// Demo: the brief opens on every launch. Set to false to show it once a day.
    static let showsEveryLaunch = true
    private static var claimed = false
    private static let lastShownKey = "dailyBriefLastShown"

    /// Whether this launch should open with the brief; true at most once per launch.
    @MainActor static func claim() -> Bool {
        guard !claimed else { return false }
        claimed = true
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-showBrief") { return true }
        // UI tests drive the tabs directly.
        if args.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
        #endif
        let today = Calendar.current.startOfDay(for: .now)
        let last = UserDefaults.standard.object(forKey: lastShownKey) as? Date ?? .distantPast
        UserDefaults.standard.set(today, forKey: lastShownKey)
        return showsEveryLaunch || last < today
    }
}

extension View {
    /// Home under the brief: hidden while the brief covers it, fading and settling in as the brief lifts away. The
    /// same two modifiers whether or not the brief is up, so nothing under it is ever rebuilt.
    func revealedByBrief(_ active: Bool) -> some View {
        modifier(BriefReveal(active: active))
    }
}

private struct BriefReveal: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        let p = active ? min(1, max(0, BriefMotion.shared.lift)) : 1
        // Fades in over the middle of the lift, so it's fully there by the time the brief has gone.
        let fade = min(1, max(0, (p - 0.08) / 0.62))
        content
            .opacity(fade)
            .scaleEffect(0.965 + 0.035 * fade)
    }
}

/// The brief, over the whole app. `onFinished` runs once it has lifted off the screen.
struct DailyBrief: View {
    let onFinished: () -> Void

    @Query private var meals: [MealEntry]
    @Query private var profiles: [UserProfile]
    @State private var model: BriefModel?
    /// The entrance: 0 the rune at the launch position, 1 docked in the header with the pages in.
    @State private var docked = false
    @State private var shown = false
    /// Not handed over by the launch animation (it already played): the rune rises in on its own.
    @State private var ownEntrance = false
    @State private var heroVisible = false
    @State private var page = 0
    @State private var axis: DragAxis?
    @State private var dismissing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum DragAxis { case horizontal, vertical }
    static let pageCount = 4

    init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
        // Three weeks: last week's awards, this week so far and food ideas from the log.
        let start = Calendar.current.date(byAdding: .day, value: -22, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start }, sort: \.date)
    }

    var body: some View {
        GeometryReader { geo in
            // Laid out edge to edge (so the rounded lift clips the whole screen), the content kept inside the safe area.
            let insets = geo.safeAreaInsets
            let size = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            ZStack(alignment: .topLeading) {
                BriefBackdrop()

                VStack(spacing: 0) {
                    header
                        .padding(.horizontal, Bento.margin)
                        .padding(.top, 10)
                        .frame(height: 58, alignment: .top)

                    if let model {
                        BriefPager(page: page, width: size.width) {
                            TodayPage(model: model, shown: shown) { turn(to: 3) }.modifier(FitPage())
                            WeekPage(model: model, shown: shown).modifier(FitPage())
                            MissedPage(model: model, shown: shown).modifier(FitPage())
                            AwardsPage(model: model, shown: shown, active: page == 3 && !dismissing).modifier(FitPage())
                        }
                        .frame(maxHeight: .infinity)
                    } else {
                        Spacer()
                    }

                    footer
                        .padding(.bottom, 4)
                }
                .padding(.top, insets.top)
                .padding(.bottom, insets.bottom)

                hero(in: CGRect(x: 0, y: insets.top, width: size.width, height: size.height - insets.top - insets.bottom))
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(drag(height: size.height, width: size.width), including: shown ? .all : .subviews)
            .modifier(BriefLift(height: size.height))
            .ignoresSafeArea()
        }
        .task { await enter() }
        .accessibilityAction(named: "Start your day") { dismiss(velocity: 0) }
    }

    // MARK: Header, hero and footer

    private var greetingDate: String { Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) }

    /// The rune's place in the header is left empty: the hero rune lands in it.
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Color.clear.frame(width: 22, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Avalon · daily brief")
                    .font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                    .foregroundColor(Mono.label)
                Text(greetingDate).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
            }
            .briefRise(shown, order: 0)
            Spacer(minLength: 0)
            Text("\(page + 1) / \(Self.pageCount)")
                .font(.mono(11, .semibold)).foregroundColor(Mono.label)
                .contentTransition(.numericText())
                .animation(Motion.small, value: page)
                .briefRise(shown, order: 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The ᛉ and the wordmark: first exactly where the launch animation left them, then the rune glides up into the
    /// header as the name fades.
    /// `safe`: the safe area, in the brief's (full-screen) coordinates.
    private func hero(in safe: CGRect) -> some View {
        let start = CGPoint(x: safe.midX, y: safe.midY)
        let end = CGPoint(x: Bento.margin + 11, y: safe.minY + 10 + 19)
        let at = docked ? end : start
        return ZStack {
            AlgizMark().fill(Color.ncPrimary)
                .frame(width: 48, height: 62)
                .scaleEffect(docked ? 22 / 48 : 1)
                .position(at)
            Text(verbatim: "AVALON")
                .font(.display(17)).tracking(7)
                .foregroundColor(Color.ncPrimary)
                .opacity(docked ? 0 : 0.92)
                .blur(radius: docked ? 6 : 0)
                .position(x: start.x, y: start.y + 62 - (docked ? 18 : 0))
        }
        .opacity(heroVisible ? 1 : 0)
        .scaleEffect(ownEntrance && !heroVisible ? 0.8 : 1, anchor: .center)
        .blur(radius: ownEntrance && !heroVisible ? 8 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                ForEach(0..<Self.pageCount, id: \.self) { i in
                    Capsule().fill(Color.white.opacity(i == page ? 0.95 : 0.3))
                        .frame(width: i == page ? 20 : 7, height: 7)
                }
            }
            .animation(Motion.small, value: page)
            Button { dismiss(velocity: 0) } label: {
                VStack(spacing: 2) {
                    Image(systemName: "chevron.compact.up").font(.ui(size: 22, weight: .semibold))
                        .phaseAnimator([0.0, -5.0]) { view, y in view.offset(y: reduceMotion ? 0 : y) } animation: { _ in
                            .easeInOut(duration: 0.9)
                        }
                    Text("Swipe up to start your day").font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                }
                .foregroundColor(Mono.label)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start your day")
        }
        .briefRise(shown, order: 6)
    }

    // MARK: Entrance

    private func enter() async {
        BriefMotion.shared.lift = 0
        BriefMotion.shared.pagerDrag = 0
        let cue = LaunchCue.shared
        cue.briefWaiting = true
        // Work out the brief while the launch animation plays.
        let goals = profiles.first.map(NutrientGoals.from) ?? .default
        model = BriefModel.make(meals: meals, goals: goals, profile: profiles.first)

        // Under the launch animation (it plays once per launch, from the app's first frame): show the rune in its spot
        // straight away, under the launch animation's own, and wait for it to finish; this copy then carries on from
        // exactly the same place. If there's no launch animation (it already played), the rune rises in on its own.
        var handedOver = false
        if !cue.finished {
            heroVisible = true
            var waited = 0
            while !cue.started && waited < 80 { try? await Task.sleep(for: .milliseconds(25)); waited += 1 }
            if cue.started {
                while !cue.finished { try? await Task.sleep(for: .milliseconds(16)) }
                handedOver = true
            } else {
                heroVisible = false
            }
        }
        if !handedOver {
            ownEntrance = true
            withAnimation(Motion.page) { heroVisible = true }
            try? await Task.sleep(for: .milliseconds(650))
        }
        cue.briefWaiting = false

        if reduceMotion {
            withAnimation(Motion.page) { docked = true; shown = true }
            return
        }
        // The rune glides up into the header; the brief rises in beneath it, a beat behind.
        withAnimation(.timingCurve(0.45, 0, 0.15, 1, duration: 0.9)) { docked = true }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(Motion.page) { shown = true }
        Haptics.selection()
        #if DEBUG
        await debugTour()
        #endif
    }

    #if DEBUG
    /// `-briefTour`: turns the pages on its own (the same spring a swipe ends with), then lifts the brief away as if
    /// flicked up, for recordings. `-briefPage n` just opens on that page.
    private func debugTour() async {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-briefPage"), i + 1 < args.count, let n = Int(args[i + 1]) {
            page = max(0, min(Self.pageCount - 1, n))
        }
        guard args.contains("-briefTour") else { return }
        for next in 1..<Self.pageCount {
            try? await Task.sleep(for: .seconds(next == Self.pageCount - 1 ? 3.2 : 3.4))
            withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26)) { page = next }
        }
        try? await Task.sleep(for: .seconds(6))
        // A slow drag up, then let go with some speed.
        for step in 1...24 {
            BriefMotion.shared.lift = CGFloat(step) * 0.006
            try? await Task.sleep(for: .milliseconds(16))
        }
        dismiss(velocity: 1.4)
    }
    #endif

    // MARK: Gestures

    private func drag(height: CGFloat, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !dismissing else { return }
                let dx = value.translation.width, dy = value.translation.height
                if axis == nil {
                    axis = abs(dy) > abs(dx) ? .vertical : .horizontal
                }
                let motion = BriefMotion.shared
                switch axis {
                case .vertical:
                    // Up follows the finger exactly; down resists, like pulling a sheet past its rest.
                    motion.lift = dy < 0 ? -dy / height : -rubber(dy, limit: 60) / height
                case .horizontal:
                    let atEdge = (page == 0 && dx > 0) || (page == Self.pageCount - 1 && dx < 0)
                    motion.pagerDrag = atEdge ? rubber(dx, limit: 70) : dx
                case nil: break
                }
            }
            .onEnded { value in
                defer { axis = nil }
                guard !dismissing else { return }
                let motion = BriefMotion.shared
                switch axis {
                case .vertical:
                    let speed = -value.velocity.height   // points per second, upwards positive
                    if motion.lift > 0.22 || (speed > 650 && motion.lift > 0.02) {
                        dismiss(velocity: speed / height)
                    } else {
                        withAnimation(.smooth(duration: 0.45)) { motion.lift = 0 }
                    }
                case .horizontal:
                    let dx = value.translation.width, flick = value.velocity.width
                    var target = page
                    if dx < -width * 0.25 || flick < -500 { target = min(page + 1, Self.pageCount - 1) }
                    if dx > width * 0.25 || flick > 500 { target = max(page - 1, 0) }
                    if target != page { Haptics.selection() }
                    // Carry on at the finger's speed: the spring's starting velocity, as a share of the distance left.
                    let remaining = CGFloat(page - target) * width - motion.pagerDrag
                    let v = abs(remaining) > 1 ? flick / remaining : 0
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26, initialVelocity: v)) {
                        page = target
                        motion.pagerDrag = 0
                    }
                case nil: break
                }
            }
    }

    /// To a page by a tap (the awards teaser), on the same spring as a swipe.
    private func turn(to target: Int) {
        Haptics.selection()
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26)) { page = target }
    }

    /// A drag that resists more the further it goes, never past `limit`.
    private func rubber(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let sign: CGFloat = x < 0 ? -1 : 1
        return sign * limit * (1 - 1 / (abs(x) / limit * 0.55 + 1))
    }

    /// Lifts the brief off the top at `velocity` (screen heights a second) and lets Home take over.
    private func dismiss(velocity: CGFloat) {
        guard !dismissing, shown else { return }
        dismissing = true
        Haptics.tap()
        let motion = BriefMotion.shared
        let animation: Animation
        if reduceMotion {
            animation = .easeInOut(duration: 0.35)
        } else {
            // Critically damped (no bounce), starting at the finger's speed so the lift never stalls or jumps.
            let remaining = max(0.05, 1 - motion.lift)
            animation = .interpolatingSpring(mass: 1, stiffness: 120, damping: 22, initialVelocity: max(0, velocity) / remaining)
        }
        withAnimation(animation) {
            motion.lift = 1
        } completion: {
            onFinished()
            motion.lift = 0
        }
    }
}

/// The brief's lift: it rises with the finger, shrinking a touch and rounding off like a card being slid away.
private struct BriefLift: ViewModifier {
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let p = BriefMotion.shared.lift
        content
            .clipShape(RoundedRectangle(cornerRadius: 54, style: .continuous))
            .scaleEffect(reduceMotion ? 1 : 1 - 0.07 * min(1, max(0, p)), anchor: .bottom)
            .offset(y: reduceMotion ? 0 : -height * p)
            .opacity(reduceMotion ? 1 - min(1, max(0, p)) : 1)
    }
}

/// The pages side by side; only their offset changes while they're swiped.
private struct BriefPager<Content: View>: View {
    let page: Int
    let width: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        // Every page is held to the pager's height. Without this the pager took its tallest page's height, and on a
        // shorter phone or a full week that pushed the whole brief, header included, up under the Dynamic Island.
        GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                content()
                    .frame(width: width)
            }
            .environment(\.briefPageHeight, geo.size.height)
            .frame(width: width, alignment: .leading)
            .modifier(PagerOffset(base: -CGFloat(page) * width))
        }
        .clipped()
    }
}

private struct BriefPageHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// The brief pager's height, which each page is fitted to.
    fileprivate var briefPageHeight: CGFloat {
        get { self[BriefPageHeightKey.self] }
        set { self[BriefPageHeightKey.self] = newValue }
    }
}

/// A page laid out in the height it's given (its spacers fill any room). When it needs more than that, it's shrunk
/// to fit, from the top, rather than overflowing.
private struct FitPage: ViewModifier {
    @Environment(\.briefPageHeight) private var height
    @State private var needed: CGFloat = 0

    func body(content: Content) -> some View {
        let scale = needed > height + 0.5 && height > 0 ? max(0.72, height / needed) : 1
        content
            .frame(minHeight: height > 0 ? height : nil, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { needed = $0 }
            .scaleEffect(scale, anchor: .top)
            .frame(height: height > 0 ? height : nil, alignment: .top)
    }
}

private struct PagerOffset: ViewModifier {
    var base: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: base + BriefMotion.shared.pagerDrag)
    }
}

/// The brief's background: the session's photo, darker than the app's so the brief reads as its own surface.
private struct BriefBackdrop: View {
    var body: some View {
        ZStack {
            AppBackdrop()
            LinearGradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0.25), Color.black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

extension View {
    /// The brief's entrance, Ryvi-style: each block rises a little, sharpening from a blur, one after another.
    func briefRise(_ shown: Bool, order: Int) -> some View {
        modifier(BriefRise(shown: shown, order: order))
    }
}

private struct BriefRise: ViewModifier {
    let shown: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 18)
            .blur(radius: shown || reduceMotion ? 0 : 8)
            .animation(Motion.page.delay(shown ? Double(order) * 0.07 : 0), value: shown)
    }
}
