import SwiftUI

// MARK: - The guided tour
//
// Shown once, the first time someone reaches Home (and again from Settings ▸ Take the tour). The screen dims except
// for one feature, a card says what it's for, and the tour moves on when the person has actually used it: opened food
// search, turned the nutrient wheel, looked at their trophy. Touches only reach the lit part. Every step can be
// skipped, so nobody is ever stuck. Water added during the tour is practice and isn't saved.
//
// Views mark themselves with `.tourTarget(_:)` and report what was done with `AppTour.shared.did(_:)`. Neither costs
// anything while no tour is running.

/// What the light can fall on.
enum TourTarget: Hashable { case ring, addFood, water, ask, mapKinds, scanMode, wheel, trophy, tab(AppTab) }

/// What someone can do that finishes a step.
enum TourAction: Equatable { case searchedFood, openedWater, asked, changedMapKind, changedScanMode, turnedWheel, sawBrief, openedTab(AppTab) }

struct TourStep: Equatable {
    var target: TourTarget?
    /// The tab this step is on.
    var tab: AppTab
    var title: LocalizedStringKey
    var text: LocalizedStringKey
    /// What to do, on its own line; nil for a step that's only read.
    var hint: LocalizedStringKey?
    var action: TourAction?
    var radius: CGFloat = 28
    var button: LocalizedStringKey = "Next"

    static let all: [TourStep] = [
        TourStep(target: nil, tab: .home, title: "Welcome to Avalon",
                 text: "A one-minute look around. You'll try each part yourself as we go.", button: "Show me around"),
        TourStep(target: .ring, tab: .home, title: "Your day at a glance",
                 text: "The ring fills as you log food. Underneath: your protein, carbs and fat so far, next to your targets."),
        TourStep(target: .addFood, tab: .home, title: "Log what you eat",
                 text: "Type a food, or use the microphone and say it. Close the search when you've had a look.",
                 hint: "Tap Add food", action: .searchedFood, radius: 30),
        TourStep(target: .water, tab: .home, title: "Track your water",
                 text: "Slide the ruler to an amount and add it. This one is practice, so it won't be saved. Sun works the same way.",
                 hint: "Tap the Water tile", action: .openedWater),
        TourStep(target: .ask, tab: .home, title: "Ask Avalon",
                 text: "Ask a question about food, or about what you've been eating.",
                 hint: "Tap the button to open it", action: .asked, radius: 26),
        TourStep(target: .tab(.map), tab: .home, title: "Find real food near you",
                 text: "Farms, butchers and more, on a map.",
                 hint: "Tap Map", action: .openedTab(.map), radius: 30),
        TourStep(target: .mapKinds, tab: .map, title: "Pick what to look for",
                 text: "The map needs your location to find places nearby. Tap one to get directions.",
                 hint: "Swipe to another kind of place", action: .changedMapKind, radius: 30),
        TourStep(target: .tab(.scan), tab: .map, title: "Scan your food",
                 text: "Avalon can work out a meal from a photo.",
                 hint: "Tap Scan", action: .openedTab(.scan), radius: 30),
        TourStep(target: .scanMode, tab: .scan, title: "Meals and barcodes",
                 text: "Meal reads a photo of your plate. Barcode looks up a packaged food.",
                 hint: "Switch to Barcode", action: .changedScanMode, radius: 30),
        TourStep(target: .tab(.data), tab: .scan, title: "See your nutrients",
                 text: "Vitamins, minerals and more, worked out from what you log.",
                 hint: "Tap Data", action: .openedTab(.data), radius: 30),
        TourStep(target: .wheel, tab: .data, title: "Turn the wheel",
                 text: "Each card is a group of nutrients. Later, tap a card to open it.",
                 hint: "Swipe to the next card", action: .turnedWheel, radius: 34),
        TourStep(target: .tab(.profile), tab: .data, title: "Your profile",
                 text: "Goals, history and settings live here.",
                 hint: "Tap Profile", action: .openedTab(.profile), radius: 30),
        TourStep(target: .trophy, tab: .profile, title: "Earn a weekly trophy",
                 text: "Your score for the week, and what to work on. Go through its pages, then come back.",
                 hint: "Tap the trophy", action: .sawBrief, radius: 24),
        TourStep(target: nil, tab: .profile, title: "You're all set",
                 text: "Log your first meal and the rest fills in. To see this again: Settings, then Take the tour.",
                 button: "Start using Avalon"),
    ]
}

@MainActor @Observable final class AppTour {
    static let shared = AppTour()
    /// Remembered for each person (see `LocalStore.personalKeys`).
    static let seenKey = "tourSeen"

    private(set) var index: Int?
    private var ended = false
    /// The opening animation is playing: true if the tour follows it, false if Home does.
    private(set) var opening: Bool?
    /// Where each marked view is on screen, only kept up to date during a tour.
    var frames: [TourTarget: CGRect] = [:]

    var isRunning: Bool { index != nil }
    var step: TourStep? { index.map { TourStep.all[$0] } }

    /// Whether the tour should start by itself: never seen, and not in a UI test unless it asks (`-showTour`).
    @MainActor static var isDue: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-showTour") { return !shared.ended }
        if args.contains(where: { $0.hasPrefix("-uiTest") }) && !args.contains("-uiTestFresh") { return false }
        #endif
        return !UserDefaults.standard.bool(forKey: seenKey)
    }

    func start() {
        guard index == nil else { return }
        frames = [:]
        withAnimation(Motion.page) { index = 0 }
    }

    /// The welcome card's answer. For someone new the app opens with its first-light animation either way (see
    /// `HomeOpener`); taking the tour again from Settings goes straight on.
    func choose(tour yes: Bool) {
        guard index == 0, opening == nil else { return }
        if Self.isDue { opening = yes } else if yes { advance() } else { finish() }
    }
    /// The opening animation covers the screen.
    func openerCovered() { if opening == true { advance() } else { finish() } }
    func openerFinished() { opening = nil }

    /// Something was done: moves on if it's what the current step asked for.
    func did(_ action: TourAction) {
        guard let step, step.action == action else { return }
        Haptics.success()
        advance()
    }

    func advance() {
        guard let i = index else { return }
        guard i + 1 < TourStep.all.count else { finish(); return }
        withAnimation(Motion.page) { index = i + 1 }
    }

    /// Finished or skipped: either way it doesn't come back by itself.
    func finish() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        ended = true
        withAnimation(Motion.page) { index = nil }
        frames = [:]
    }

    /// The app's screens are going away (signed out, another account): stop, without counting it as seen.
    func stop() {
        index = nil
        opening = nil
        frames = [:]
    }

    /// During the tour only the tab the step is asking for can be opened.
    func allows(_ tab: AppTab) -> Bool { step.map { $0.action == .openedTab(tab) } ?? true }
}

extension View {
    /// Marks this as something the tour can light up.
    func tourTarget(_ target: TourTarget) -> some View { modifier(TourTargetFrame(target: target)) }
}

private struct TourTargetFrame: ViewModifier {
    let target: TourTarget

    func body(content: Content) -> some View {
        content.background {
            if AppTour.shared.isRunning {
                GeometryReader { geo in
                    Color.clear.onChange(of: geo.frame(in: .global), initial: true) { _, frame in
                        AppTour.shared.frames[target] = frame
                    }
                }
            }
        }
    }
}

// MARK: - Overlay

/// The dimmed screen with its lit opening, and the card beside it.
struct TourOverlay: View {
    /// Goes to a step's tab when the step was skipped rather than done.
    let onTab: (AppTab) -> Void
    @State private var tour = AppTour.shared
    @State private var cardHeight: CGFloat = 200
    /// Bumped by a tap on the dimmed part, which nudges the lit part.
    @State private var nudges = 0
    @State private var pulsing = false
    @AccessibilityFocusState private var cardFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            if let step = tour.step {
                let hole = self.hole(for: step, in: geo.size)
                ZStack(alignment: .topLeading) {
                    dimming(step, hole)
                    if let hole, step.action != nil { ring(hole, radius: step.radius) }
                    card(step)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 20)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                        .frame(maxWidth: .infinity)
                        .offset(y: cardTop(hole, in: geo.size))
                        // Until what it's about is on screen, there's nothing to say.
                        .opacity(step.target == nil || hole != nil ? 1 : 0)
                        .accessibilityHidden(step.target != nil && hole == nil)
                }
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulsing = true } } }
        .onChange(of: tour.index) { _, _ in focusCard() }
        .task { focusCard() }
        // A step whose feature isn't on screen (no trophy until there's a profile) is passed over, not left dark.
        .task(id: tour.index) {
            guard let step = tour.step, let target = step.target else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, tour.step == step, tour.frames[target] == nil { tour.advance() }
        }
    }

    private func focusCard() {
        guard tour.isRunning else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { cardFocused = true }
    }

    private func hole(for step: TourStep, in size: CGSize) -> CGRect? {
        guard let target = step.target, let frame = tour.frames[target], frame.width > 0 else { return nil }
        let pad: CGFloat = { if case .tab = target { return 2 }; return target == .wheel ? 0 : 6 }()
        let lit = frame.insetBy(dx: -pad, dy: -pad)
            .intersection(CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4))
        return lit.isNull ? nil : lit
    }

    /// The card goes on whichever side of the light has more room.
    private func cardTop(_ hole: CGRect?, in size: CGSize) -> CGFloat {
        guard let hole else { return (size.height - cardHeight) / 2 }
        let top: CGFloat = 64, bottom = size.height - 40 - cardHeight
        let wanted = hole.minY > size.height - hole.maxY ? hole.minY - 18 - cardHeight : hole.maxY + 18
        return max(top, min(bottom, wanted))
    }

    private func dimming(_ step: TourStep, _ hole: CGRect?) -> some View {
        // Only a step that asks for something lets touches through its opening.
        let open = TourCutout(hole: hole ?? .zero, radius: hole == nil ? 0 : step.radius)
        let touch = TourCutout(hole: step.action == nil ? .zero : hole ?? .zero, radius: step.radius)
        return open.fill(Color.black.opacity(0.78), style: FillStyle(eoFill: true))
            .contentShape(touch, eoFill: true)
            .gesture(DragGesture(minimumDistance: 0).onEnded { _ in
                Haptics.tap()
                nudges += 1
            })
            .accessibilityHidden(true)
    }

    private func ring(_ hole: CGRect, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: min(radius, hole.height / 2), style: .continuous)
            .strokeBorder(Color.tourBloom, lineWidth: 2)
            // Light spilling off the line, close and then wide.
            .shadow(color: .tourBloom.opacity(0.7), radius: 5)
            .shadow(color: .tourBloom.opacity(0.4), radius: 16)
            .opacity(pulsing ? 1 : 0.5)
            .frame(width: hole.width, height: hole.height)
            .keyframeAnimator(initialValue: 1.0, trigger: nudges) { view, scale in
                view.scaleEffect(reduceMotion ? 1 : scale)
            } keyframes: { _ in
                CubicKeyframe(1.06, duration: 0.14)
                CubicKeyframe(1.0, duration: 0.22)
            }
            .offset(x: hole.minX, y: hole.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func card(_ step: TourStep) -> some View {
        let index = tour.index ?? 0, last = TourStep.all.count - 1
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AlgizMark().fill(Color.tourBloom).frame(width: 13, height: 17).bloom(5).accessibilityHidden(true)
                LineGauge(value: Double(index) / Double(last), height: 2).accessibilityHidden(true)
                if index > 0, index < last {
                    Button("End tour") { Haptics.selection(); tour.finish() }
                        .font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                        .frame(minHeight: 44).contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
            }
            .frame(minHeight: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title).font(.ui(size: 20, weight: .bold)).foregroundColor(Mono.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($cardFocused)
                Text(step.text).font(.ui(size: 15)).foregroundColor(Color.white.opacity(0.8))
            }
            .fixedSize(horizontal: false, vertical: true)
            if let hint = step.hint {
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill").font(.ui(size: 14)).accessibilityHidden(true)
                    Text(hint).font(.ui(size: 15, weight: .semibold))
                    Spacer(minLength: 8)
                    Button("Skip") { skip(step) }
                        .font(.ui(size: 14, weight: .medium)).foregroundColor(Mono.label)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityLabel("Skip this step")
                }
                .foregroundColor(.tourBloom)
            } else {
                Button { Haptics.selection(); if index == 0 { tour.choose(tour: true) } else { tour.advance() } } label: { Text(step.button) }
                    .buttonStyle(.bentoPrimary)
                    .padding(.top, 4)
                if index == 0 {
                    Button("Not now") { Haptics.selection(); tour.choose(tour: false) }
                        .font(.ui(size: 14, weight: .medium)).foregroundColor(Mono.label)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .background(shape.fill(Color(red: 0.1, green: 0.1, blue: 0.105)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .contentShape(shape)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .id(index)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    private func skip(_ step: TourStep) {
        Haptics.selection()
        tour.advance()
        if case .openedTab(let tab)? = step.action { onTab(tab) }
    }
}

private extension Color {
    /// The tour's own colour: a soft, slightly warm white that glows.
    static let tourBloom = Color(hex: "#FBF8F2")
}

/// The whole screen with a rounded opening in it, which glides from one feature to the next.
private struct TourCutout: Shape {
    var hole: CGRect
    var radius: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(hole.animatableData, radius) }
        set { hole.animatableData = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if hole.width > 1, hole.height > 1 {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: min(radius, hole.height / 2), height: min(radius, hole.height / 2)),
                                style: .continuous)
        }
        return path
    }
}
