import SwiftUI
import SwiftData

// MARK: - The daily brief
//
// The opener, on the first launch of each day: black, with a slow light moving behind, one trophy for the week in
// the middle with a short title and a line or two under it, and Continue at the bottom. Three pages, swiped
// sideways: the week's score and what's going well (the trophy), what ran short (the nutrients under target), and
// one thing for today (the score's parts). Nothing scrolls; Continue turns to the next page, and on the last one it reads Done and
// lifts the brief away while Home fades in.
// Profile can open it again, and Settings turns it off.
//
// Smoothness: a swipe only writes to `BriefMotion`, which is read by small modifiers (the text pager's offset, the
// trophy and cards trading places, Home's fade), so nothing else re-renders while a finger is down. The trophy's
// scene is built off the main thread while the launch animation plays.

/// The brief's moving parts, read only by the modifiers that draw them.
@MainActor @Observable final class BriefMotion {
    static let shared = BriefMotion()
    /// 0 = the brief covering the screen, 1 = lifted off the top.
    var lift: CGFloat = 0
    /// The pager's sideways drag, in points.
    var pagerDrag: CGFloat = 0
}

enum DailyBriefGate {
    /// Settings ▸ Daily brief.
    static let enabledKey = "dailyBriefEnabled"
    /// Demo: tap the trophy to try it in each tier.
    static let tierPreview = true
    static let openRequest = Notification.Name("AvalonOpenDailyBrief")
    private static var claimed = false
    private static let lastShownKey = "dailyBriefLastShown"
    /// The start of the last day the brief was seen, as a time interval, so Profile's trophy can show an alert badge
    /// until today's has been opened.
    static let seenDayKey = "dailyBriefSeenDay"

    @MainActor private static func markSeen(_ today: Date) {
        UserDefaults.standard.set(today, forKey: lastShownKey)
        UserDefaults.standard.set(today.timeIntervalSinceReferenceDate, forKey: seenDayKey)
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// Whether this launch opens with the brief: the first launch of the day, if it's on. True at most once per launch.
    @MainActor static func claim() -> Bool {
        guard !claimed else { return false }
        claimed = true
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-showBrief") { return true }
        // UI tests drive the tabs directly.
        if args.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
        #endif
        return claimDay()
    }

    /// The first time this is asked on a new day (with the brief on), true; it's then marked as shown for the day.
    /// Also asked when the app comes back to the front, so a phone that kept Avalon open overnight still gets it.
    @MainActor static func claimDay() -> Bool {
        guard isEnabled else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
        #endif
        let today = Calendar.current.startOfDay(for: .now)
        let last = UserDefaults.standard.object(forKey: lastShownKey) as? Date ?? .distantPast
        guard last < today else { return false }
        markSeen(today)
        return true
    }

    /// Profile's trophy: opens the brief over the app (and counts as today's, so it won't open again on its own).
    @MainActor static func open() {
        markSeen(Calendar.current.startOfDay(for: .now))
        NotificationCenter.default.post(name: openRequest, object: nil)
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
    /// Opened by the app's launch (the first launch of the day): it picks up the launch animation's ᛉ and name.
    /// Opened from Profile's trophy or on a new day it goes straight to the brief, with no rune or name.
    let fromLaunch: Bool
    let onFinished: () -> Void

    @Query private var meals: [MealEntry]
    @Query private var profiles: [UserProfile]
    @State private var model: BriefModel?
    @State private var scene: TrophyScene?
    @State private var shown = false
    /// The launch animation's ᛉ and name, carried on from where it left them, then fading up as the trophy comes in.
    @State private var heroVisible = false
    @State private var heroGone = false
    @State private var page = 0
    @State private var axis: DragAxis?
    @GestureState private var swiping = false
    @State private var dismissing = false
    /// The cards' bars, drawn in the first time their page comes up.
    @State private var shortDrawn = false
    @State private var drawn = false
    /// Demo: the tier the trophy is being tried in (nil: the one earned).
    @State private var previewTier: AwardTier?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum DragAxis { case horizontal, vertical }
    static let pageCount = 3

    init(fromLaunch: Bool = false, onFinished: @escaping () -> Void) {
        self.fromLaunch = fromLaunch
        self.onFinished = onFinished
        // The week before today, plus two more for food ideas from the log.
        let start = Calendar.current.date(byAdding: .day, value: -22, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start }, sort: \.date)
    }

    private var tier: AwardTier { previewTier ?? model?.tier ?? .none }

    var body: some View {
        GeometryReader { geo in
            // Laid out edge to edge (so the rounded lift clips the whole screen), the content kept inside the safe area.
            let insets = geo.safeAreaInsets
            let size = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let layout = Placement(size: size, insets: insets)
            ZStack(alignment: .top) {
                BriefBackground(tint: tier == .none ? Color.ncPrimary : tier.colors.light)

                VStack(spacing: 0) {
                    graphic(height: layout.graphic, width: size.width)
                        .frame(height: layout.graphic)
                        .padding(.top, layout.top)
                    BriefTextPager(pages: model?.pages ?? [], facts: model?.facts ?? [], page: page, width: size.width, tier: tier)
                        .frame(height: Placement.text + Placement.fact, alignment: .top)
                        .padding(.top, Placement.gap)
                        .briefRise(shown, order: 1)
                    Spacer(minLength: 12)
                    dots
                        .padding(.bottom, 22)
                        .briefRise(shown, order: 2)
                    // Continue (a Liquid Glass button) on every page but the last, which closes the brief with a slide.
                    // Both are 56 pt tall and crossfade, so nothing around them moves when the last page arrives.
                    ZStack {
                        if page == Self.pageCount - 1 {
                            SlideToContinue(title: "Slide to finish", turn: page) { advance() }
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        } else {
                            Button("Continue") { advance() }
                                .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: SlideToContinue.height))
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        }
                    }
                    .animation(.easeInOut(duration: 0.25), value: page == Self.pageCount - 1)
                        .padding(.horizontal, Bento.margin)
                        .padding(.bottom, max(insets.bottom, 12) + 8)
                        .briefRise(shown, order: 3)
                        .disabled(!shown)
                }

                hero(center: CGPoint(x: size.width / 2, y: insets.top + (size.height - insets.top - insets.bottom) / 2))
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(swipe(width: size.width), including: shown ? .all : .subviews)
            .onChange(of: swiping) { _, on in if !on { DispatchQueue.main.async { if axis != nil { swipeCancelled() } } } }
            .modifier(BriefLift(height: size.height))
            .ignoresSafeArea()
        }
        .task { await enter() }
        .onChange(of: page) { _, now in
            if now == 1, !shortDrawn { withAnimation(Motion.draw.delay(0.15)) { shortDrawn = true } }
            if now == 2, !drawn { withAnimation(Motion.draw.delay(0.15)) { drawn = true } }
        }
        .accessibilityAction(named: "Continue") { advance() }
        .accessibilityAction(named: "Close") { dismiss() }
    }

    /// Where things sit: the graphic a little above the middle, the text under it, Continue at the bottom (the
    /// reference's proportions), on any height of phone.
    private struct Placement {
        static let text: CGFloat = 150
        /// The small fact under the text. Left out of the centring, so it takes room from the space above the dots
        /// rather than moving the graphic.
        static let fact: CGFloat = 46
        static let gap: CGFloat = 30
        let graphic: CGFloat
        let top: CGFloat

        init(size: CGSize, insets: EdgeInsets) {
            graphic = min(340, max(240, size.height * 0.4))
            // Dots (7 + 22) and Continue (56 + its bottom margin) under the text.
            let below: CGFloat = 29 + 56 + max(insets.bottom, 12) + 8 + 12
            let free = max(0, size.height - insets.top - graphic - Self.gap - Self.text - below)
            top = insets.top + free * 0.55
        }
    }

    // MARK: The graphic: the trophy, what ran short, then the score's parts

    private func graphic(height: CGFloat, width: CGFloat) -> some View {
        ZStack {
            if let scene {
                TrophyView(scene: scene, tier: shownTier(tier), active: shown && page == 0 && !dismissing)
                    .frame(width: width, height: height)
                    .opacity(shown ? 1 : 0)
                    .animation(.easeOut(duration: 0.5), value: shown)
                    .modifier(GraphicSwap(page: page, width: width, index: 0, sinks: true))
                    .contentShape(Rectangle())
                    .onTapGesture { tryNextTier() }
                    .accessibilityElement()
                    .accessibilityLabel(tier == .none ? "Trophy, not earned yet" : "\(tier.title) trophy")
            }
            if let model {
                BriefShortCard(week: model.week, drawn: shortDrawn)
                    .padding(.horizontal, Bento.margin)
                    .frame(maxHeight: height)
                    .modifier(GraphicSwap(page: page, width: width, index: 1))
                BriefScoreCard(week: model.week, drawn: drawn)
                    .padding(.horizontal, Bento.margin)
                    .frame(maxHeight: height)
                    .modifier(GraphicSwap(page: page, width: width, index: 2))
            }
        }
    }

    /// Demo: each tap on the trophy turns it to the next tier (and back to the one earned after diamond).
    private func tryNextTier() {
        guard DailyBriefGate.tierPreview, shown, page == 0 else { return }
        Haptics.selection()
        let next = AwardTier(rawValue: (tier.rawValue + 1) % AwardTier.allCases.count) ?? .none
        withAnimation(Motion.small) { previewTier = next == model?.tier ? nil : next }
    }

    /// The trophy's tier; in debug builds `-briefTier bronze|silver|gold|diamond|none` shows that one, for screenshots.
    private func shownTier(_ tier: AwardTier) -> AwardTier {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-briefTier"), i + 1 < args.count,
           let forced = AwardTier.allCases.first(where: { "\($0)" == args[i + 1] }) { return forced }
        #endif
        return tier
    }

    // MARK: Hero and dots

    /// The ᛉ and the wordmark, first exactly where the launch animation left them; they rise and fade as the
    /// trophy swings in.
    private func hero(center: CGPoint) -> some View {
        ZStack {
            AlgizMark().fill(Color.ncPrimary)
                .frame(width: 48, height: 62)
                .position(center)
            Text(verbatim: "AVALON")
                .font(.wordmark(17)).tracking(7)
                .foregroundColor(Color.ncPrimary)
                .opacity(0.92)
                .position(x: center.x, y: center.y + 62)
        }
        .opacity(heroVisible && !heroGone ? 1 : 0)
        .offset(y: heroGone && !reduceMotion ? -28 : 0)
        .blur(radius: heroGone && !reduceMotion ? 10 : 0)
        .scaleEffect(heroGone && !reduceMotion ? 0.92 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(0..<Self.pageCount, id: \.self) { i in
                Capsule().fill(Color.white.opacity(i == page ? 0.95 : 0.28))
                    .frame(width: i == page ? 20 : 7, height: 7)
            }
        }
        .animation(Motion.small, value: page)
        .accessibilityElement()
        .accessibilityLabel("Page \(page + 1) of \(Self.pageCount)")
    }

    // MARK: Entrance

    private func enter() async {
        BriefMotion.shared.lift = 0
        BriefMotion.shared.pagerDrag = 0
        let cue = LaunchCue.shared
        if fromLaunch { cue.briefWaiting = true }
        // Work out the brief and build the trophy while the launch animation plays.
        let goals = profiles.first.map(NutrientGoals.from) ?? .default
        model = BriefModel.make(meals: meals, goals: goals, profile: profiles.first)
        Task { @MainActor in
            let built = await TrophyScene.takeSpare()
            scene = built
        }

        // Under the launch animation (it plays once per launch, from the app's first frame): show the rune in its spot
        // straight away, under the launch animation's own, and wait for it to finish; this copy then carries on from
        // exactly the same place. Opened later (from Profile, or a new day), there's no rune: it simply fades in.
        if fromLaunch && !cue.finished {
            heroVisible = true
            var waited = 0
            while !cue.started && waited < 80 { try? await Task.sleep(for: .milliseconds(25)); waited += 1 }
            if cue.started {
                while !cue.finished { try? await Task.sleep(for: .milliseconds(16)) }
            } else {
                heroVisible = false
            }
        }
        cue.briefWaiting = false

        // The trophy's scene takes ~0.1 s off the main thread; it's nearly always ready by now.
        var waited = 0
        while scene == nil && waited < 60 { try? await Task.sleep(for: .milliseconds(16)); waited += 1 }
        try? await Task.sleep(for: .milliseconds(50))   // a frame or two for its view to settle

        withAnimation(.easeOut(duration: 0.6)) { heroGone = true }
        withAnimation(Motion.page) { shown = true }
        Haptics.selection()
        #if DEBUG
        await debugTour()
        #endif
    }

    #if DEBUG
    /// `-briefTour`: turns the pages on its own (the same spring a swipe ends with), then presses Continue, for
    /// recordings. `-briefPage n` just opens on that page.
    private func debugTour() async {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-briefPage"), i + 1 < args.count, let n = Int(args[i + 1]) {
            page = max(0, min(Self.pageCount - 1, n))
        }
        guard args.contains("-briefTour") else { return }
        for _ in 0..<Self.pageCount {
            try? await Task.sleep(for: .seconds(3.4))
            advance()
        }
    }
    #endif

    // MARK: Swiping

    /// The touch was taken away (a call, a system gesture) without ending: back to the page it was on.
    private func swipeCancelled() {
        axis = nil
        guard !dismissing, BriefMotion.shared.pagerDrag != 0 else { return }
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26)) { BriefMotion.shared.pagerDrag = 0 }
    }

    /// Sideways only: the pages follow the finger and settle on the same spring it let go at. Up and down do nothing.
    private func swipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($swiping) { _, active, _ in active = true }
            .onChanged { value in
                guard !dismissing else { return }
                let dx = value.translation.width, dy = value.translation.height
                if axis == nil { axis = abs(dx) > abs(dy) ? .horizontal : .vertical }
                guard axis == .horizontal else { return }
                let atEdge = (page == 0 && dx > 0) || (page == Self.pageCount - 1 && dx < 0)
                BriefMotion.shared.pagerDrag = atEdge ? rubber(dx, limit: 70) : dx
            }
            .onEnded { value in
                defer { axis = nil }
                guard !dismissing, axis == .horizontal else { return }
                let motion = BriefMotion.shared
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
            }
    }

    /// A drag that resists more the further it goes, never past `limit`.
    private func rubber(_ x: CGFloat, limit: CGFloat) -> CGFloat {
        let sign: CGFloat = x < 0 ? -1 : 1
        return sign * limit * (1 - 1 / (abs(x) / limit * 0.55 + 1))
    }

    /// Continue: the next page, on the same spring a swipe settles on; on the last page (Done), closes the brief.
    private func advance() {
        guard shown, !dismissing else { return }
        guard page < Self.pageCount - 1 else { dismiss(); return }
        Haptics.selection()
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 170, damping: 26)) {
            page += 1
            BriefMotion.shared.pagerDrag = 0
        }
    }

    /// Done: lifts the brief off the top and lets Home take over.
    private func dismiss() {
        guard !dismissing, shown else { return }
        dismissing = true
        Haptics.tap()
        let motion = BriefMotion.shared
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.35)
            : .interpolatingSpring(mass: 1, stiffness: 120, damping: 22)   // critically damped, no bounce
        withAnimation(animation) {
            motion.lift = 1
        } completion: {
            onFinished()
            motion.lift = 0
        }
    }
}

/// The brief's lift: it rises off the top, shrinking a touch and rounding off like a card being slid away.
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

/// Each page's graphic (the trophy, what ran short, the score's parts) trading places with the next, following the
/// finger: the trophy sinks back and fades, a card rises in from below and lifts away as the next one comes.
private struct GraphicSwap: ViewModifier {
    let page: Int
    let width: CGFloat
    /// The page this graphic belongs to.
    let index: Int
    /// The trophy shrinks back as it goes; the cards slide.
    var sinks = false

    func body(content: Content) -> some View {
        // Where the pager is, in pages (1.5 = halfway from the second to the third).
        let at = CGFloat(page) - BriefMotion.shared.pagerDrag / max(width, 1)
        let t = max(0, 1 - abs(at - CGFloat(index)))
        // Coming in from below; going out upwards.
        let away: CGFloat = at > CGFloat(index) ? -16 : 24
        content
            .opacity(Double(t))
            .scaleEffect(sinks ? 0.82 + 0.18 * t : 0.94 + 0.06 * t)
            .offset(y: sinks ? -12 * (1 - t) : away * (1 - t))
            .allowsHitTesting(t > 0.5)
            .accessibilityHidden(t < 0.5)
    }
}

/// The three pages' words side by side; only their offset changes while they're swiped.
private struct BriefTextPager: View {
    let pages: [BriefModel.Page]
    let facts: [String]
    let page: Int
    let width: CGFloat
    let tier: AwardTier

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(pages.indices, id: \.self) { i in
                text(pages[i], fact: i < facts.count ? facts[i] : nil)
                    .frame(width: width)
                    .accessibilityHidden(i != page)
            }
        }
        .frame(width: width, alignment: .leading)
        .modifier(PagerOffset(base: -CGFloat(page) * width))
    }

    private func text(_ p: BriefModel.Page, fact: String?) -> some View {
        VStack(spacing: 10) {
            if let eyebrow = p.eyebrow {
                Text(eyebrow)
                    .font(.mono(12, .semibold)).tracking(2.4).textCase(.uppercase)
                    .foregroundStyle(LinearGradient(colors: [tier.colors.light, tier == .none ? Mono.label : tier.colors.dark],
                                                    startPoint: .top, endPoint: .bottom))
                    .contentTransition(.opacity)
            }
            Text(p.title)
                .font(.ui(size: 30, weight: .bold)).foregroundColor(Mono.text)
                .lineLimit(2).minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Text(p.body)
                .font(.ui(size: 16)).foregroundColor(.white.opacity(0.62))
                .lineSpacing(3)
                .lineLimit(4).minimumScaleFactor(0.85)
            if let fact {
                // A small labelled fact right under the text: quiet enough not to compete, big enough to read.
                VStack(spacing: 4) {
                    Text("Fun fact")
                        .font(.mono(10, .semibold)).tracking(1.8).textCase(.uppercase)
                        .foregroundColor(.white.opacity(0.42))
                    Text(fact)
                        .font(.ui(size: 12)).foregroundColor(.white.opacity(0.48))
                        .lineLimit(2).minimumScaleFactor(0.9)
                }
                .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 34)
        .accessibilityElement(children: .combine)
    }
}

private struct PagerOffset: ViewModifier {
    var base: CGFloat
    func body(content: Content) -> some View {
        content.offset(x: base + BriefMotion.shared.pagerDrag)
    }
}

/// Black, with two soft lights drifting slowly behind: one in the trophy's metal, one in the app's own colour.
private struct BriefBackground: View {
    let tint: Color
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Color.black
                RadialGradient(colors: [tint.opacity(0.2), tint.opacity(0.06), .clear], center: .center,
                               startRadius: 0, endRadius: w * 0.8)
                    .frame(width: w * 1.6, height: w * 1.6)
                    .position(x: w * (drift ? 0.7 : 0.3), y: h * (drift ? 0.3 : 0.4))
                RadialGradient(colors: [Color.ncPrimary.opacity(0.09), .clear], center: .center,
                               startRadius: 0, endRadius: w * 0.7)
                    .frame(width: w * 1.4, height: w * 1.4)
                    .position(x: w * (drift ? 0.25 : 0.75), y: h * (drift ? 0.78 : 0.62))
            }
            .animation(.easeInOut(duration: 0.8), value: tint)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) { drift = true }
        }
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

// MARK: - Slide to continue

/// A track with a handle at its left end: drag the handle to the right end and the brief goes on, with a haptic.
/// Let go short of the end and it springs back. The handle follows the finger exactly (no animation while dragging),
/// grows from the left as it goes, and its release continues at the finger's speed. After each turn (`turn` changes)
/// it springs home for the next page. VoiceOver: a button that continues.
struct SlideToContinue: View {
    let title: String
    let turn: Int
    let onComplete: () -> Void

    @State private var drag: CGFloat = 0
    @State private var done = false
    /// Off from the moment a drag completes until that finger lifts: one drag turns one page, even if the finger
    /// stays at the end while the next page arrives.
    @State private var spent = false
    @GestureState private var held = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 56
    private let inset: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let handle = Self.height - inset * 2                  // the handle at rest: a circle
            let travel = max(1, w - inset * 2 - handle)
            let x = min(max(drag, 0), travel)
            let progress = x / travel
            ZStack(alignment: .leading) {
                // The track: dark glass, with the hint fading as the handle covers it.
                Capsule().fill(Color.black.opacity(0.28))
                    .glass(.clear, in: Capsule())
                Text(title)
                    .font(.ui(size: 15, weight: .semibold))
                    .foregroundColor(Mono.text.opacity(0.7 * (1 - progress)))
                    .frame(maxWidth: .infinity)
                    .padding(.leading, handle * 0.8)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.2), value: title)
                    // Only past the handle's front, so it never shows smeared through the glass.
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: max(0, w - inset - handle - x))
                    }
                    .accessibilityHidden(true)
                // The handle: lighter glass that stretches from the left as it's dragged, the arrow at its front.
                Capsule()
                    .fill(Color.white.opacity(0.32 + 0.1 * progress))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.8))
                    .glass(.clear, in: Capsule())
                    .frame(width: handle + x, height: handle)
                    .overlay(alignment: .trailing) {
                        Image(systemName: "arrow.right")
                            .font(.ui(size: 19, weight: .semibold))
                            .foregroundColor(Mono.text)
                            .frame(width: handle, height: handle)
                    }
                    .scaleEffect(held ? 0.98 : 1, anchor: .leading)
                    .padding(.leading, inset)
            }
            .contentShape(Capsule())
            .gesture(slide(travel: travel))
        }
        .frame(height: Self.height)
        .animation(Motion.press, value: held)
        .onChange(of: turn) { _, _ in
            // The page has turned: the handle slides home for the next one.
            withAnimation(.interpolatingSpring(mass: 1, stiffness: 220, damping: 28)) { drag = 0 }
            done = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { complete() }
    }

    private func slide(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($held) { _, state, _ in state = true }
            .onChanged { value in
                guard !done, !spent else { return }
                drag = value.translation.width
                if drag >= travel { spent = true; complete(snap: travel) }
            }
            .onEnded { value in
                defer { spent = false }
                guard !done, !spent else { return }
                // A quick flick to the right counts as reaching the end.
                let projected = value.translation.width + value.velocity.width * 0.12
                if projected >= travel * 0.92 {
                    spent = true
                    complete(snap: travel)
                } else {
                    let v = max(-8, min(8, -value.velocity.width / max(travel, 1)))
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 260, damping: 26, initialVelocity: v)) {
                        drag = 0
                    }
                }
            }
    }

    private func complete(snap travel: CGFloat? = nil) {
        guard !done else { return }
        done = true
        if let travel {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .interpolatingSpring(mass: 1, stiffness: 320, damping: 30)) {
                drag = travel
            }
        }
        if Haptics.isEnabled { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        // A moment at the end, so the handle is seen to arrive, then the brief goes on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { onComplete() }
    }
}
