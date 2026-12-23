import SwiftUI
import SwiftData
import QuartzCore

/// The Data tab: a looping wheel of group cards (Macros, Vitamins, Minerals, Guide, Seasonal) on the app's shared photo
/// backdrop. One card faces you with its neighbours turned away on either side; swiping past the last card carries
/// straight on to the first. Under it, the centred group's counts. Tapping the centred card grows it to fill the screen
/// with the group in full. Everything comes from today's meals, the profile's targets and the repo's scoring.
struct MicronutrientsView: View {
    @Query private var meals: [MealEntry]
    @Query private var profiles: [UserProfile]
    @State private var centred: DataGroupKind? = .macros
    @State private var open: DataGroupSummary?
    /// The cards' numbers, kept until a meal or a goal changes: the body runs again each time the wheel settles on
    /// another card, and working them out walks two months of meals.
    @State private var memo = DataMemo()

    init() {
        // Enough history for the seasonal card.
        let start = Calendar.current.date(byAdding: .day, value: -(SeasonalGuide.window + 1), to: Calendar.current.startOfDay(for: .now)) ?? .now
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start })
    }

    private var goals: NutrientGoals { .today(for: profiles.first, activeEnergy: health.todayActiveEnergy) }
    @ObservedObject private var health = HealthKitManager.shared

    var body: some View {
        let values = memo.values(meals: meals, goals: goals, weekGoals: profiles.first.map(NutrientGoals.from) ?? .default)
        DataScreen(summaries: values.summaries, meals: values.today, week: values.week, history: meals,
                   age: profiles.first?.age ?? 30, centred: $centred, open: $open)
            .hidesTabBar(open != nil)
    }
}

/// The Data tab's numbers for a set of meals, worked out once and kept until a save, the number of meals or the
/// day changes.
@MainActor final class DataMemo {
    struct Values {
        let today: [MealEntry]
        let summaries: [DataGroupSummary]
        /// The seven full days before today, nutrient by nutrient (the open cards' 7-day view).
        let week: WeekReview
    }
    private var key: (count: Int, version: Int, day: Date, calories: Double)?
    private var cached: Values?

    func values(meals: [MealEntry], goals: NutrientGoals, weekGoals: NutrientGoals) -> Values {
        MealLogVersion.start()
        let day = Calendar.current.startOfDay(for: .now)
        if let key, let cached, key.count == meals.count, key.version == MealLogVersion.value, key.day == day,
           key.calories == goals.calories {
            return cached
        }
        let range = DashboardView.dayRange(day)
        let today = meals.filter { range.contains($0.date) }
        let season = SeasonalGuide.currentSeason
        let values = Values(today: today,
                            summaries: DataGroupSummary.make(from: buildNutrientList(from: today, goals: goals),
                                                             season: season.name,
                                                             seasonal: SeasonalGuide.picks(for: season, meals: meals)),
                            week: WeekReview.lastSevenDays(meals: meals, goals: weekGoals))
        key = (meals.count, MealLogVersion.value, day, goals.calories)
        cached = values
        return values
    }
}

/// The screen itself, from values, so previews can show it with the design's numbers.
private struct DataScreen: View {
    let summaries: [DataGroupSummary]
    /// Today's meals, for each nutrient's breakdown by food in the detail sheet.
    var meals: [MealEntry] = []
    /// The last seven full days, and the longer log (foods the person already eats that are rich in a nutrient).
    var week: WeekReview? = nil
    var history: [MealEntry] = []
    var age = 30
    @Binding var centred: DataGroupKind?
    /// The open card (hides the tab bar). Set as it starts to grow, cleared as it starts to shrink back.
    @Binding var open: DataGroupSummary?

    /// The card on screen over the wheel, open or on its way: kept until it has shrunk back into its place.
    @State private var shown: DataGroupSummary?
    /// 0 = the card in the wheel, 1 = filling the screen.
    @State private var progress: CGFloat = 0
    /// How far the open card's list is pulled down past its top (read only by the card's frame, frame by frame).
    @State private var pull = CardPull()
    /// How far the list was pulled when it was let go to close: the close carries on from there.
    @State private var releasedPull: CGFloat = 0
    /// The wheel's frame on screen, so the card grows from (and returns to) exactly where it sits.
    @State private var wheelFrame: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Its own header rather than the other tabs' plain title: the ᛉ beside "Nutrients" in the cards' display face.
    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AlgizMark().fill(Color.ncPrimary)
                .frame(width: 22, height: 28)
                .accessibilityHidden(true)
            Text("Nutrients").font(.display(30)).foregroundColor(Mono.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var current: DataGroupSummary? { summaries.first { $0.kind == centred } ?? summaries.first }

    /// The cards fill the screen between the header and the tab bar: nearly the full width, and as tall as fits.
    static func cardSize(in size: CGSize) -> CGSize {
        let width = min(400, size.width * 0.88)
        // Header (~60), the spacing around the wheel and its 40 pt of room, the line under it, and the tab bar.
        let room = size.height - 60 - 18 * 2 - 40 - 18 - 112
        return CGSize(width: width, height: min(width * 1.7, max(width * 1.35, room)))
    }

    var body: some View {
        GeometryReader { geo in
            let card = Self.cardSize(in: geo.size)
            ZStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                        .padding(.horizontal, Bento.margin)
                        .padding(.top, 8)

                    DataWheel(summaries: summaries, card: card, centred: $centred, hidden: shown?.kind) { expand($0) }
                        .frame(width: geo.size.width, height: card.height + 40)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { wheelFrame = $0 }
                        .ownsSidewaysSwipes()
                        .tourTarget(.wheel)
                        #if DEBUG
                        // Screenshots: `-uiTestOpenCard vitamins` opens that card once the wheel is laid out.
                        .task {
                            let args = ProcessInfo.processInfo.arguments
                            guard let i = args.firstIndex(of: "-uiTestOpenCard"), i + 1 < args.count,
                                  let kind = DataGroupKind(rawValue: args[i + 1]),
                                  let summary = summaries.first(where: { $0.kind == kind }) else { return }
                            centred = kind
                            try? await Task.sleep(for: .milliseconds(900))
                            expand(summary)
                        }
                        #endif

                    if let current {
                        Group {
                            if current.kind == .guide {
                                // No line under the guide card; a blank one keeps the page from jumping.
                                Text(" ")
                            } else if current.isSeasonal {
                                HStack(spacing: 20) {
                                    Text("\(current.seasonalEaten) of \(current.seasonal.count) in season")
                                    Text("last \(SeasonalGuide.window) days")
                                }
                                .contentTransition(.numericText())
                            } else {
                                HStack(spacing: 20) {
                                    Text("\(current.met) met")
                                    Text("\(current.onTrack) on track")
                                    Text("\(current.low) low")
                                }
                                .contentTransition(.numericText())
                            }
                        }
                        .font(.display(13)).tracking(0.4).textCase(.uppercase)
                        .monospacedDigit()
                        .foregroundColor(Mono.label)
                        .padding(.top, -12)   // nearer the card it's about
                        .accessibilityElement(children: .ignore)
                        .accessibilityHidden(current.kind == .guide)
                        .accessibilityLabel(current.isSeasonal
                            ? "Seasonal: \(current.seasonalEaten) of \(current.seasonal.count) in-season foods eaten in the last \(SeasonalGuide.window) days"
                            : "\(current.kind.title): \(current.met) met, \(current.onTrack) on track, \(current.low) low")
                    }
                }
                .padding(.bottom, 110)   // clear of the tab bar
            }
            .scrollBounceBehavior(.basedOnSize)
            // Beside the page's scroll view, not over it, so the open card's own list gets every drag.
                if let shown {
                    // The whole screen, status bar and home indicator included, in global coordinates.
                    let g = geo.frame(in: .global), i = geo.safeAreaInsets
                    let screen = CGRect(x: g.minX - i.leading, y: g.minY - i.top,
                                        width: g.width + i.leading + i.trailing, height: g.height + i.top + i.bottom)
                    OpenCard(summary: shown, meals: meals, week: week, history: history, age: age, card: card, wheelFrame: wheelFrame, screen: screen,
                             insets: i, progress: progress, pull: pull, releasedPull: releasedPull, close: collapse)
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
        }
    }

    /// The centred card grows out of the wheel into the full screen.
    private func expand(_ summary: DataGroupSummary) {
        guard !AppTour.shared.isRunning else { return }   // the tour asks for a swipe; an open card would cover it
        guard shown == nil else { return }
        pull.amount = 0
        pull.closing = false
        releasedPull = 0
        if reduceMotion {
            progress = 1
            withAnimation(.easeInOut(duration: 0.25)) { shown = summary; open = summary }
            return
        }
        progress = 0
        shown = summary
        open = summary
        // Next frame, once it's on screen at the card's exact size: then it grows.
        DispatchQueue.main.async {
            withAnimation(OpenCard.motion) { progress = 1 }
        }
    }

    /// Shrinks back into its place in the wheel, which shows again once it has landed.
    private func collapse() {
        guard shown != nil, open != nil else { return }
        open = nil
        // Closing moves the list, which resets its scroll and so the pull: from here the pull is held as it was at
        // release and eases out with the close.
        releasedPull = pull.amount
        pull.closing = true
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) { shown = nil }
            return
        }
        withAnimation(OpenCard.motion) {
            progress = 0
        } completion: {
            if progress == 0 { shown = nil }
        }
    }
}

/// How far the open card's list is pulled down past its top. Its own object, so the scroll's every frame redraws only
/// the card's frame, not the screen.
@MainActor @Observable final class CardPull {
    var amount: CGFloat = 0
    /// Closing: the scroll's pull no longer counts.
    @ObservationIgnored var closing = false
}

/// A card opened: the same glass shape, grown from its place in the wheel to fill the screen, the card's face fading
/// into the group in full. Pulling the list down past its top shrinks it under the finger; let go past a little way
/// and it closes, shrinking back into the wheel. Drawn as transforms of two fixed layouts (the face at card size, the
/// detail at screen size) inside one clipped shape, so nothing is laid out again while it moves.
private struct OpenCard: View {
    let summary: DataGroupSummary
    let meals: [MealEntry]
    let week: WeekReview?
    let history: [MealEntry]
    let age: Int
    let card: CGSize
    let wheelFrame: CGRect
    /// The screen, in global coordinates: the card grows to fill all of it.
    let screen: CGRect
    let insets: EdgeInsets
    let progress: CGFloat
    let pull: CardPull
    let releasedPull: CGFloat
    let close: () -> Void

    /// Smooth in and out, settling without a bounce.
    static let motion = Animation.spring(duration: 0.5, bounce: 0.08)

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let from = CGRect(x: wheelFrame.midX - card.width / 2 - origin.x, y: wheelFrame.midY - card.height / 2 - origin.y,
                              width: card.width, height: card.height)
            let full = screen.offsetBy(dx: -origin.x, dy: -origin.y)
            ZStack(alignment: .topLeading) {
                CarouselCard(summary: summary, size: card, chrome: false) {}
                    .frame(width: card.width, height: card.height, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .modifier(OpenCardLayer(progress: progress, from: from, to: full, width: card.width, fadesIn: false))
                GroupDetailSheet(summary: summary, meals: meals, week: week, history: history, age: age,
                                 insets: insets, onClose: close,
                                 onPull: { if !pull.closing, abs(pull.amount - $0) > 0.25 { pull.amount = $0 } },
                                 onRelease: { if pull.amount > 56 { close() } }, shrinksWhenPulled: true)
                    // It keeps clear of the status bar itself (`insets`): the system's safe area would shift as the
                    // card moves and shrinks, and move the list with it.
                    .ignoresSafeArea()
                    .frame(width: full.width, height: full.height, alignment: .topLeading)
                    .modifier(OpenCardLayer(progress: progress, from: from, to: full, width: full.width, fadesIn: true,
                                            releasedPull: releasedPull))
            }
            .modifier(OpenCardFrame(progress: progress, from: from, to: full, radius: 58 * card.width / 270, pull: pull,
                                    releasedPull: releasedPull))
            .background {
                // The page behind dims as the card comes forward.
                Color.black.opacity(0.35 * progress)
                    .frame(width: full.width, height: full.height)
                    .position(x: full.midX, y: full.midY)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }
}

/// `t` eased from 0 at `a` to 1 at `b`.
private func ramp(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    let x = min(1, max(0, (t - a) / (b - a)))
    return x * x * (3 - 2 * x)
}

private func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
           width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
}

/// One of the open card's two layouts, scaled to the card's width at this point of the opening, and faded: the face
/// out over the first half, the detail in over the second.
private struct OpenCardLayer: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect
    let width: CGFloat
    let fadesIn: Bool
    /// The pull when let go to close (detail only): as the list was then, pulled down and shrunk, easing out as it
    /// closes. The list draws its pull itself until then.
    var releasedPull: CGFloat = 0

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let rect = lerp(from, to, progress)
        let opacity = fadesIn ? ramp(progress, 0.3, 0.85) : 1 - ramp(progress, 0, 0.5)
        let held = releasedPull * progress
        content
            .offset(y: held)
            .scaleEffect(openCardShrink(held))
            .scaleEffect(rect.width / width, anchor: .topLeading)
            .opacity(opacity)
            .allowsHitTesting(fadesIn && progress > 0.98)
    }
}

/// The open card's glass shape: from the card's frame and corners to the screen's. While the list is pulled down the
/// glass and its outline shrink under it (`PullShrink`), and the list shrinks itself to match (`GroupDetailSheet`):
/// nothing around the list may change while it's being pulled, or SwiftUI resets its scroll and the pull goes nowhere.
private struct OpenCardFrame: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    let to: CGRect
    let radius: CGFloat
    let pull: CardPull
    var releasedPull: CGFloat = 0

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let rect = lerp(from, to, progress)
        let corner = radius + (56 - radius) * progress
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        // Closing after a pull: the shrink at release, easing out with the close (the live pull no longer counts).
        let held: CGFloat? = releasedPull > 0 ? openCardShrink(releasedPull * progress) : nil
        content
            .frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .mask { PullShrink(pull: pull, held: held) { shape } }
            .background {
                PullShrink(pull: pull, held: held) {
                    // The card's own clear glass, frosting over as it opens so the list reads against any backdrop.
                    shape.fill(Mono.sheetInk.opacity(0.3 * progress))
                        .background(.thinMaterial.opacity(progress), in: shape)
                        .environment(\.colorScheme, .dark)
                        .glass(.clear, in: shape)
                        .glassSheen(in: shape, strength: 0.6 * Double(1 - progress))
                }
            }
            .position(x: rect.midX, y: rect.midY)
    }
}

/// How much the open card shrinks for a pull: down to four fifths of its size over 160 pt.
func openCardShrink(_ pulled: CGFloat) -> CGFloat { 1 - 0.2 * min(1, max(0, pulled) / 160) }

/// Shrinks its content about its centre with the open card's pull. Only this redraws as the pull changes.
private struct PullShrink<Content: View>: View {
    let pull: CardPull
    /// Set while closing after a pull: this scale instead of the live pull.
    var held: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().scaleEffect(held ?? openCardShrink(pull.amount))
    }
}

// MARK: - Wheel

/// The cards on an endless drum. `position` is a continuous index that never wraps, so every animation — a drag,
/// its momentum, a snap, a tap on a neighbour — interpolates smoothly; each card's place is found from it modulo
/// the count, which is what lets the end carry straight on to the start.
struct DataWheel: View {
    let summaries: [DataGroupSummary]
    let card: CGSize
    @Binding var centred: DataGroupKind?
    /// The open card's kind: its place in the wheel stays empty while it's open, so it seems to have lifted out.
    var hidden: DataGroupKind? = nil
    let onOpen: (DataGroupSummary) -> Void

    @State private var physics = WheelPhysics()
    @State private var dragStart: Double?
    /// How far the finger had already gone when the swipe was recognised: left out, so the cards don't jump to catch up.
    @State private var dragSlack: CGFloat = 0
    @GestureState private var dragActive = false
    @State private var lastDragEnd = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var count: Int { summaries.count }
    private var step: CGFloat { card.width * 0.62 }   // how far a drag moves to turn the wheel by one card
    private var index: Int { count == 0 ? 0 : ((Int(position.rounded()) % count) + count) % count }
    private var position: Double { physics.position }

    var body: some View {
        WheelStage(position: position, count: count, card: card, still: reduceMotion) { i in
            CarouselCard(summary: summaries[i], size: card) { tapped(i) }.equatable()
                .opacity(summaries[i].kind == hidden ? 0 : 1)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(drag)
        .onChange(of: dragActive) { _, on in if !on { DispatchQueue.main.async { dragCancelled() } } }
        .onAppear {
            if let k = centred, let i = summaries.firstIndex(where: { $0.kind == k }) { physics.jump(to: Double(i)) }
            // The cards' dot numbers ride the wheel's own motion, frame by frame.
            DotWheel.shared.count = summaries.count
            physics.onFrame = { DotWheel.shared.position = $0 }
            if DotWheel.shared.position != physics.position { DotWheel.shared.position = physics.position }
            #if DEBUG
            // Screenshots: `-uiTestWheelAt 3.3` holds the wheel part way between cards.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-uiTestWheelAt"), i + 1 < args.count, let at = Double(args[i + 1]) {
                physics.jump(to: at)
            }
            #endif
        }
        .onDisappear { physics.stop() }
        .onChange(of: index) { _, new in
            Haptics.selection()
            AppTour.shared.did(.turnedWheel)
            if summaries.indices.contains(new) { centred = summaries[new].kind }
        }
        .accessibilityElement(children: .contain)
        .accessibilityScrollAction { edge in
            turn(by: edge == .leading ? -1 : 1)
        }
    }

    /// The touch was taken away (a call, a system gesture) without ending: settle on the nearest card.
    private func dragCancelled() {
        guard dragStart != nil else { return }
        dragStart = nil
        lastDragEnd = .now
        physics.release(to: physics.position.rounded(), velocity: 0, instant: reduceMotion)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($dragActive) { _, active, _ in active = true }
            .onChanged { value in
                // Grabbing mid-glide starts from where the cards are now, not from where they were heading.
                let start = dragStart ?? physics.grab()
                if dragStart == nil { dragStart = start; dragSlack = value.translation.width }
                physics.follow(start - Double((value.translation.width - dragSlack) / step))
            }
            .onEnded { value in
                let start = dragStart ?? physics.position
                dragStart = nil
                lastDragEnd = .now
                let here = start - Double(value.translation.width / step)
                // The finger's speed at release (cards per second), so the settle continues the same motion.
                let velocity = -Double(value.velocity.width / step)
                physics.release(to: Self.target(from: start, to: here, velocity: velocity), velocity: velocity,
                                instant: reduceMotion)
            }
    }

    /// Where a swipe lands: always one card at most, like turning a page — the cards are nearly the screen's width,
    /// so skipping two on a quick flick feels like a jump. A flick (over 0.8 cards a second) or a drag past a third of
    /// a card goes to the neighbour in that direction; anything less springs back.
    static func target(from start: Double, to here: Double, velocity: Double) -> Double {
        let origin = start.rounded()
        let moved = here - origin
        if abs(velocity) > 0.8 { return origin + (velocity > 0 ? 1 : -1) }
        if abs(moved) > 0.33 { return origin + (moved > 0 ? 1 : -1) }
        return origin
    }

    /// The centred card opens; a neighbour turns the wheel to itself. Taps right after a swipe are the swipe's.
    private func tapped(_ i: Int) {
        guard Date.now.timeIntervalSince(lastDragEnd) > 0.25, dragStart == nil else { return }
        let rel = WheelStage<EmptyView>.wrap(Double(i) - position, count)
        if abs(rel) < 0.5 { onOpen(summaries[i]) } else { turn(by: rel.rounded()) }
    }

    private func turn(by cards: Double) {
        physics.release(to: physics.target.rounded() + cards, velocity: physics.velocity, instant: reduceMotion)
    }
}

/// The wheel's motion, run frame by frame on the display's own clock: a critically damped spring towards the card
/// it should settle on. Because it owns both position and velocity, a release continues at the finger's speed and a
/// grab mid-glide starts exactly where the cards are — neither of which SwiftUI's animations can do.
@MainActor @Observable
final class WheelPhysics {
    private(set) var position: Double = 0
    @ObservationIgnored private(set) var velocity: Double = 0
    @ObservationIgnored private(set) var target: Double = 0
    /// Called every frame with the new position (the backdrop's scene crossfade follows it).
    @ObservationIgnored var onFrame: ((Double) -> Void)?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval = 0
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var samples: [(t: CFTimeInterval, p: Double)] = []

    /// Spring stiffness (rad/s): about half a second to settle on the next card, with no overshoot.
    private let omega: Double
    init(omega: Double = 10) { self.omega = omega }

    func jump(to value: Double) {
        stopLink()
        position = value; target = value; velocity = 0
        onFrame?(value)
    }

    /// Takes hold of the wheel where it is now; returns that position.
    func grab() -> Double {
        dragging = true
        target = position
        velocity = 0
        samples = []
        stopLink()
        return position
    }

    /// While the finger is down the wheel goes exactly where the finger puts it.
    func follow(_ value: Double) {
        let now = CACurrentMediaTime()
        samples.append((now, value))
        samples.removeAll { now - $0.t > 0.1 }
        position = value
        onFrame?(value)
    }

    func release(to newTarget: Double, velocity v: Double, instant: Bool = false) {
        let wasDragging = dragging
        dragging = false
        target = newTarget
        if instant { jump(to: newTarget); return }
        // After a drag, the measured speed over its last 0.1 s is steadier than one gesture event's. A finger that
        // stopped before lifting has no speed, however fast it was going before that.
        let now = CACurrentMediaTime()
        let moved = !samples.isEmpty
        samples.removeAll { now - $0.t > 0.1 }
        if wasDragging, moved, samples.count < 2 {
            velocity = 0
        } else if wasDragging, samples.count >= 2, let a = samples.first, let b = samples.last, b.t - a.t > 0.008 {
            velocity = (b.p - a.p) / (b.t - a.t)
        } else {
            velocity = v
        }
        // Any faster than this and the spring would carry past the card and come back, taking its number apart and
        // together again on the way.
        let left = newTarget - position
        let limit = omega * abs(left)
        if left != 0, velocity * left > 0, abs(velocity) > limit { velocity = left > 0 ? limit : -limit }
        samples = []
        startLink()
    }

    func stop() { stopLink() }

    private func startLink() {
        guard link == nil else { return }
        let link = CADisplayLink(target: WheelLinkProxy(self), selector: #selector(WheelLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        last = 0
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard !dragging else { stopLink(); return }
        let now = link.targetTimestamp
        let dt = last == 0 ? 1.0 / 120 : min(1.0 / 30, max(1.0 / 240, now - last))
        last = now
        if advance(by: dt) { stopLink() }
    }

    /// Moves the spring on by `dt` seconds; true once it has settled on the target.
    @discardableResult
    func advance(by dt: Double) -> Bool {
        // Critically damped spring (a = ω²(target − x) − 2ωv), in small steps so it's exact at any frame rate.
        let steps = max(1, Int((dt * 240).rounded(.up)))
        let h = dt / Double(steps)
        var p = position, v = velocity
        for _ in 0..<steps {
            let a = omega * omega * (target - p) - 2 * omega * v
            v += a * h
            p += v * h
        }
        let settled = abs(target - p) < 0.0005 && abs(v) < 0.005
        if settled { p = target; v = 0 }
        velocity = v
        position = p
        onFrame?(p)
        return settled
    }
}

/// CADisplayLink retains its target; this keeps it from retaining the wheel.
private final class WheelLinkProxy {
    weak var physics: WheelPhysics?
    init(_ physics: WheelPhysics) { self.physics = physics }
    @MainActor @objc func tick(_ link: CADisplayLink) { physics?.tick(link) }
}

/// Lays the cards out for a given position: the centred card full size, and on each side a smaller neighbour
/// tucked behind it so only its outer edge shows. Turning, a card slides out from behind, passes beside the
/// centre card at its widest and settles in front, like a card drawn from a deck. Animatable on `position`, so
/// SwiftUI interpolates the position itself and recomputes every card per frame — not each card's offset,
/// which would sweep the long way round when a card wraps from one side to the other.
private struct WheelStage<Card: View>: View, Animatable {
    var position: Double
    let count: Int
    let card: CGSize
    let still: Bool
    @ViewBuilder let content: (Int) -> Card

    /// Neighbours' size against the centred card, as in the reference: about three quarters.
    private let sideScale = 0.77
    /// How much of a neighbour shows past the centred card's edge.
    private let peek: Double = 14

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    /// `value` folded into −count/2 ..< count/2.
    static func wrap(_ value: Double, _ count: Int) -> Double {
        guard count > 0 else { return 0 }
        let n = Double(count)
        var r = value.truncatingRemainder(dividingBy: n)
        if r >= n / 2 { r -= n }
        if r < -n / 2 { r += n }
        return r
    }

    private struct Place { var rel, x, scale, opacity: Double }

    private func place(_ i: Int) -> Place {
        let w = Double(card.width)
        // A neighbour's centre, so its outer edge sits `peek` past the centred card's.
        let side = w * (1 - sideScale) / 2 + peek
        // How far a moving card swings out at the halfway point: just enough for the two passing cards to clear each
        // other when they swap which one is in front (overlapping there, the swap showed as a jump).
        let swing = w * (1 + sideScale) / 4 - side / 2 + 1
        let rel = Self.wrap(Double(i) - position, count)
        let a = abs(rel), sign: Double = rel < 0 ? -1 : 1
        if still { return Place(rel: rel, x: rel * (w + 16), scale: 1, opacity: a < 0.5 ? 1 : 0) }
        let x = a <= 1 ? sign * (side * a + swing * sin(.pi * a))
                       : sign * (side + (a - 1) * side * 0.4)   // further cards tuck in behind and fade
        let scale = 1 - (1 - sideScale) * min(a, 1) - 0.1 * max(0, min(a - 1, 1))
        return Place(rel: rel, x: x, scale: scale, opacity: a <= 1 ? 1 : max(0, 1 - (a - 1) * 2.5))
    }

    var body: some View {
        let places = (0..<count).map(place)
        let radius = 58 * card.width / 270
        ZStack {
            ForEach(0..<count, id: \.self) { i in
                let p = places[i], a = abs(p.rel)
                // Cards in front of this one: their shapes are cut out of it, so the frosted glass of a card
                // never shows the card tucked behind it — only the edge that peeks out is drawn.
                let front = places.indices.filter { abs(places[$0].rel) < a && places[$0].opacity > 0.01 }
                content(i)
                    // Its place, so its dot number can come apart as it leaves the centre (see `DotWheel`).
                    .environment(\.dotWheelSlot, i)
                    .scaleEffect(p.scale)
                    .brightness(-0.06 * min(a, 1))
                    .opacity(p.opacity)
                    .offset(x: p.x)
                    .mask {
                        ZStack {
                            Rectangle().padding(-400)
                            ForEach(front, id: \.self) { j in
                                RoundedRectangle(cornerRadius: radius * places[j].scale, style: .continuous)
                                    .frame(width: card.width * places[j].scale, height: card.height * places[j].scale)
                                    .offset(x: places[j].x)
                                    .blendMode(.destinationOut)
                            }
                        }
                        .compositingGroup()
                    }
                    .zIndex(-a)
                    .allowsHitTesting(a < 1.2)
                    .accessibilityHidden(a > 0.5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
private struct DataScreenPreview: View {
    @State private var centred: DataGroupKind? = .macros
    @State private var open: DataGroupSummary?
    var body: some View {
        DataScreen(summaries: DataPreview.summaries, centred: $centred, open: $open)
    }
}

#Preview("Data · design numbers") {
    DataScreenPreview().preferredColorScheme(.dark)
}

#Preview("Data · sample store") {
    MicronutrientsView()
        .modelContainer(VitalisPreviewData.container)
        .preferredColorScheme(.dark)
}
#endif
