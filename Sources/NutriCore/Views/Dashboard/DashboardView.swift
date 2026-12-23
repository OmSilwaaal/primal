import SwiftUI
import SwiftData
import WidgetKit
import CoreLocation

// MARK: - Home
struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var meals: [MealEntry]
    @Query private var profiles: [UserProfile]
    @Query private var hydrations: [DailyHydration]
    @Query private var sunSessions: [SunSession]
    @AppStorage(RawSettings.sunGoalKey) private var sunGoal = 30
    /// Apple Watch "time in daylight" per day, from Health.
    @State private var daylight: [Date: Double] = [:]
    @StateObject private var healthManager = HealthKitManager.shared

    var onSearch: () -> Void = {}
    /// Add food for a day gone by.
    var onSearchDay: (Date) -> Void = { _ in }
    /// Home's microphone: opens food search already listening.
    var onVoice: () -> Void = {}
    @State private var pushed: SecondaryScreen?
    @State private var showAsk = false
    @State private var showWater = false
    @State private var editingMeal: MealEntry?
    @State private var showSun = false
    /// Bumped after adding water / time outside, to play the tile's drawing animation.
    @State private var waterRipple = 0
    @State private var sunSpin = 0
    @State private var showWeather = false
    /// One coarse fix for the weather, only once location is allowed (asked from the weather button).
    @StateObject private var weatherLocation = LocationManager(continuous: false)
    @ObservedObject private var weather = WeatherService.shared
    /// The day Home shows. Past days are view-only.
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    /// The day it was when Home last looked. Past midnight, Home on that day moves on to the new today, so it
    /// doesn't sit on "Yesterday" with adding switched off (no + on Water and Sun).
    @State private var lastToday = Calendar.current.startOfDay(for: .now)
    @AppStorage(HealthPrimingView.pendingKey) private var healthPrimingPending = false

    // Rearranging Home (see HomeLayout): the order, whether it is being rearranged, and the tile being dragged.
    @AppStorage(HomeLayout.storageKey) private var storedLayout = ""
    @State private var order: [HomeSection] = HomeLayout.order(from: UserDefaults.standard.string(forKey: HomeLayout.storageKey) ?? "")
    @State private var editing = false
    @State private var dragging: HomeSection?
    /// Where the dragged tile's centre is, and where in the tile it was picked up.
    /// Where the carried tile is. Kept out of the view's own state so following the finger redraws only that
    /// tile, not the whole of Home, on every frame of a drag.
    @State private var drag = HomeDrag()
    /// The selected day's meals, worked out once per change rather than on every redraw.
    @State private var memo = HomeDayMemo()
    /// Taps are ignored until then: the touch that carried a tile also ends with a lift of the finger, which
    /// mustn't count as a tap on whatever it was dropped over.
    @State private var quietUntil = Date.distantPast
    /// True while a hold-and-drag is under way; resets on its own if the touch is cancelled.
    @State private var frames: [HomeSection: CGRect] = [:]
    @Environment(\.page) private var page
    private static let space = "homeTiles"

    init(onSearch: @escaping () -> Void = {}, onVoice: @escaping () -> Void = {}, onSearchDay: @escaping (Date) -> Void = { _ in }) {
        self.onSearch = onSearch
        self.onSearchDay = onSearchDay
        self.onVoice = onVoice
        // Rows back to the start of the month (eating cycle) or the date wheel's history, whichever is earlier.
        // Days are filtered in memory so the view survives midnight.
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let month = cal.dateInterval(of: .month, for: today)?.start ?? today
        let history = cal.date(byAdding: .day, value: -(EatingCycle.historyDays - 1), to: today) ?? today
        let cutoff = min(month, history)
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= cutoff }, sort: \.date)
        _hydrations = Query(filter: #Predicate<DailyHydration> { $0.date >= cutoff }, sort: \.date)
        _sunSessions = Query(filter: #Predicate<SunSession> { $0.start >= cutoff }, sort: \.start)
    }

    private var baseGoals: NutrientGoals { profiles.first.map(NutrientGoals.from) ?? .default }
    private var isToday: Bool { Calendar.current.isDateInToday(selectedDay) }
    /// Active energy from Apple Health is only fetched for today, so past days use the base target.
    private var goals: NutrientGoals {
        isToday ? .today(for: profiles.first, activeEnergy: healthManager.todayActiveEnergy) : baseGoals
    }
    private var dayMeals: [MealEntry] { memo.meals(on: selectedDay, from: meals) }
    /// A day as a range of times: comparing dates is much cheaper than asking the calendar about each one.
    static func dayRange(_ day: Date) -> Range<Date> {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        return start..<(cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }
    /// Minutes outside: manual sessions or Apple Watch daylight, whichever is larger (they can overlap).
    private var daySunMinutes: Double {
        let cal = Calendar.current
        let manual = sunSessions.filter { cal.isDate($0.start, inSameDayAs: selectedDay) }.reduce(0) { $0 + $1.minutes }
        return max(manual, daylight[cal.startOfDay(for: selectedDay)] ?? 0)
    }
    private var dayHydration: DailyHydration? {
        hydrations.first(where: { Calendar.current.isDate($0.date, inSameDayAs: selectedDay) })
    }
    private var lastManualSun: SunSession? {
        sunSessions.last { $0.source == "manual" && Calendar.current.isDateInToday($0.start) }
    }
    private var todaysMeals: [MealEntry] {
        let range = Self.dayRange(.now)
        return meals.filter { range.contains($0.date) }
    }
    private var todaysHydration: DailyHydration? {
        hydrations.first(where: { Calendar.current.isDateInToday($0.date) })
    }

    /// Ask appears in place (it brings itself in), without the cover's own slide.
    private func openAsk() {
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { showAsk = true }
    }

    /// Creates today's hydration row if it doesn't exist yet.
    private func ensureRecords() {
        if todaysHydration == nil { modelContext.insert(DailyHydration()) }
        try? modelContext.save()
    }

    private var drinksMl: Double { (dayHydration?.waterOunces ?? 0) * WaterSheet.mlPerOunce }
    private var foodWaterMl: Double { FoodWater.millilitres(in: dayMeals) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Bento.gap) {
                    BentoHomeHeader(day: selectedDay, onToday: isToday ? nil : { select(Calendar.current.startOfDay(for: .now)) },
                                    weather: weather.current, onWeather: gate(openWeather), onAsk: gate(openAsk)) {
                        DaySummaryCard(day: selectedDay, calories: dayMeals.totalCalories, goal: goals.calories,
                                       protein: dayMeals.totalProtein, carbs: dayMeals.totalCarbs, fat: dayMeals.totalFat,
                                       waterLitres: (drinksMl + foodWaterMl) / 1000, sunMinutes: daySunMinutes)
                    }
                    .padding(.top, 8)
                    .id("header")
                    // The first-open reminder under the chat button hangs over the tile below.
                    .zIndex(1)
                    // While rearranging, the edit bar takes the header's place.
                    .opacity(editing ? 0 : 1)
                    .allowsHitTesting(!editing)

                    // The tiles, in the order chosen (touch and hold one to rearrange them).
                    ForEach(Array(order.enumerated()), id: \.element) { index, section in
                        arranged(section, index: index)
                    }
                }
                .coordinateSpace(name: Self.space)
                // One frosted panel behind every tile under the calorie section, worked out from the tiles' slots
                // (not their drawn positions), so it follows the order as tiles are carried in and out of it.
                .background(alignment: .topLeading) {
                    if let rect = groupRect {
                        HomeGroupPanel()
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                            .animation(Motion.small, value: rect)
                            .allowsHitTesting(false)
                    }
                }
                // Touch and hold a tile to lift it (see HomeHoldRecognizer: a swipe always scrolls the page).
                .background {
                    HomeHoldRecognizer(canBegin: { !AppTour.shared.isRunning && section(at: $0) != nil },
                                       began: { point in if let s = section(at: point) { pickUp(s, at: point.y) } },
                                       moved: { carry(to: $0.y) },
                                       ended: { drop() })
                }
                .onPreferenceChange(HomeSectionFrames.self) { frames = $0 }
                .padding(.horizontal, Bento.margin)
                .padding(.bottom, 120)
            }
            .scrollDisabled(dragging != nil || AppTour.shared.isRunning)
            // The tour brings what it's pointing at into view.
            .onChange(of: AppTour.shared.index) { _, _ in
                guard let step = AppTour.shared.step, step.tab == .home else { return }
                endEditing()
                if !isToday { select(Calendar.current.startOfDay(for: .now)) }
                withAnimation(Motion.page) {
                    switch step.target {
                    case .addFood: scroller.scrollTo(HomeSection.addFood, anchor: .center)
                    case .water: scroller.scrollTo(HomeSection.waterSun, anchor: .center)
                    case .ring: scroller.scrollTo(HomeSection.calories, anchor: .top)   // room for the card below
                    default: scroller.scrollTo("header", anchor: .top)
                    }
                }
            }
            }
            .glassLightFollowsScroll()
            .sharedBackdropRoot()
            .overlay(alignment: .top) {
                if editing {
                    HomeEditBar { endEditing() }
                        .padding(.horizontal, Bento.margin)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .onChange(of: storedLayout) { _, stored in
                // Reset from Settings.
                let saved = HomeLayout.order(from: stored)
                if saved != order, dragging == nil { withAnimation(Motion.page) { order = saved } }
            }
            .onPageVisible { if !$0 { endEditing() } }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Home") // names the back button on pushed screens
            .navigationDestination(item: $pushed) { $0.destination }
            .sheet(item: $editingMeal) { MealEditSheet(meal: $0) }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: PerfScript.ask)) { note in
                if note.object as? Bool == true { openAsk() } else { NotificationCenter.default.post(name: AskChatView.closeRequest, object: nil) }
            }
            // Screenshots: `-uiTestWater` / `-uiTestSun` / `-uiTestWeather` open those sheets.
            .task {
                try? await Task.sleep(for: .milliseconds(800))
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-uiTestWater") { showWater = true }
                if args.contains("-uiTestSun") { showSun = true }
                if args.contains("-uiTestWeather") { openWeather() }
            }
            #endif
            // Over the page rather than a sheet: Ask blurs Home itself, then brings it back into focus.
            .fullScreenCover(isPresented: $showAsk) {
                AskChatView(meals: meals, isPresented: $showAsk).presentationBackground(.clear)
            }
            .onChange(of: showAsk) { _, up in
                page?.covered = up
                if !up { AppTour.shared.did(.asked) }
            }
            .onChange(of: showWater) { _, up in if !up { AppTour.shared.did(.openedWater) } }
            .sheet(isPresented: $showWater) {
                WaterSheet(drinksMl: drinksMl, foodMl: foodWaterMl, onAdd: { ml in
                    guard !AppTour.shared.isRunning else {
                        // Practice, during the tour: the tile ripples, nothing is saved.
                        waterRipple += 1
                        Haptics.success()
                        ToastCenter.shared.show(String(localized: "Nice! Practice only, nothing was saved"), branded: true)
                        return
                    }
                    guard let hydration = todaysHydration else { return }
                    let ounces = ml / WaterSheet.mlPerOunce
                    withAnimation(Motion.page) { hydration.waterOunces += ounces }
                    try? modelContext.save()
                    healthManager.saveDietaryWater(ounces: ounces)
                    waterRipple += 1
                    Haptics.success()
                    ToastCenter.shared.show("Added \(Int(ml)) ml water", branded: true)
                }, onRemove: { ml in
                    guard let hydration = todaysHydration else { return }
                    let ounces = min(ml / WaterSheet.mlPerOunce, hydration.waterOunces)
                    withAnimation(Motion.page) { hydration.waterOunces -= ounces }
                    try? modelContext.save()
                    healthManager.removeDietaryWater(ounces: ounces)
                    ToastCenter.shared.show("Removed \(Int(ml.rounded())) ml water")
                })
            }
            .sheet(isPresented: $showSun) {
                SunSheet(minutes: daySunMinutes, goal: sunGoal, lastAdded: lastManualSun?.minutes, onAdd: { minutes in
                    let session = SunSession()
                    session.start = .now
                    session.minutes = minutes
                    session.source = "manual"
                    withAnimation(Motion.page) { modelContext.insert(session) }
                    try? modelContext.save()
                    sunSpin += 1
                    Haptics.success()
                    ToastCenter.shared.show("Added \(Int(minutes)) min outside", branded: true)
                }, onRemoveLast: {
                    guard let session = lastManualSun else { return }
                    let minutes = Int(session.minutes)
                    withAnimation(Motion.page) { modelContext.delete(session) }
                    try? modelContext.save()
                    ToastCenter.shared.show("Removed \(minutes) min outside")
                })
            }
            .bottomPanel(isPresented: $showWeather, fraction: 0.46) {
                WeatherSheet(status: weatherLocation.authorizationStatus, location: weatherLocation.location) {
                    weatherLocation.requestPermission()
                }
            }
            .task(id: weatherLocation.authorizationStatus) {
                if [.authorizedWhenInUse, .authorizedAlways].contains(weatherLocation.authorizationStatus) {
                    weatherLocation.requestOnce()
                }
            }
            .onChange(of: profiles.first?.needsCarefulFoodTips) { _, _ in FoodSafety.update(from: profiles.first) }
            .onChange(of: weatherLocation.location) { _, location in
                if let location { Task { await weather.refresh(location: location) } }
            }
            // Offered once after profile setup, explaining what's read and written before the system prompt.
            .sheet(isPresented: $healthPrimingPending) {
                HealthPrimingView { healthPrimingPending = false }
                    .presentationDetents([.large])
                    .presentationBackground(Color.ncBg)
            }
            .task {
                ensureRecords()
                logRecurringMeals()
                FoodSafety.update(from: profiles.first)
                await healthManager.fetchTodayData()
                daylight = await healthManager.dailyDaylightMinutes(days: EatingCycle.historyDays)
                publishSnapshot()
                await SocialService.shared.sync(meals: meals)
            }
            .onChange(of: todaySnapshot) { _, _ in publishSnapshot() }
            // Back on Home from another tab (or Settings): anything recurring that has come due.
            // Once the page has finished arriving.
            .onPageVisible { visible in
                guard visible else { return }
                Task { try? await Task.sleep(for: .seconds(0.7)); logRecurringMeals() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                followNewDay()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    followNewDay()
                    ensureRecords()
                    logRecurringMeals()
                    refreshOutside()
                }
            }
        }
        .preference(key: ShowsPushedScreenKey.self, value: pushed != nil)
    }

    /// Recurring meals due by now (Settings → Recurring meals) log themselves, once a day.
    private func logRecurringMeals() {
        let logged = RecurringMeals.logDue(in: modelContext)
        guard !logged.isEmpty else { return }
        Haptics.success()
        let names = logged.map(\.shortName).joined(separator: ", ")
        ToastCenter.shared.show(String(localized: "Logged — \(names)"), branded: true)
    }

    // MARK: Tiles

    @ViewBuilder private func content(_ section: HomeSection) -> some View {
        switch section {
        case .dates:
            // Past days: scroll the drum back; the tiles below follow the day it lands on (view-only).
            DateWheel(days: EatingCycle.history(meals: meals, calorieGoal: baseGoals.calories),
                      selected: selectedDay, onSelect: { day in if tapsAllowed { select(day) } })
                .equatable()   // the same days: nothing to lay out again when the rest of Home changes
                // To the screen's edges, or inside the panel to its edges.
                .padding(.horizontal, isGrouped(.dates) ? -Self.groupInset : -Bento.margin)
                // Back to today sits at the wheel's right end (where today is), so the title never squeezes.
                .overlay(alignment: .trailing) {
                    if !isToday {
                        Button(action: gate { select(Calendar.current.startOfDay(for: .now)) }) {
                            Label("Today", systemImage: "arrow.uturn.forward").labelStyle(.titleAndIcon)
                                .font(.ui(size: 13, weight: .semibold)).foregroundColor(Mono.onWhite)
                                .padding(.horizontal, 12).frame(height: 34)
                                .background(Capsule().fill(Mono.text))
                                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .accessibilityHint("Shows today")
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .animation(Motion.small, value: isToday)
        case .calories:
            CalorieTile(total: dayMeals.totalCalories, goal: goals.calories, isToday: isToday,
                        burned: isToday ? healthManager.todayActiveEnergy : 0,
                        added: isToday ? goals.calories - baseGoals.calories : 0, macros: [
                ("Protein", dayMeals.totalProtein, goals.protein),
                ("Carbs", dayMeals.totalCarbs, goals.carbohydrates),
                ("Fat", dayMeals.totalFat, goals.fat),
            ])
            .tourTarget(.ring)
        case .addFood:
            // Logging is for today; on a past day the bar steps aside (it shows while rearranging).
            if isToday || editing {
                AddFoodBar(onSearch: gate(onSearch), onVoice: gate(onVoice))
                    .tourTarget(.addFood)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        case .waterSun:
            waterAndSun
        case .goals:
            Button(action: gate { Haptics.tap(); pushed = .goals }) { HomeGoalsTile(day: selectedDay, daylight: daylight) }
                .buttonStyle(PressScaleStyle())
                .accessibilityHint("Opens your goals")
        case .meals:
            MealsTile(meals: dayMeals, isToday: isToday, onAdd: gate { isToday ? onSearch() : onSearchDay(selectedDay) },
                      onAgain: { foods in
                          guard tapsAllowed else { return }
                          Haptics.success()
                          withAnimation(Motion.page) { MealLogger.logAgain(foods, in: modelContext) }
                          ToastCenter.shared.show(foods.count == 1 ? "Logged — \(foods[0].foodName.components(separatedBy: ",").first ?? foods[0].foodName)" : "Logged \(foods.count) foods", branded: true)
                      },
                      onEdit: { meal in if tapsAllowed { editingMeal = meal } },
                      onEditHome: beginEditing) { meal in
                guard tapsAllowed else { return }
                Haptics.success()
                let name = meal.foodName.components(separatedBy: ",").first ?? meal.foodName
                withAnimation(Motion.page) { MealLogger.delete(meal, in: modelContext) }
                ToastCenter.shared.show("Removed — \(name)")
            }
            // Each day's list fades in rather than snapping when the date changes.
            .id(selectedDay)
            .transition(.opacity.combined(with: .offset(y: 10)))
        }
    }

    private var waterAndSun: some View {
        BentoPair {
            Button(action: gate { showWater = true }) {
                BentoTile(title: "Water", value: String(format: "%.1f", (drinksMl + foodWaterMl) / 1000),
                          detail: "of \(String(format: "%.1f", WaterSheet.goalMl / 1000)) L",
                          progress: (drinksMl + foodWaterMl) / WaterSheet.goalMl, symbol: "drop",
                          art: .water, artPlacement: .band, artTrigger: waterRipple)
                    // The add cue, top right; the whole tile is the button.
                    .overlay(alignment: .topTrailing) { if isToday { addCue } }
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!isToday)
            .accessibilityHint(isToday ? "Adds water" : "")
            .tourTarget(.water)
        } right: {
            Button(action: gate { showSun = true }) {
                BentoTile(title: "Sun", value: "\(Int(daySunMinutes))", detail: "of \(sunGoal) min",
                          progress: sunGoal > 0 ? daySunMinutes / Double(sunGoal) : 0, symbol: "sun.max", art: .sun, artTrigger: sunSpin)
                    .overlay(alignment: .topTrailing) { if isToday { addCue } }
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!isToday)
            .accessibilityHint(isToday ? "Adds time outside" : "")
        }
    }

    private var addCue: some View {
        Image(systemName: "plus")
            .font(.ui(size: 13, weight: .bold)).foregroundColor(Mono.text)
            .frame(width: 28, height: 28)
            // A plain frosted circle rather than live glass: live glass inside a tile that's being carried can
            // drop out on the phone, which hid the + while moving water and sun.
            .background(Circle().fill(Color.white.opacity(0.16)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 0.75))
            .padding(10)
            .accessibilityHidden(true)
    }

    /// A tile in its slot. Touch and hold lifts it (and starts rearranging); keep moving and it follows the finger,
    /// the other tiles gliding out of its way into their new slots. Let go and it settles into its slot. While
    /// rearranging, what's inside the tiles doesn't respond, so nothing opens by accident.
    ///
    /// Smoothness: the lifted tile is never animated. It sits wherever the finger puts it (its slot change and its
    /// offset change together, in the same frame), and only the other tiles animate. Animating both was what made
    /// the lifted tile jump away from the finger and back whenever it passed another tile.
    private func arranged(_ section: HomeSection, index: Int) -> some View {
        let lifted = dragging == section
        return content(section)
            // Inside the panel, inset from its edges.
            .padding(.horizontal, isGrouped(section) ? Self.groupInset : 0)
            .animation(lifted ? nil : Motion.small, value: isGrouped(section))
            // While rearranging, a clear cover takes the touches, so the tile's own buttons and scrolling don't.
            .overlay { if editing { Color.clear.contentShape(Rectangle()) } }
            // Lifted, a soft shadow under it: a blurred shape behind the tile, not a shadow of the tile itself.
            // (Shadowing the tile flattened it into a picture every frame, which was slow and could make the
            // glass inside it, like water and sun's + buttons, disappear.)
            .background {
                Bento.shape.fill(Color.black.opacity(lifted ? 0.45 : 0))
                    .blur(radius: 20)
                    .offset(y: 14)
                    .allowsHitTesting(false)
            }
            .scaleEffect(lifted ? 1.03 : 1)
            .animation(Motion.small, value: lifted)
            .modifier(LiftOffset(drag: drag, lifted: lifted, slotCentre: slotCentre(section)))
            // The others glide into their new slots; the lifted one stays exactly under the finger.
            .animation(lifted ? nil : Motion.small, value: order)
            .zIndex(lifted ? 10 : 0)
            .background {
                GeometryReader { g in
                    Color.clear.preference(key: HomeSectionFrames.self, value: [section: g.frame(in: .named(Self.space))])
                }
            }
            // Room above the panel's first tile (outside the measured frame, so slots stay exact; see slotCentre).
            .padding(.top, section == firstGrouped ? Self.groupLead : 0)
            .animation(lifted ? nil : Motion.small, value: firstGrouped)
            .accessibilityActions {
                if editing {
                    Button("Move up") { move(section, by: -1) }
                    Button("Move down") { move(section, by: 1) }
                }
            }
    }

    /// Where a tile's centre sits in its slot, from the current order and each tile's height, so it's right the
    /// moment the order changes (measured frames arrive a frame later).
    private func slotCentre(_ section: HomeSection) -> CGFloat {
        slot(section).midY
    }

    /// A tile's slot (top and height) from the current order and each tile's measured height, including the room
    /// above the panel's first tile.
    private func slot(_ section: HomeSection) -> (minY: CGFloat, midY: CGFloat, maxY: CGFloat) {
        let first = firstGrouped
        var y = order.compactMap { frames[$0]?.minY }.min() ?? 0
        for s in order {
            let h = frames[s]?.height ?? 0
            if s == first, s != order.first { y += Self.groupLead }
            if s == section { return (y, y + h / 2, y + h) }
            if h > 0 { y += h + Bento.gap }
        }
        return (y, y, y)
    }

    // MARK: Grouping

    /// The panel's padding around its tiles, and the extra room between the calorie section and the panel.
    static let groupInset: CGFloat = 10
    static let groupLead: CGFloat = 12

    /// The tiles in the panel: everything after the calorie section in the current order.
    private var grouped: [HomeSection] {
        guard let i = order.firstIndex(of: .calories) else { return order }
        return Array(order[(i + 1)...])
    }

    private func isGrouped(_ section: HomeSection) -> Bool { grouped.contains(section) }

    /// The panel's first tile that has any height (Add food is hidden on past days).
    private var firstGrouped: HomeSection? {
        grouped.first { (frames[$0]?.height ?? 1) > 0 }
    }

    /// The panel, around the grouped tiles' slots; nil when nothing comes after the calorie section.
    private var groupRect: CGRect? {
        let shown = grouped.filter { (frames[$0]?.height ?? 0) > 0 }
        guard let first = shown.first, let last = shown.last,
              let width = order.compactMap({ frames[$0]?.width }).max() else { return nil }
        let top = slot(first).minY - Self.groupInset
        let bottom = slot(last).maxY + Self.groupInset
        return CGRect(x: 0, y: top, width: width, height: bottom - top)
    }

    /// The tile under a point in the tiles' stack, if a hold there may lift it. The meals' rows have their own menu
    /// on hold (with Edit Home in it, like an app icon's), so until Home is being rearranged that tile leaves the
    /// hold to them.
    private func section(at point: CGPoint) -> HomeSection? {
        guard let hit = order.first(where: { frames[$0]?.contains(point) == true }) else { return nil }
        return !editing && hit == .meals ? nil : hit
    }

    /// Lifts a tile under the finger (starting rearranging if it hadn't), keeping the point it was held by.
    private func pickUp(_ section: HomeSection, at y: CGFloat) {
        if !editing {
            Haptics.success()
            withAnimation(Motion.page) { editing = true }
        } else {
            Haptics.tap()
        }
        drag.centre = slotCentre(section)
        drag.grab = y - drag.centre
        dragging = section
    }

    /// The lifted tile follows the finger, swapping slots as it passes its neighbours.
    private func carry(to y: CGFloat) {
        guard let section = dragging else { return }
        drag.centre = y - (drag.grab ?? 0)
        snapIfNeeded(section)
    }

    /// Settles the lifted tile into its slot and finishes rearranging: letting go is the end of the move, so Home
    /// is back to normal straight away (no Done to tap). Also runs if the touch is cancelled.
    private func drop() {
        guard dragging != nil else { return }
        Haptics.selection()
        storedLayout = HomeLayout.encode(order)
        quietUntil = .now + 0.4
        withAnimation(Motion.page) {
            dragging = nil
            editing = false
        }
        drag.grab = nil
    }

    /// Swaps the lifted tile with a neighbour once its centre passes the neighbour's centre. Not animated here:
    /// each tile animates its own move (see `arranged`), except the lifted one.
    private func snapIfNeeded(_ section: HomeSection) {
        guard let i = order.firstIndex(of: section) else { return }
        if i + 1 < order.count, drag.centre > slotCentre(order[i + 1]) {
            Haptics.selection()
            order.swapAt(i, i + 1)
        } else if i > 0, drag.centre < slotCentre(order[i - 1]) {
            Haptics.selection()
            order.swapAt(i, i - 1)
        }
    }

    /// A tile's action, unless the touch that's ending was a hold that started rearranging (on the Home Screen,
    /// holding an app never opens it).
    private func gate(_ action: @escaping () -> Void) -> () -> Void {
        { if tapsAllowed { action() } }
    }

    /// Not while rearranging, nor for the lift of the finger that just dropped a tile.
    private var tapsAllowed: Bool { !editing && Date.now >= quietUntil }

    /// VoiceOver's way to rearrange: one slot at a time.
    private func move(_ section: HomeSection, by step: Int) {
        guard let i = order.firstIndex(of: section), order.indices.contains(i + step) else { return }
        withAnimation(Motion.small) { order.swapAt(i, i + step) }
        storedLayout = HomeLayout.encode(order)
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Moved \(section.name)"))
    }

    private func beginEditing() {
        guard !editing else { return }
        Haptics.success()
        withAnimation(Motion.page) { editing = true }
    }

    private func endEditing() {
        guard editing else { return }
        Haptics.tap()
        storedLayout = HomeLayout.encode(order)
        withAnimation(Motion.page) {
            editing = false
            dragging = nil
        }
    }

    /// Today's numbers for the widgets, whatever day Home is showing.
    private var todaySnapshot: WidgetSnapshot {
        let cal = Calendar.current
        let goals = NutrientGoals.today(for: profiles.first, activeEnergy: healthManager.todayActiveEnergy), calorieGoal = goals.calories, eaten = todaysMeals
        let drinksMl = (todaysHydration?.waterOunces ?? 0) * WaterSheet.mlPerOunce
        let manualSun = sunSessions.filter { cal.isDateInToday($0.start) }.reduce(0) { $0 + $1.minutes }
        return WidgetSnapshot(day: cal.startOfDay(for: .now), calories: todaysMeals.totalCalories, calorieGoal: calorieGoal,
                              waterLitres: (drinksMl + FoodWater.millilitres(in: todaysMeals)) / 1000, waterGoalLitres: WaterSheet.goalMl / 1000,
                              sunMinutes: max(manualSun, daylight[cal.startOfDay(for: .now)] ?? 0),
                              sunGoalMinutes: Double(sunGoal),
                              protein: eaten.totalProtein.rounded(), proteinGoal: goals.protein.rounded(),
                              carbs: eaten.totalCarbs.rounded(), carbGoal: goals.carbohydrates > 0 ? goals.carbohydrates.rounded() : nil,
                              fat: eaten.totalFat.rounded(), fatGoal: goals.fat.rounded(), burned: healthManager.todayActiveEnergy.rounded())
    }

    private func publishSnapshot() {
        if todaySnapshot.save() { WidgetCenter.shared.reloadAllTimelines() }
        WatchBridge.shared.send(todaySnapshot, meals: meals)
    }

    /// The weather card; asks for location the first time (the card explains why and offers the prompt).
    private func openWeather() {
        Haptics.tap()
        if [.authorizedWhenInUse, .authorizedAlways].contains(weatherLocation.authorizationStatus) {
            weatherLocation.requestOnce()
        }
        showWeather = true
    }

    /// Steps, activity, daylight and the weather, up to date again after time away.
    private func refreshOutside() {
        if [.authorizedWhenInUse, .authorizedAlways].contains(weatherLocation.authorizationStatus) {
            weatherLocation.requestOnce()
        }
        Task {
            await healthManager.fetchTodayData()
            daylight = await healthManager.dailyDaylightMinutes(days: EatingCycle.historyDays)
        }
    }

    /// Midnight has passed (while open, or while away): if Home was on today it moves on to the new today, and
    /// today's records (water) are made. Left on a past day on purpose, it stays there.
    private func followNewDay() {
        let today = Calendar.current.startOfDay(for: .now)
        guard today != lastToday else { return }
        let wasOnToday = selectedDay == lastToday
        lastToday = today
        ensureRecords()
        refreshOutside()
        if wasOnToday { select(today) }
    }

    /// Moves Home to another day; every section follows with the same smooth animation.
    private func select(_ day: Date) {
        let day = Calendar.current.startOfDay(for: day)
        guard day != selectedDay else { return }
        withAnimation(Motion.page) { selectedDay = day }
    }
}

// MARK: - Eating cycle
/// The cycle is the calendar month: one tick per day, past days marked by whether intake landed within
/// 90–110% of the calorie goal. Days with nothing logged stay neutral.
struct EatingCycle {
    enum Mark { case onTarget, offTarget, today, upcoming, empty }
    struct Day: Identifiable, Equatable { let id: Date; let mark: Mark; let weekday: String; let number: Int }

    /// How far back the date wheel goes.
    static let historyDays = 30

    let day: Int
    let length: Int
    /// One per day of the calendar month, with its date.
    let ticks: [(date: Date, mark: Mark)]
    /// The last `historyDays` days, oldest first, ending today.
    let history: [Day]

    init(meals: [MealEntry], calorieGoal: Double, now: Date = .now) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var kcalByDay: [Date: Double] = [:]
        for meal in meals { kcalByDay[cal.startOfDay(for: meal.date), default: 0] += meal.calories }

        func mark(_ date: Date) -> Mark {
            if date == today { return .today }
            if date > today { return .upcoming }
            guard let kcal = kcalByDay[date], calorieGoal > 0 else { return .empty }
            let p = kcal / calorieGoal
            return CalorieTarget.onTarget.contains(p) ? .onTarget : .offTarget
        }

        let month = cal.dateInterval(of: .month, for: today)!
        length = cal.range(of: .day, in: .month, for: today)?.count ?? 30
        day = cal.component(.day, from: today)
        ticks = (0..<length).map { i in
            let d = cal.date(byAdding: .day, value: i, to: month.start)!
            return (d, mark(d))
        }

        let f = Self.weekdayFormatter
        history = (0..<Self.historyDays).reversed().map { back in
            let d = cal.date(byAdding: .day, value: -back, to: today)!
            return Day(id: d, mark: mark(d), weekday: f.string(from: d).uppercased(), number: cal.component(.day, from: d))
        }
    }

    private static let weekdayFormatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE"; return f }()

    /// The date wheel's days, worked out once and kept until a meal, the goal or the day changes (Home redraws
    /// often, and this walks every meal logged).
    @MainActor static func history(meals: [MealEntry], calorieGoal: Double, now: Date = .now) -> [Day] {
        MealLogVersion.start()
        var hasher = Hasher()
        hasher.combine(meals.count)
        hasher.combine(MealLogVersion.value)
        hasher.combine(calorieGoal)
        hasher.combine(Calendar.current.startOfDay(for: now))
        hasher.combine(Locale.current.identifier)
        let key = hasher.finalize()
        if let cached = historyCache, cached.key == key { return cached.days }
        let days = EatingCycle(meals: meals, calorieGoal: calorieGoal, now: now).history
        historyCache = (key, days)
        return days
    }
    @MainActor private static var historyCache: (key: Int, days: [Day])?
}

extension EatingCycle.Mark {
    /// How VoiceOver describes a day on the wheel.
    var spoken: String {
        switch self {
        case .onTarget: "on target"
        case .offTarget: "under or over target"
        case .today: "today"
        case .upcoming: "upcoming"
        case .empty: "nothing logged"
        }
    }
}

// MARK: - Header

/// The top of Home: the weather now as Apple's symbol and the temperature ("☀ 12°") over the day ("Sun, Dec 20, Today"), and on the right
/// the Ask chat and Share as round glass buttons. Tapping the weather opens the weather card (asking for location the
/// first time). The first time Home opens, a small "Ask about your meals" note points at the chat button for a few
/// seconds. A "Today" capsule appears on past days. One fixed row, so nothing below jumps.
private struct BentoHomeHeader<Card: View>: View {
    let day: Date
    /// Set when a past day is showing.
    let onToday: (() -> Void)?
    /// The current conditions, once known.
    let weather: WeatherService.Current?
    let onWeather: () -> Void
    let onAsk: () -> Void
    @ViewBuilder let shareCard: () -> Card

    @AppStorage("homeAskHintSeen") private var hintSeen = false
    @State private var showHint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dayName: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return String(localized: "Today") }
        if cal.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide))
    }
    private var dateLine: String {
        let date = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let cal = Calendar.current
        return cal.isDateInToday(day) || cal.isDateInYesterday(day) ? "\(date), \(dayName)" : date
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onWeather) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .center, spacing: 7) {
                            // Apple's own weather symbol, in its colours.
                            Image(systemName: weather?.symbol ?? "location.fill")
                                .symbolRenderingMode(weather == nil ? .monochrome : .multicolor)
                                .font(.system(size: weather == nil ? 14 : 22, weight: .medium))
                                .foregroundColor(Mono.text)
                                .contentTransition(.symbolEffect(.replace))
                            Text(weather?.temperature ?? String(localized: "Weather"))
                                .font(.ui(size: weather == nil ? 17 : 21, weight: .semibold)).monospacedDigit()
                                .foregroundColor(Mono.text)
                                .contentTransition(.numericText())
                        }
                        Text(LocalizedStringKey(dateLine))
                            .font(.ui(size: 13)).foregroundColor(Mono.label)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .contentTransition(.opacity)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(weather.map { "\(dateLine). \($0.temperature), \($0.summary)" } ?? dateLine)
            .accessibilityHint("Opens the weather")
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            if let onToday {
                Button("Today") { Haptics.tap(); onToday() }
                    .font(.ui(size: 13, weight: .semibold)).foregroundColor(Mono.text)
                    .padding(.horizontal, 12).frame(height: 32)
                    .vitalisGlass(Capsule(), interactive: true)
                    .buttonStyle(.plain)
                    .transition(.opacity)
            }

            GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    dismissHint()
                    onAsk()
                } label: {
                    Image(systemName: "sparkle.magnifyingglass")
                }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Ask Avalon")
                .accessibilityHint("Ask about food or your meals")
                .tourTarget(.ask)
                .overlay(alignment: .bottomTrailing) {
                    if showHint, !AppTour.shared.isRunning { hint.fixedSize().offset(x: 6, y: 50).transition(.scale(scale: 0.85, anchor: .topTrailing).combined(with: .opacity)) }
                }
                ShareCardButton(title: "Share day", round: true, card: shareCard)
            }
            }
            // Interactive glass reacts ~24 pt beyond its edge and would catch drags meant for the date wheel below.
            .environment(\.glassInteractive, false)
            .fixedSize()
        }
        .frame(minHeight: 56)
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uiTestAskHint") { hintSeen = false }
            #endif
            guard !hintSeen else { return }
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.75)) { showHint = true }
            hintSeen = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uiTestAskHint") { return }
            #endif
            try? await Task.sleep(for: .seconds(5))
            dismissHint()
        }
    }

    /// "Ask about your meals", pointing up at the chat button; tapping it opens the chat.
    private var hint: some View {
        Button {
            dismissHint()
            onAsk()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkle.magnifyingglass").font(.ui(size: 12, weight: .semibold))
                Text("Ask about your meals").font(.ui(size: 13, weight: .semibold))
            }
            .foregroundColor(Mono.onWhite)
            .padding(.horizontal, 12).frame(height: 32)
            .background(Capsule().fill(Mono.text))
            .overlay(alignment: .topTrailing) {
                // The pointer, under the button's centre.
                Triangle().fill(Mono.text).frame(width: 12, height: 7).offset(x: -16, y: -6)
            }
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask about your meals")
    }

    private func dismissHint() {
        guard showHint else { return }
        withAnimation(.easeOut(duration: 0.2)) { showHint = false }
    }
}

/// An upward-pointing triangle, for the hint's pointer.
private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Date wheel

/// The last 30 days as pills on a drum: scroll back through past days and the one that snaps to the centre is the
/// day Home shows. Tapping a pill spins it there. Today sits at the right end. Each pill's dot tells the day by shape:
/// filled on target, a ring under or over, faint with nothing logged.
private struct DateWheel: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.days == b.days && a.selected == b.selected }

    let days: [EatingCycle.Day]
    let selected: Date
    let onSelect: (Date) -> Void
    @State private var centered: Date?
    /// A finger, or the momentum it left, is still turning the wheel.
    @State private var turning = false
    @State private var settling: Task<Void, Never>?

    private let pillWidth: CGFloat = 50
    private let pillHeight: CGFloat = 68

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let centerX = geo.frame(in: .global).midX
            ZStack {
                // The selection is one liquid-glass pill behind the centre; the days scroll over it.
                GlassSelector()
                    .frame(width: pillWidth, height: pillHeight)
                    .accessibilityHidden(true)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(days) { day in
                            pill(day)
                                .drumEffect(centerX: centerX, radius: width * 0.36)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(height: pillHeight)
                // Room on both sides so the first and last pills can reach the centre.
                .safeAreaPadding(.horizontal, max(0, (geo.size.width - pillWidth) / 2))
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $centered, anchor: .center)
                .modifier(WheelMotion { moving in
                    turning = moving
                    // The glass's light rests while the wheel turns, leaving the frame to the wheel.
                    GlassLight.shared.held = moving
                    if !moving { commit() }
                })
                .scrollClipDisabled()
                .drumRimFade()
            }
            .frame(height: pillHeight + 24)
        }
        .frame(height: 92)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onAppear { centered = selected }
        .onChange(of: centered) { _, new in
            guard let new, new != selected || turning else { return }
            Haptics.selection()
            // The page behind follows once the wheel has stopped. Changing it for every day that goes past would lay
            // the whole of Home out again mid-swipe, and pull the wheel back to a day it had already left.
            settling?.cancel()
            settling = Task {
                try? await Task.sleep(for: .milliseconds(180))
                if !Task.isCancelled, !turning { commit() }
            }
        }
        .onChange(of: selected) { _, new in
            if centered != new, !turning { withAnimation(Motion.page) { centered = new } }
        }
        .onDisappear { settling?.cancel(); if turning { turning = false; GlassLight.shared.held = false } }
    }

    private func commit() {
        settling?.cancel()
        if let centered, centered != selected { onSelect(centered) }
    }

    private func pill(_ day: EatingCycle.Day) -> some View {
        let on = day.id == (centered ?? selected)
        return Button {
            withAnimation(Motion.page) { centered = day.id }
        } label: {
            VStack(spacing: 6) {
                Text(day.weekday.capitalized).font(.ui(size: 12, weight: .medium)).opacity(0.8)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("\(day.number)").font(.bentoNumber(18)).tracking(Font.bentoTracking(18))
                    .lineLimit(1).minimumScaleFactor(0.6)
                markDot(day.mark, on: on).frame(width: 6, height: 6)
            }
            .foregroundColor(Mono.text)
            .fontWeight(on ? .semibold : nil)
            .frame(width: pillWidth, height: pillHeight)
            .background {
                // The selected day sits on the liquid-glass selector behind the wheel; the others are drawn
                // see-through glass (system glass morphs under the drum's 3D turn).
                Capsule().fill(Color.clear).liquidGlassPanel(in: Capsule()).opacity(on ? 0 : 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.small, value: on)
        .accessibilityLabel("\(day.id.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(day.mark.spoken)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func markDot(_ m: EatingCycle.Mark, on: Bool) -> some View {
        let ink = Mono.text
        switch m {
        case .onTarget, .today: Circle().fill(ink)
        case .offTarget: Circle().strokeBorder(ink, lineWidth: 1.5)
        case .upcoming, .empty: Circle().fill(ink.opacity(0.25))
        }
    }
}

/// Says when a wheel starts turning and when it has stopped. (Before iOS 18 a wheel can't say, so the page follows
/// a moment after the last day passed.)
private struct WheelMotion: ViewModifier {
    let changed: (Bool) -> Void
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollPhaseChange { old, phase in
                if old.isScrolling != phase.isScrolling { changed(phase.isScrolling) }
            }
        } else { content }
    }
}

/// The selection: a still pill of Liquid Glass behind the centred day (lightly white-tinted on iOS 26, frosted
/// before), with a bright rim and the moving light. The days scroll over it.
private struct GlassSelector: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                Capsule().fill(Color.white.opacity(0.3))
            } else if #available(iOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(Color.white.opacity(0.22)), in: Capsule())
            } else {
                Capsule().fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(Color.white.opacity(0.2)))
                    .environment(\.colorScheme, .dark)
            }
        }
        .overlay(Capsule().stroke(Color.white.opacity(0.4), lineWidth: 1))
        .overlay(GlassSheen(shape: Capsule(), strength: 1.1))
        .allowsHitTesting(false)
    }
}

// MARK: - Calories

/// The centrepiece: a large ring with the app's rune, the day's kcal and what's left (or how far under/over on a past
/// day) inside, then the three macros side by side, each with its bar. The rune lights up once the target is hit.
private struct CalorieTile: View {
    let total: Double
    let goal: Double
    let isToday: Bool
    /// Active calories Apple Health measured today, and how many of them raised the target (the rest is already in it).
    var burned: Double = 0
    var added: Double = 0
    let macros: [(String, Double, Double)]

    private let ringSize: CGFloat = 240
    private let ringWidth: CGFloat = 16

    private var progress: Double { goal > 0 ? total / goal : 0 }
    private var reached: Bool { progress >= 1 }
    private var remaining: (value: String, word: String) {
        let diff = Int((goal - total).rounded())
        if isToday { return (max(0, diff).formatted(), String(localized: "left")) }
        return diff >= 0 ? (diff.formatted(), String(localized: "under")) : ((-diff).formatted(), String(localized: "over"))
    }

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().stroke(Mono.track, lineWidth: ringWidth)
                Circle()
                    .trim(from: 0, to: min(progress, 1))
                    .stroke(Mono.text, style: StrokeStyle(lineWidth: ringWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.glide(0.6), value: progress)
                if burned >= 1 {
                    // What's been burned, inside what's been eaten and on the same scale: a full turn is the day's target.
                    Circle()
                        .trim(from: 0, to: goal > 0 ? min(burned / goal, 1) : 0)
                        .stroke(Color.vitalisLime, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(ringWidth / 2 + 9)
                        .animation(Motion.glide(0.6), value: burned)
                }
                VStack(spacing: 2) {
                    AlgizMark().fill(Mono.text.opacity(reached ? 1 : 0.45))
                        .frame(width: 14, height: 18)
                        .padding(.bottom, 6)
                        .animation(Motion.small, value: reached)
                    Text(Int(total).formatted()).font(.bentoNumber(56)).tracking(Font.bentoTracking(56))
                        .foregroundColor(Mono.text)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .contentTransition(.numericText())
                        .animation(Motion.page, value: Int(total))
                    Text("kcal").font(.ui(size: 14, weight: .medium)).foregroundColor(Mono.label)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(remaining.value).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                            .contentTransition(.numericText())
                        Text("\(remaining.word) of \(Int(goal).formatted())").font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.top, 8)
                    if burned >= 1 {
                        HStack(spacing: 4) {
                            Image(systemName: "flame").font(.system(size: 11, weight: .light))
                            Text("\(Int(burned).formatted()) burned")
                        }
                        .font(.ui(size: 12)).foregroundColor(.vitalisLime)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, ringWidth + 18)
            }
            .frame(width: ringSize, height: ringSize)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calories")
            .accessibilityValue("\(Int(total)) of \(Int(goal)) kcal, \(remaining.value) \(remaining.word)" + (burned >= 1 ? ", \(Int(burned)) burned" + (added >= 1 ? ", which adds \(Int(added)) to today" : "") : ""))

            HStack(alignment: .top, spacing: 14) {
                ForEach(macros, id: \.0) { name, cur, target in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(LocalizedStringKey(name)).font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                        (Text("\(Int(cur.rounded()))").foregroundColor(Mono.text)
                         + Text(" / \(Int(target.rounded())) g").foregroundColor(Mono.label))
                            .font(.ui(size: 13, weight: .semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                        BentoBar(value: target > 0 ? cur / target : 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .onChange(of: reached) { was, now in
            // Celebrate crossing the line today, once per day; not on opening the app already past it.
            guard isToday, !was, now else { return }
            let key = "targetHitDay", day = DayKey.string()
            guard UserDefaults.standard.string(forKey: key) != day else { return }
            UserDefaults.standard.set(day, forKey: key)
            Haptics.success()
            ToastCenter.shared.show("Target hit", branded: true)
        }
    }
}

// MARK: - Water

/// Adding water, from the Water tile: pick an amount on the wheel and add it, or take it off again. Food water counts
/// toward the total automatically.
struct WaterSheet: View {
    static let mlPerOunce = 29.5735
    static let goalMl = 3500.0

    let drinksMl: Double
    let foodMl: Double
    let onAdd: (Double) -> Void
    let onRemove: (Double) -> Void
    @State private var amount = 250.0
    @Environment(\.dismiss) private var dismiss

    private func litres(_ ml: Double) -> String { String(format: "%.1f", ml / 1000) }
    private func label(_ ml: Double) -> String {
        ml >= 1000 ? "\(Self.exactLitres(ml)) L" : "\(Int(ml)) ml"
    }
    /// 1000 → "1", 1250 → "1.25", 1500 → "1.5".
    static func exactLitres(_ ml: Double) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US"))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add water").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                Text("\(litres(drinksMl + foodMl)) of \(litres(Self.goalMl)) L today · \(litres(foodMl)) L from food")
                    .font(.bentoBody).foregroundColor(Mono.label).lineLimit(1).minimumScaleFactor(0.6)
            }

            Spacer(minLength: 8)

            // The amount, large, over the ruler that sets it.
            // In the Data cards' dot numbers.
            // The number centred on the sheet, its unit just beside it; it gathers from points as the sheet comes up.
            GatheringDots(text: amount >= 1000 ? Self.exactLitres(amount) : "\(Int(amount))", pitch: 6)
                .overlay(alignment: .bottomTrailing) {
                    Text(amount >= 1000 ? "L" : "ml").font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.label)
                        .fixedSize()
                        .alignmentGuide(.trailing) { $0[.leading] - 6 }
                        .padding(.bottom, -2)
                }
            .foregroundColor(Mono.text)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            WaterGlasses(millilitres: amount)

            LineRuler(amount: $amount, range: 50...1500, step: 50, major: 250, spokenUnit: "millilitres") { ml in
                ml >= 1000 ? "\(Self.exactLitres(Double(ml))) L" : "\(ml)"
            }
            .padding(.horizontal, -20)

            // The title at the top of the sheet and Add at the bottom, the amount and ruler between.
            Spacer(minLength: 8)
            SheetAddButton(title: "Add \(label(amount))", action: add)
            if drinksMl >= 1 {
                SheetRemoveButton(title: "Remove \(label(min(amount, drinksMl.rounded())))") {
                    onRemove(min(amount, drinksMl))
                    dismiss()
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 6)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(drinksMl >= 1 ? 520 : 480)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func add() {
        onAdd(amount)
        dismiss()
    }
}

// MARK: - Group panel

/// The glass holding Home's tiles under the calorie section: the same clear holder as Profile's tile cluster, a
/// faint fill and a light rim, so the tiles' own glass reads as one group.
private struct HomeGroupPanel: View {
    var body: some View {
        Color.clear
            .vitalisGlass(RoundedRectangle(cornerRadius: Bento.radius + DashboardView.groupInset, style: .continuous),
                          holder: true)
    }
}

// MARK: - Add buttons

/// The water and sun sheets' Add button: a clear glass capsule that adds straight away when tapped.
struct SheetAddButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.success()
            action()
        } label: {
            Text(title)
                .font(.ui(size: 16, weight: .semibold))
                .foregroundColor(Mono.text)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .glass(.clear, in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Takes back what was added by mistake: a quiet text button under Add.
struct SheetRemoveButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Text(title).font(.ui(size: 14, weight: .semibold)).foregroundColor(Mono.label)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, -10)
    }
}

// MARK: - Sun

/// Adding time outside, from the Sun tile — the same sheet as water, in minutes: drag the line slider (5 to 120
/// minutes) and add it as a session.
struct SunSheet: View {
    /// Today's minutes so far (manual sessions or Apple Watch daylight, whichever is larger) and the goal.
    let minutes: Double
    let goal: Int
    /// The last session added by hand today, if any: it can be taken off again.
    let lastAdded: Double?
    let onAdd: (Double) -> Void
    let onRemoveLast: () -> Void
    @State private var amount = 15.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add time outside").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                Text("\(Int(minutes)) of \(goal) min today").font(.bentoBody).foregroundColor(Mono.label)
            }

            Spacer(minLength: 8)

            // In the Data cards' dot numbers.
            // The number centred on the sheet, its unit just beside it; it gathers from points as the sheet comes up.
            GatheringDots(text: "\(Int(amount))", pitch: 6)
                .overlay(alignment: .bottomTrailing) {
                    Text("min").font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.label)
                        .fixedSize()
                        .alignmentGuide(.trailing) { $0[.leading] - 6 }
                        .padding(.bottom, -2)
                }
            .foregroundColor(Mono.text)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            SunRays(minutes: amount, goal: goal)

            LineRuler(amount: $amount, range: 5...120, step: 5, major: 15, spokenUnit: "minutes") { "\($0)" }
                .padding(.horizontal, -20)

            // The title at the top of the sheet and Add at the bottom, the amount and ruler between.
            Spacer(minLength: 8)
            SheetAddButton(title: "Add \(Int(amount)) min", action: add)
            if let last = lastAdded {
                SheetRemoveButton(title: "Remove the last \(Int(last)) min") {
                    onRemoveLast()
                    dismiss()
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 6)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(lastAdded == nil ? 540 : 580)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func add() {
        onAdd(amount)
        dismiss()
    }
}

// MARK: - Weather

/// The weather sheet from Home's header: the Seasonal card's graph (the season, the temperature now, the year's arc)
/// and where you are. What to eat this season stays on the Data page. Without location it explains why and offers
/// the prompt.
struct WeatherSheet: View {
    let status: CLAuthorizationStatus
    let location: CLLocation?
    let onAllowLocation: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Weather").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
            switch status {
            case .notDetermined:
                Text("Allow location to see the weather where you are. Only your rough position is used.")
                    .font(.bentoBody).foregroundColor(Mono.label).fixedSize(horizontal: false, vertical: true)
                Button("Allow location", action: onAllowLocation).buttonStyle(.bentoPrimary)
            case .denied, .restricted:
                Text("Location is off for Avalon. Turn it on in Settings to see the weather here.")
                    .font(.bentoBody).foregroundColor(Mono.label).fixedSize(horizontal: false, vertical: true)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.bentoPrimary)
            default:
                Spacer(minLength: 0)
                SeasonGraph(clock: SeasonClock(date: .now, latitude: location?.coordinate.latitude),
                            pitch: 7, arcHeight: 104)
                PlaceLine(location: location)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 20)
        .presentationDetents([.height(360)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }
}

/// Where you are, as a town and region ("Austin, TX"), named by Apple's geocoder on the phone's rough position.
private struct PlaceLine: View {
    let location: CLLocation?
    @State private var name: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "location.fill").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
            Text(name ?? (location == nil ? String(localized: "Finding where you are…") : " "))
                .font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 16).frame(height: 40)
        .glass(.clear, in: Capsule())
        .animation(.easeOut(duration: 0.25), value: name)
        .accessibilityElement(children: .combine)
        // Looked up again only when you've moved about a kilometre.
        .task(id: location.map { "\(Int($0.coordinate.latitude * 100)),\(Int($0.coordinate.longitude * 100))" }) {
            guard let location else { return }
            let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first
            let place = [mark?.locality ?? mark?.subAdministrativeArea, mark?.administrativeArea ?? mark?.country]
                .compactMap { $0 }
            name = place.isEmpty ? String(localized: "Your location") : place.joined(separator: ", ")
        }
    }
}

/// The season by meteorological months (winter is December–February in the north), flipped south of the
/// equator. "Fall" for US English, "Autumn" elsewhere.
struct Season {
    enum Kind { case spring, summer, autumn, winter }
    let kind: Kind

    init(date: Date, latitude: Double?) {
        let month = Calendar.current.component(.month, from: date)
        let north: Kind = switch month {
        case 3...5: .spring
        case 6...8: .summer
        case 9...11: .autumn
        default: .winter
        }
        guard let latitude, latitude < 0 else { kind = north; return }
        kind = switch north {
        case .spring: .autumn
        case .summer: .winter
        case .autumn: .spring
        case .winter: .summer
        }
    }

    var name: String {
        switch kind {
        case .spring: "Spring"
        case .summer: "Summer"
        case .autumn: Locale.current.region?.identifier == "US" ? "Fall" : "Autumn"
        case .winter: "Winter"
        }
    }

    var symbol: String {
        switch kind {
        case .spring: "camera.macro"
        case .summer: "sun.max"
        case .autumn: "leaf"
        case .winter: "snowflake"
        }
    }
}

// MARK: - Line slider

/// A slider made of lines, like a measuring tape: a tick every `step`, a longer labelled line every `major`. Drag it
/// sideways; the line under the fixed centre marker is the amount, and it snaps line to line with a light tick.
/// Lines grow and brighten towards the centre. VoiceOver adjusts it a step at a time. Used for water (ml) and time
/// outside (minutes).
struct LineRuler: View {
    @Binding var amount: Double
    let range: ClosedRange<Int>
    let step: Int
    let major: Int
    let spokenUnit: String
    let label: (Int) -> String
    @State private var centred: Int?
    /// False while the sheet is still presenting: the scroll view reports positions as it settles, which mustn't
    /// overwrite the starting amount.
    @State private var ready = false
    /// Whether a finger has moved it. Until then any movement is the scroll view's own (it can slide a line or more by
    /// itself when what's around it is laid out again), and it's put back rather than taken as an amount.
    @State private var touched = false
    private let spacing: CGFloat = 12

    private var values: [Int] { Array(stride(from: range.lowerBound, through: range.upperBound, by: step)) }

    var body: some View {
        GeometryReader { geo in
            let centreX = geo.frame(in: .global).midX
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(values, id: \.self) { v in
                        tick(v)
                            .visualEffect { content, proxy in
                                // Taller and brighter near the centre.
                                let d = abs(proxy.frame(in: .global).midX - centreX)
                                let near = max(0, 1 - d / 140)
                                return content
                                    .scaleEffect(x: 1, y: 0.75 + 0.35 * near, anchor: .bottom)
                                    .opacity(0.35 + 0.65 * near)
                            }
                    }
                }
                .scrollTargetLayout()
                .frame(height: 74, alignment: .bottom)
            }
            .safeAreaPadding(.horizontal, geo.size.width / 2 - 1)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centred, anchor: .center)
            .modifier(FirstTouch { if !touched { touched = true } })
            .overlay(alignment: .bottom) {
                // The fixed marker.
                Capsule().fill(Mono.text).frame(width: 3, height: 52).padding(.bottom, 22)
                    .shadow(color: .white.opacity(0.35), radius: 6)
                    .allowsHitTesting(false)
            }
            .drumRimFade()
        }
        .frame(height: 74)
        .task {
            // Place the start once layout has settled, then start listening.
            centred = Int(amount)
            try? await Task.sleep(for: .milliseconds(350))
            centred = Int(amount)
            try? await Task.sleep(for: .milliseconds(100))
            ready = true
        }
        .onChange(of: centred) { _, new in
            guard ready, let new, Double(new) != amount else { return }
            guard touched else { centred = Int(amount); return }
            Haptics.selection()
            amount = Double(new)
        }
        .accessibilityElement()
        .accessibilityLabel("Amount")
        .accessibilityValue("\(Int(amount)) \(spokenUnit)")
        .accessibilityAdjustableAction { direction in
            let next: Double = switch direction {
            case .increment: min(Double(range.upperBound), amount + Double(step))
            case .decrement: max(Double(range.lowerBound), amount - Double(step))
            @unknown default: amount
            }
            amount = next
            centred = Int(next)
        }
    }

    /// Calls back when a finger starts to scroll it.
    private struct FirstTouch: ViewModifier {
        let action: () -> Void
        func body(content: Content) -> some View {
            if #available(iOS 18, *) {
                content.onScrollPhaseChange { _, phase in if phase == .tracking || phase == .interacting { action() } }
            } else {
                content.simultaneousGesture(DragGesture(minimumDistance: 1).onChanged { _ in action() })
            }
        }
    }

    private func tick(_ v: Int) -> some View {
        let isMajor = v % major == 0
        return VStack(spacing: 6) {
            Capsule().fill(Mono.text)
                .frame(width: isMajor ? 2.5 : 1.5, height: isMajor ? 40 : 24)
            Text(isMajor ? label(v) : " ")
                .font(.mono(9, .semibold)).foregroundColor(Mono.label)
                .fixedSize()
                .frame(width: 2)   // labels overflow their 2 pt slot so spacing stays even
        }
        .frame(width: 2)
        .id(v)
    }
}

// MARK: - Meals

/// The day's meals, newest first: meal (by time of day) and portion, food, kcal. Tap to change the portion (any day);
/// long-press to remove (confirmed first, since it also leaves Apple Health and friends' feeds) — today only.
private struct MealsTile: View {
    let meals: [MealEntry]
    let isToday: Bool
    let onAdd: () -> Void
    let onAgain: ([MealEntry]) -> Void
    let onEdit: (MealEntry) -> Void
    var onEditHome: () -> Void = {}
    let onDelete: (MealEntry) -> Void
    @State private var pendingDelete: MealEntry?
    @ObservedObject private var shelf = FoodShelf.shared

    /// Everything eaten at the same sitting: the same part of the day.
    private func sitting(_ meal: MealEntry) -> [MealEntry] {
        meals.filter { MealSlot.name(for: $0.date) == MealSlot.name(for: meal.date) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(meals.isEmpty ? "Meals" : "Meals · \(meals.count)").font(.bentoLabel).foregroundColor(Mono.label)
                Spacer()
                Button(action: onAdd) { Label("Add", systemImage: "plus").padding(.horizontal, 4) }
                    .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 36))
                    .fixedSize()
                    .accessibilityLabel(isToday ? "Log food" : "Log food for this day")
            }
            .padding(.bottom, 4)

            if meals.isEmpty {
                Text(isToday ? "Nothing logged yet. Add a meal or scan one." : "Nothing logged this day")
                    .font(.bentoBody).foregroundColor(Mono.label)
                    .padding(.vertical, 14)
            } else {
                ForEach(Array(meals.reversed().enumerated()), id: \.element.id) { i, meal in
                    row(meal)
                        .overlay(alignment: .top) {
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                        }
                        .contextMenu {
                            Button { onEdit(meal) } label: { Label("Edit portion", systemImage: "slider.horizontal.3") }
                            Button { onAgain([meal]) } label: { Label(isToday ? "Log again" : "Log again today", systemImage: "arrow.counterclockwise") }
                            let together = sitting(meal)
                            if together.count > 1 {
                                Button { onAgain(together) } label: {
                                    Label("Repeat all \(together.count) from \(MealSlot.name(for: meal.date).lowercased())", systemImage: "square.on.square")
                                }
                            }
                            Button {
                                Haptics.success()
                                let kept = shelf.toggle(.fromLogged(meal))
                                ToastCenter.shared.show(kept ? "Kept in My foods" : "Removed from My foods", branded: true)
                            } label: {
                                let kept = shelf.has(meal.foodName)
                                Label(kept ? "Remove from My foods" : "Add to My foods", systemImage: kept ? "star.slash" : "star")
                            }
                            Button(role: .destructive) { pendingDelete = meal } label: { Label("Remove", systemImage: "trash") }
                            Divider()
                            Button { onEditHome() } label: { Label("Edit Home", systemImage: "square.grid.2x2") }
                        }
                }
            }
        }
        .bentoTile(art: .meat)
        .confirmationDialog(
            "Remove \(pendingDelete.map { $0.foodName.components(separatedBy: ",").first ?? $0.foodName } ?? "meal")?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { meal in
            Button("Remove", role: .destructive) { onDelete(meal) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It's removed from the day's totals and from anything you've shared.")
        }
    }

    private func row(_ meal: MealEntry) -> some View {
        Button { onEdit(meal) } label: {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(MealSlot.name(for: meal.date)) · \(meal.amountText)").font(.ui(size: 12, weight: .medium))
                    .foregroundColor(Mono.label).lineLimit(1)
                Text(meal.foodName.components(separatedBy: ",").first?.capitalized ?? meal.foodName)
                    .font(.bentoBody).foregroundColor(Mono.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(Int(meal.calories).formatted()).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                Text("kcal").font(.ui(size: 12)).foregroundColor(Mono.label)
            }
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the portion. Touch and hold to repeat, keep or remove")
    }
}
