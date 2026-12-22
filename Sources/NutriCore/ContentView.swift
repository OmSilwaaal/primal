import SwiftUI

enum AppTab: Int, Hashable, Comparable {
    case home, map, scan, data, profile
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Screens that used to be tabs. They're pushed onto the Home or Profile navigation stack, so they get the
/// system back button (named after the screen they came from) and swipe-from-the-edge to go back.
enum SecondaryScreen: Hashable { case raw, sun, friends }

extension SecondaryScreen {
    @ViewBuilder var destination: some View {
        switch self {
        case .raw: RawHubView().pushedScreen()
        case .sun: SunView().pushedScreen()
        case .friends: FriendsView().pushedScreen()
        }
    }
}

extension View {
    /// The root of a tab's NavigationStack: lets ContentView's still backdrop show through (iOS 18+). iOS 17 can't
    /// clear the stack's background, so there the tab draws its own copy, which moves with the tab transition.
    @ViewBuilder func sharedBackdropRoot() -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(.clear, for: .navigation)
        } else {
            background { AppBackdrop() }
        }
    }

    /// A screen pushed onto a stack: the system navigation bar with only its back button, no background,
    /// so the screen's own header and the backdrop show through.
    func pushedScreen() -> some View {
        self
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

struct ContentView: View {
    @State private var tab: AppTab
    /// Which way the last tab change went, so screens glide in from the side of the tab that was tapped.
    @State private var forward = true
    /// Food search, when open: typed, or from Home's microphone, listening straight away. One value, so the sheet
    /// can't open with a stale "listening" (two separate flags set together reached the sheet as the old one).
    @State private var search: SearchOpening?
    @State private var childHidesTabBar = false
    /// The kept-alive tabs opened so far.
    @State private var visited: Set<AppTab> = []
    /// A screen is pushed on Home's or Profile's stack (Settings, Goals): page swiping steps aside for its back-swipe.
    @State private var showsPushedScreen = false
    /// The daily brief is over the app: on the first launch of the day, or opened from Profile (see `DailyBriefGate`).
    @State private var briefUp = DailyBriefGate.claim()
    /// Whether the brief that's up came with the launch (only then does it carry on the launch animation's rune).
    @State private var briefFromLaunch = true
    @Environment(\.scenePhase) private var scenePhase

    @State private var tour = AppTour.shared
    /// Pages following a swipe (see PageSwipe.swift).
    @State private var pager = PagePager()
    @State private var width: CGFloat = 0
    /// Map and Scan while pages glide: the one being left stays until it's off the screen, the one being swiped to
    /// is built as it arrives, so neither the camera nor the map starts up in the middle of the movement.
    @State private var leaving: AppTab?
    @State private var awaiting: AppTab?
    /// Drawn in place of Map and Scan while a swipe brings one in.
    @State private var placeholder: AppTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HealthPrimingView.pendingKey) private var healthPrimingPending = false

    /// The tour starts by itself once nothing else is up: no brief, no Apple Health offer, the app in front.
    private var tourCanStart: Bool {
        !briefUp && !healthPrimingPending && search == nil && scenePhase == .active && !tour.isRunning && AppTour.isDue
    }

    init(initialTab: AppTab = .home) { _tab = State(initialValue: initialTab) }

    private func openBrief() {
        guard !briefUp else { return }
        briefFromLaunch = false
        withAnimation(.easeInOut(duration: 0.4)) { briefUp = true }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // One backdrop for every tab, outside the transition, so only the content glides when the tab changes
            // and the photo never slides or zooms. Pushed screens and sheets still draw their own.
            // On Data it becomes the centred card's scene, crossfading as the wheel turns.
            AppBackdrop(followsScenes: true)

            // Home, Data and Profile stay alive once opened: switching back is an instant cross-fade with nothing
            // rebuilt, reloaded or re-laid-out mid-animation (that rebuild was what made tabs stutter and shift).
            // Map and Scan are built fresh each time, so the camera and location stop when you leave them.
            ZStack {
                ForEach([AppTab.home, .data, .profile], id: \.self) { t in
                    if visited.contains(t) || tab == t {
                        page(t)
                            // Under the brief nothing shows, so the page's continuous drawing (the 3D trophy, the
                            // tiles' light) pauses while it's up and its entrance has the GPU to itself.
                            .environment(\.pageVisible, tab == t && !briefUp)
                            .modifier(PageSlide(pager: pager, index: t.rawValue, selected: tab == t, width: width))
                            .allowsHitTesting(tab == t)
                            .accessibilityHidden(tab != t)
                    }
                }
                if let t = placeholder {
                    PagePlaceholder(tab: t)
                        .modifier(PageSlide(pager: pager, index: t.rawValue, selected: true, width: width))
                        .id(t)
                        .transition(.opacity)
                }
                if builds(.map) {
                    PlacesMapView()
                        .modifier(PageSlide(pager: pager, index: AppTab.map.rawValue, selected: true, width: width))
                        .transition(.opacity)
                }
                if builds(.scan) {
                    CameraView(onClose: { select(.home) })
                        .modifier(PageSlide(pager: pager, index: AppTab.scan.rawValue, selected: true, width: width))
                        .transition(.opacity)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            // Hidden under the daily brief, fading in as it's swiped away.
            .revealedByBrief(briefUp)
            // Swipe sideways to turn the page.
            .background {
                PageSwipeRecognizer(enabled: !childHidesTabBar && !showsPushedScreen && !tour.isRunning && !briefUp,
                                    began: beginSwipe,
                                    moved: { points in
                                        let by = pages(points)
                                        pager.follow(by, page: tab.rawValue, last: AppTab.profile.rawValue)
                                        let next = AppTab(rawValue: tab.rawValue + (by > 0 ? 1 : -1))
                                        let sketch = next == .map || next == .scan ? next : nil
                                        if placeholder != sketch { placeholder = sketch }
                                    },
                                    ended: endSwipe)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }

            if !childHidesTabBar {
                VitalisTabBar(selected: tab) { select($0) }
                    .revealedByBrief(briefUp)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(35)
            }

            if tour.isRunning {
                TourOverlay { select($0, forTour: true) }.transition(.opacity).zIndex(55)
            }

            if tour.opening != nil {
                HomeOpener(covered: { tour.openerCovered() }, finished: { tour.openerFinished() }).zIndex(58)
            }

            ToastOverlay().zIndex(60)

            if briefUp {
                DailyBrief(fromLaunch: briefFromLaunch) {
                    briefUp = false
                    Task { await TrophyScene.preload() }   // ready for the next time it's opened
                }
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        // The kept-alive page beside this one is built while nothing is moving, so the first swipe to it is smooth too.
        .task(id: tab) {
            guard let beside: AppTab = [.map: .home, .scan: .data, .data: .profile, .profile: .data][tab],
                  !visited.contains(beside) else { return }
            try? await Task.sleep(for: .seconds(0.9))
            if !Task.isCancelled, !pager.moving { visited.formUnion([tab, beside]) }
        }
        .task(id: tourCanStart) {
            guard tourCanStart else { return }
            // Let the launch animation finish and Home settle first.
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled, tourCanStart { tour.start() }
        }
        .onChange(of: tour.isRunning) { _, on in if on { select(.home, forTour: true) } }
        .onChange(of: search == nil) { _, closed in if closed { tour.did(.searchedFood) } }
        .onChange(of: briefUp) { _, up in if !up { tour.did(.sawBrief) } }
        .onDisappear { tour.stop() }
        // Opened again from Profile, or the first time the app comes to the front on a new day.
        .onReceive(NotificationCenter.default.publisher(for: DailyBriefGate.openRequest)) { _ in openBrief() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !briefUp, DailyBriefGate.claimDay() { openBrief() }
        }
        .onPreferenceChange(HidesTabBarKey.self) { hidden in
            withAnimation(Motion.small) { childHidesTabBar = hidden }
        }
        .onPreferenceChange(ShowsPushedScreenKey.self) { showsPushedScreen = $0 }
        // A standard sheet: swipe down to dismiss, like any iOS search or compose screen.
        .sheet(item: $search) { opening in
            SearchView(onClose: { search = nil }, startsListening: opening == .voice)
                .presentationBackground(Color.ncBg)
        }
        .tint(Mono.text)
        .background(Color.ncBg.ignoresSafeArea())
        .onAppear {
            pager.arriving = { if awaiting != nil { withAnimation(Motion.small) { awaiting = nil; placeholder = nil } } }
            pager.arrived = {
                if leaving != nil { leaving = nil }
                if awaiting != nil { withAnimation(Motion.small) { awaiting = nil } }
                if placeholder != nil { placeholder = nil }
            }
            Backdrop.prewarm()
            if SceneMixer.shared.active != (tab == .data) { SceneMixer.shared.active = tab == .data }
        }
    }

    @ViewBuilder private func page(_ t: AppTab) -> some View {
        switch t {
        case .home: DashboardView(onSearch: { search = .typing },
                                  onVoice: { search = .voice })
        case .data: MicronutrientsView()
        case .profile: ProfileView()
        default: EmptyView()
        }
    }

    /// Whether Map or Scan exists right now.
    private func builds(_ t: AppTab) -> Bool { (tab == t && awaiting != t) || leaving == t }

    // MARK: Swiping

    /// Points across the screen as pages along the tab bar (Home, Map, Scan, Data, Profile).
    private func pages(_ points: CGFloat) -> Double {
        let forwards = UIView.userInterfaceLayoutDirection(for: .unspecified) == .rightToLeft ? points : -points
        return Double(forwards / max(1, width))
    }

    private func beginSwipe() {
        // Let go of anything being typed, and have both neighbours there to come in.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let near = [tab.rawValue - 1, tab.rawValue + 1].compactMap(AppTab.init).filter { [.home, .data, .profile].contains($0) }
        if !near.allSatisfy(visited.contains) || !visited.contains(tab) { visited.formUnion(near + [tab]) }
        pager.grab(page: tab.rawValue)
    }

    /// A flick, or a drag past a third of the screen, turns the page; anything less springs back.
    private func endSwipe(_ points: CGFloat, _ speed: CGFloat) {
        let moved = pages(points), velocity = pages(speed)
        let by = abs(velocity) > 0.9 ? (velocity > 0 ? 1 : -1) : abs(moved) > 0.33 ? (moved > 0 ? 1 : -1) : 0
        // A flick back the way it came cancels the turn rather than turning the other way.
        let next = AppTab(rawValue: tab.rawValue + (Double(by) * moved > 0 ? by : 0)) ?? tab
        if next != tab {
            if tab == .map || tab == .scan { leaving = tab }
            awaiting = next == .map || next == .scan ? next : nil
            turn(to: next)
        }
        pager.release(to: next.rawValue, velocity: velocity, instant: reduceMotion)
    }

    /// The tab itself changes as the finger lifts; the pages are already on their way.
    private func turn(to new: AppTab) {
        Haptics.selection()
        forward = new > tab
        tab = new
        showScenes(for: new)
    }

    private func showScenes(for new: AppTab) {
        // Data's scenes fade in and out a little slower than the content, so the photo change reads as one move.
        if SceneMixer.shared.active != (new == .data) {
            withAnimation(Motion.sheet) { SceneMixer.shared.active = new == .data }
        }
    }

    private func select(_ new: AppTab, forTour: Bool = false) {
        guard new != tab, forTour || tour.allows(new) else { return }
        defer { tour.did(.openedTab(new)) }
        Haptics.selection()
        // Set the direction first, then change tab on the next pass, so the outgoing screen's removal
        // transition already knows which way to go.
        forward = new > tab
        // Only write what changes: every write re-renders whatever reads it, mid-switch.
        if !visited.contains(tab) || !visited.contains(new) { visited.formUnion([tab, new]) }
        pager.cancel()
        withAnimation(Motion.small) { tab = new }
        showScenes(for: new)
    }
}

// MARK: - Page visibility

extension EnvironmentValues {
    /// False on a tab kept alive behind the current one: continuous animations there pause (nothing to see).
    @Entry var pageVisible: Bool = true
}

// MARK: - Pushed screens

/// Set by Home and Profile while a screen is pushed on their stack.
struct ShowsPushedScreenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

// MARK: - Tab bar
/// Floating glass island 14 pt from the edges: Liquid Glass on iOS 26, blurred material before that.
/// Five equal tabs, each an SF Symbol over an 11 pt label; the selected one is a solid white pill with dark text and
/// icon that slides between tabs. Monochrome.
///
/// Like the system Liquid Glass tab bar, it can be scrubbed: press anywhere on it and a clear glass lens appears
/// under your finger, the island swells slightly, and the tab under the lens grows. Slide along the bar to move the
/// lens (a tick as it crosses each tab) and let go to switch. The gesture only covers the island itself, so it never
/// takes drags from content above it (the map's filter wheel).
struct VitalisTabBar: View {
    let selected: AppTab
    let onSelect: (AppTab) -> Void
    @Namespace private var indicator
    /// The finger's x along the bar while pressing or scrubbing; nil when not touching.
    @State private var touchX: CGFloat?
    /// True while a finger is down; it also falls back to false when the system takes the touch away.
    @GestureState private var scrubbing = false
    @State private var hovered: AppTab?
    @State private var barWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let inset: CGFloat = 5
    private let tabs: [(tab: AppTab, label: String, icon: String, selectedIcon: String)] = [
        (.home, "Home", "house", "house.fill"),
        (.map, "Map", "map", "map.fill"),
        (.scan, "Scan", "viewfinder", "viewfinder"),
        (.data, "Data", "chart.bar", "chart.bar.fill"),
        (.profile, "Profile", "person", "person.fill"),
    ]

    private var itemWidth: CGFloat { max(1, (barWidth - inset * 2) / CGFloat(tabs.count)) }

    private func tab(at x: CGFloat) -> AppTab {
        let i = Int(((x - inset) / itemWidth).rounded(.down))
        return tabs[min(tabs.count - 1, max(0, i))].tab
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.tab) { item in
                let on = selected == item.tab
                let lifted = hovered == item.tab
                // Buttons stay for VoiceOver, Switch Control and keyboards; touch goes through the scrub gesture.
                Button { onSelect(item.tab) } label: {
                    tabLabel(item, on: on)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .scaleEffect(lifted && !reduceMotion ? 1.22 : 1)
                    .animation(Motion.small, value: lifted)
                    .background {
                        if on && touchX == nil {
                            Capsule().fill(Mono.text)
                                .matchedGeometryEffect(id: "tab", in: indicator)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .tourTarget(.tab(item.tab))
                .accessibilityLabel(LocalizedStringKey(item.label))
                .accessibilityAddTraits(on ? .isSelected : [])
                // Labels stay at standard size (like the system tab bar); long-press shows them enlarged.
                .accessibilityShowsLargeContentViewer {
                    Image(systemName: item.selectedIcon)
                    Text(LocalizedStringKey(item.label))
                }
            }
        }
        .padding(inset)
        .background { lens }
        .animation(Motion.small, value: selected)
        .animation(Motion.small, value: touchX == nil)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .modifier(GlassIsland())
        .scaleEffect(touchX != nil && !reduceMotion ? 1.025 : 1)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .highPriorityGesture(scrub)
        .onChange(of: scrubbing) { _, on in if !on { DispatchQueue.main.async { if touchX != nil { withAnimation(Motion.small) { touchX = nil; hovered = nil } } } } }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func tabLabel(_ item: (tab: AppTab, label: String, icon: String, selectedIcon: String), on: Bool) -> some View {
        // The active pill hides while scrubbing (the lens takes over), so its dark ink switches back to white too.
        let solid = on && touchX == nil
        return VStack(spacing: 3) {
            Image(systemName: on ? item.selectedIcon : item.icon)
                .font(.system(size: 19, weight: on ? .semibold : .regular))
                .symbolEffect(.bounce, value: on)
                .frame(height: 24)
            Text(item.label)
                .font(.system(size: 11, weight: on ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundColor(solid ? Mono.onWhite : on ? Mono.text : Mono.label)
    }

    /// The clear glass bubble that follows the finger, a little taller than the island like the system's.
    @ViewBuilder private var lens: some View {
        if let touchX {
            let w = itemWidth + 14
            let x = min(max(touchX, inset + itemWidth / 2), barWidth - inset - itemWidth / 2)
            LensBubble()
                .frame(width: w, height: 66)
                .position(x: x, y: 31)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($scrubbing) { _, active, _ in active = true }
            .onChanged { value in
                let x = value.location.x
                if touchX == nil { Haptics.tap() }
                touchX = x
                let t = tab(at: x)
                if t != hovered {
                    if hovered != nil { Haptics.selection() }
                    hovered = t
                }
            }
            .onEnded { value in
                let t = tab(at: value.location.x)
                touchX = nil
                hovered = nil
                onSelect(t)
            }
    }
}

/// The scrub lens: clear Liquid Glass on iOS 26 (it bends what's under it), a bright-edged clear capsule before that.
private struct LensBubble: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.clear
                .glassSheen(in: Capsule(), strength: 1)
                .glassEffect(.clear, in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        } else {
            Capsule().fill(Color.white.opacity(0.1))
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .glassSheen(in: Capsule(), strength: 1)
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                .environment(\.colorScheme, .dark)
        }
    }
}

/// Liquid Glass where available; otherwise a thin blurred material with a hairline edge and soft shadow.
private struct GlassIsland: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            // Accessibility settings: an opaque island with a clear edge.
            content
                .background(Color.ncSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(contrast == .increased ? 0.5 : 0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        } else if #available(iOS 26.0, *) {
            // Not .interactive(): interactive glass catches drags ~24 pt beyond its edge and scrubs between tabs,
            // which stole horizontal drags from content just above the bar (the map's filter wheel).
            // .clear with a light ink tint: as see-through as the rest of the app, labels still legible.
            content.glassSheen(in: Capsule(), strength: 0.7).glassEffect(.clear.tint(Mono.ink.opacity(0.18)), in: Capsule())
        } else {
            content
                .glassSheen(in: Capsule(), strength: 0.7)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        }
    }
}

/// How food search was opened.
enum SearchOpening: String, Identifiable {
    case typing, voice
    var id: String { rawValue }
}
