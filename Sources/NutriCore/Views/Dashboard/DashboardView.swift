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
    @Environment(\.pageVisible) private var pageVisible
    private static let space = "homeTiles"

    init(onSearch: @escaping () -> Void = {}, onVoice: @escaping () -> Void = {}) {
        self.onSearch = onSearch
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
        var g = baseGoals
        if isToday, profiles.first != nil, healthManager.todayActiveEnergy > 0 { g.calories += healthManager.todayActiveEnergy }
        return g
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
    private var todaysMeals: [MealEntry] {
        let range = Self.dayRange(.now)
        return meals.filter { range.contains($0.date) }
    }
    private var todaysHydration: DailyHydration? {
        hydrations.first(where: { Calendar.current.isDateInToday($0.date) })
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
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Bento.gap) {
                    BentoHomeHeader(day: selectedDay, onToday: isToday ? nil : { select(Calendar.current.startOfDay(for: .now)) },
                                    weatherSymbol: weather.current?.symbol, onWeather: openWeather) {
                        DaySummaryCard(day: selectedDay, calories: dayMeals.totalCalories, goal: goals.calories,
                                       protein: dayMeals.totalProtein, carbs: dayMeals.totalCarbs, fat: dayMeals.totalFat,
                                       waterLitres: (drinksMl + foodWaterMl) / 1000, sunMinutes: daySunMinutes)
                    }
                    .padding(.top, 8)
                    // While rearranging, the edit bar takes the header's place.
                    .opacity(editing ? 0 : 1)
                    .allowsHitTesting(!editing)

                    // The tiles, in the order chosen (touch and hold one to rearrange them).
                    ForEach(Array(order.enumerated()), id: \.element) { index, section in
                        arranged(section, index: index)
                    }
                }
                .coordinateSpace(name: Self.space)
                // Touch and hold a tile to lift it (see HomeHoldRecognizer: a swipe always scrolls the page).
                .background {
                    HomeHoldRecognizer(canBegin: { section(at: $0) != nil },
                                       began: { point in if let s = section(at: point) { pickUp(s, at: point.y) } },
                                       moved: { carry(to: $0.y) },
                                       ended: { drop() })
                }
                .onPreferenceChange(HomeSectionFrames.self) { frames = $0 }
                .padding(.horizontal, Bento.margin)
                .padding(.bottom, 120)
            }
            .scrollDisabled(dragging != nil)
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
            .onChange(of: pageVisible) { _, visible in if !visible { endEditing() } }
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Home") // names the back button on pushed screens
            .navigationDestination(item: $pushed) { $0.destination }
            .sheet(item: $editingMeal) { MealEditSheet(meal: $0) }
            .sheet(isPresented: $showAsk) { AskChatView(meals: meals) }
            .sheet(isPresented: $showWater) {
                WaterSheet(drinksMl: drinksMl, foodMl: foodWaterMl) { ml in
                    guard let hydration = todaysHydration else { return }
                    let ounces = ml / WaterSheet.mlPerOunce
                    withAnimation(Motion.page) { hydration.waterOunces += ounces }
                    try? modelContext.save()
                    healthManager.saveDietaryWater(ounces: ounces)
                    waterRipple += 1
                    Haptics.success()
                    ToastCenter.shared.show("Added \(Int(ml)) ml water", branded: true)
                }
            }
            .sheet(isPresented: $showSun) {
                SunSheet(minutes: daySunMinutes, goal: sunGoal) { minutes in
                    let session = SunSession()
                    session.start = .now
                    session.minutes = minutes
                    session.source = "manual"
                    withAnimation(Motion.page) { modelContext.insert(session) }
                    try? modelContext.save()
                    sunSpin += 1
                    Haptics.success()
                    ToastCenter.shared.show("Added \(Int(minutes)) min outside", branded: true)
                }
            }
            .bottomPanel(isPresented: $showWeather, fraction: 0.46) {
                WeatherSheet(current: weather.current, status: weatherLocation.authorizationStatus, sunGoal: sunGoal,
                             latitude: weatherLocation.location?.coordinate.latitude) {
                    weatherLocation.requestPermission()
                }
            }
            .task(id: weatherLocation.authorizationStatus) {
                if [.authorizedWhenInUse, .authorizedAlways].contains(weatherLocation.authorizationStatus) {
                    weatherLocation.requestOnce()
                }
            }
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
                await healthManager.fetchTodayData()
                daylight = await healthManager.dailyDaylightMinutes(days: EatingCycle.historyDays)
                publishSnapshot()
                await SocialService.shared.sync(meals: meals, goals: profiles.first.map(NutrientGoals.from) ?? .default)
            }
            .onChange(of: todaySnapshot) { _, _ in publishSnapshot() }
            // Back on Home from another tab (or Settings): anything recurring that has come due.
            .onChange(of: pageVisible) { _, visible in if visible { logRecurringMeals() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                followNewDay()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    followNewDay()
                    ensureRecords()
                    logRecurringMeals()
                    Task { await healthManager.fetchTodayData() }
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
        case .ask:
            // Ask: one tap from opening the app.
            AskBar(action: gate { showAsk = true })
        case .dates:
            // Past days: scroll the drum back; the tiles below follow the day it lands on (view-only).
            DateWheel(days: EatingCycle.history(meals: meals, calorieGoal: baseGoals.calories),
                      selected: selectedDay, onSelect: { day in if tapsAllowed { select(day) } })
                .padding(.horizontal, -Bento.margin)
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
            CalorieTile(total: dayMeals.totalCalories, goal: goals.calories, isToday: isToday, macros: [
                ("Protein", dayMeals.totalProtein, goals.protein),
                ("Carbs", dayMeals.totalCarbs, goals.carbohydrates),
                ("Fat", dayMeals.totalFat, goals.fat),
            ])
        case .addFood:
            // Logging is for today; on a past day the bar steps aside (it shows while rearranging).
            if isToday || editing {
                AddFoodBar(onSearch: gate(onSearch), onVoice: gate(onVoice))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        case .waterSun:
            waterAndSun
        case .meals:
            MealsTile(meals: dayMeals, readOnly: !isToday, onAdd: gate(onSearch), onEdit: { meal in if tapsAllowed { editingMeal = meal } },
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
        let top = order.compactMap { frames[$0]?.minY }.min() ?? 0
        var y = top
        for s in order {
            let h = frames[s]?.height ?? 0
            if s == section { return y + h / 2 }
            if h > 0 { y += h + Bento.gap }
        }
        return y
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
        var calorieGoal = baseGoals.calories
        if profiles.first != nil, healthManager.todayActiveEnergy > 0 { calorieGoal += healthManager.todayActiveEnergy }
        let drinksMl = (todaysHydration?.waterOunces ?? 0) * WaterSheet.mlPerOunce
        let manualSun = sunSessions.filter { cal.isDateInToday($0.start) }.reduce(0) { $0 + $1.minutes }
        return WidgetSnapshot(day: cal.startOfDay(for: .now), calories: todaysMeals.totalCalories, calorieGoal: calorieGoal,
                              waterLitres: (drinksMl + FoodWater.millilitres(in: todaysMeals)) / 1000, waterGoalLitres: WaterSheet.goalMl / 1000,
                              sunMinutes: max(manualSun, daylight[cal.startOfDay(for: .now)] ?? 0),
                              sunGoalMinutes: Double(sunGoal))
    }

    private func publishSnapshot() {
        if todaySnapshot.save() { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// The weather card; asks for location the first time (the card explains why and offers the prompt).
    private func openWeather() {
        Haptics.tap()
        if [.authorizedWhenInUse, .authorizedAlways].contains(weatherLocation.authorizationStatus) {
            weatherLocation.requestOnce()
        }
        showWeather = true
    }

    /// Midnight has passed (while open, or while away): if Home was on today it moves on to the new today, and
    /// today's records (water) are made. Left on a past day on purpose, it stays there.
    private func followNewDay() {
        let today = Calendar.current.startOfDay(for: .now)
        guard today != lastToday else { return }
        let wasOnToday = selectedDay == lastToday
        lastToday = today
        ensureRecords()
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
/// 85–110% of the calorie goal. Days with nothing logged stay neutral.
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
            return (0.85...1.1).contains(p) ? .onTarget : .offTarget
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

/// "Sunday, Nov 1" over the big title (Today, Yesterday or the weekday), with round glass Weather and Share buttons.
/// (Profile is the tab bar's.)
/// A "Today" capsule appears on past days. One fixed row, so nothing below jumps when it appears.
private struct BentoHomeHeader<Card: View>: View {
    let day: Date
    /// Set when a past day is showing.
    let onToday: (() -> Void)?
    /// The current conditions' symbol, once known.
    let weatherSymbol: String?
    let onWeather: () -> Void
    @ViewBuilder let shareCard: () -> Card

    private var label: String { day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) }
    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(label)).font(.bentoBody).foregroundColor(Mono.label).lineLimit(1)
                Text(LocalizedStringKey(title)).font(.bentoTitle).foregroundColor(Mono.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onWeather) {
                    Image(systemName: weatherSymbol ?? "cloud.sun")
                        .symbolRenderingMode(.hierarchical)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Weather")
                ShareCardButton(title: "Share day", round: true, card: shareCard)
            }
            }
            // Interactive glass reacts ~24 pt beyond its edge and would catch drags meant for the date wheel below.
            .environment(\.glassInteractive, false)
            .fixedSize()
        }
        .frame(minHeight: 64)
    }
}

// MARK: - Date wheel

/// The last 30 days as pills on a drum: scroll back through past days and the one that snaps to the centre is the
/// day Home shows. Tapping a pill spins it there. Today sits at the right end. Each pill's dot tells the day by shape:
/// filled on target, a ring under or over, faint with nothing logged.
private struct DateWheel: View {
    let days: [EatingCycle.Day]
    let selected: Date
    let onSelect: (Date) -> Void
    @State private var centered: Date?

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
                .scrollClipDisabled()
                .drumRimFade()
            }
            .frame(height: pillHeight + 24)
        }
        .frame(height: 92)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onAppear { centered = selected }
        .onChange(of: centered) { _, new in
            guard let new, new != selected else { return }
            Haptics.selection()
            onSelect(new)
        }
        .onChange(of: selected) { _, new in
            if centered != new { withAnimation(Motion.page) { centered = new } }
        }
    }

    private func pill(_ day: EatingCycle.Day) -> some View {
        let on = day.id == selected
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
                if !on {
                    Capsule().fill(Color.clear).liquidGlassPanel(in: Capsule())
                }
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
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.top, 8)
                }
                .padding(.horizontal, ringWidth + 18)
            }
            .frame(width: ringSize, height: ringSize)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calories")
            .accessibilityValue("\(Int(total)) of \(Int(goal)) kcal, \(remaining.value) \(remaining.word)")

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
            let key = "targetHitDay", day = Date.now.formatted(.iso8601.year().month().day())
            guard UserDefaults.standard.string(forKey: key) != day else { return }
            UserDefaults.standard.set(day, forKey: key)
            Haptics.success()
            ToastCenter.shared.show("Target hit", branded: true)
        }
    }
}

// MARK: - Water

/// Adding water, from the Water tile: pick an amount on the wheel and add it. Water only goes up; food water counts
/// toward the total automatically.
struct WaterSheet: View {
    static let mlPerOunce = 29.5735
    static let goalMl = 3500.0

    let drinksMl: Double
    let foodMl: Double
    let onAdd: (Double) -> Void
    @State private var amount = 250.0
    @Environment(\.dismiss) private var dismiss

    private func litres(_ ml: Double) -> String { String(format: "%.1f", ml / 1000) }
    private func label(_ ml: Double) -> String {
        ml >= 1000 ? "\(String(format: ml.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f" : "%.2g", ml / 1000)) L"
                   : "\(Int(ml)) ml"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add water").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                Text("\(litres(drinksMl + foodMl)) of \(litres(Self.goalMl)) L today · \(litres(foodMl)) L from food")
                    .font(.bentoBody).foregroundColor(Mono.label)
            }

            // The amount, large, over the ruler that sets it.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(amount >= 1000 ? String(format: "%.2g", amount / 1000) : "\(Int(amount))")
                    .font(.bentoNumber(44)).tracking(Font.bentoTracking(44))
                    .contentTransition(.numericText())
                    .animation(Motion.small, value: amount)
                Text(amount >= 1000 ? "L" : "ml").font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.label)
            }
            .foregroundColor(Mono.text)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            LineRuler(amount: $amount, range: 50...1500, step: 50, major: 250, spokenUnit: "millilitres") { ml in
                ml >= 1000 ? String(format: "%.2g L", Double(ml) / 1000) : "\(ml)"
            }
            .padding(.horizontal, -20)

            LiquidFillButton(title: "Add \(label(amount))", onFilled: add)
        }
        .padding(20)
        .presentationDetents([.height(380)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func add() {
        onAdd(amount)
        dismiss()
    }
}

// MARK: - Liquid fill

/// The water sheet's Add button: tapped, water pours in from its left edge and fills it, then `onFilled` runs. The
/// water is simulated, not keyframed: the shallow-water equations (mass and momentum, with gravity) on a row of
/// columns across the button. Water enters through the left edge, runs along the floor as a sloped front, hits the
/// right end, piles up and runs back as a wave until the button is full. A Liquid Glass capsule, the water inside it. Drawn each frame (TimelineView). Reduce Motion: the water
/// fades in instead.
struct LiquidFillButton: View {
    let title: String
    let onFilled: () -> Void

    @State private var sim = LiquidSim()
    @State private var running = false
    @State private var faded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 52
    /// Deep water blue: lighter at the surface, darker at the floor.
    static let surface = Color(red: 0.05, green: 0.27, blue: 0.70)
    static let floor = Color(red: 0.02, green: 0.13, blue: 0.42)

    var body: some View {
        Button(action: start) {
            GeometryReader { geo in
                TimelineView(.animation(paused: !running)) { timeline in
                    let frame = sim.frame(at: timeline.date, size: geo.size, reduceMotion: reduceMotion, faded: faded)
                    ZStack {
                        frame.body.fill(LinearGradient(colors: [Self.surface, Self.floor], startPoint: .top, endPoint: .bottom))
                        // Light catching the surface.
                        frame.surface.stroke(.white.opacity(0.22), lineWidth: 1.2)
                        label(Mono.text)
                    }
                    .clipShape(Capsule())
                    .onChange(of: frame.full) { _, full in if full { finish() } }
                }
            }
            .frame(height: Self.height)
            // Liquid Glass: the water fills the glass capsule from inside.
            .glass(.clear, in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(LiquidPressStyle())
        .disabled(running || faded)
        .accessibilityLabel(Text(title))
    }

    private func label(_ color: Color) -> some View {
        Text(title)
            .font(.ui(size: 16, weight: .semibold))
            .foregroundColor(color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() {
        guard !running else { return }
        Haptics.tap()
        sim.start()
        running = true
        if reduceMotion { withAnimation(.easeOut(duration: 0.25)) { faded = true } }
    }

    private func finish() {
        guard running else { return }
        // A beat with the button full, then the water is added and the sheet goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            running = false
            Haptics.success()
            onFilled()
        }
    }
}

/// The sun sheet's Add button, Liquid Glass. Tapped, sunlight falls on it: the glass warms to a sunlit yellow, a band of
/// light passes across it and it glows, then the light fades back out to clear glass and `onShone` runs. One timeline
/// drives every layer, so it can't stutter or pile up. Reduce Motion: a short yellow fade in and out, no moving light.
struct SunShineButton: View {
    let title: String
    let onShone: () -> Void

    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 52
    static let duration: Double = 1.25
    static let sun = Color(red: 1.0, green: 0.80, blue: 0.28)
    static let pale = Color(red: 1.0, green: 0.93, blue: 0.62)

    var body: some View {
        Button(action: shine) {
            TimelineView(.animation(paused: start == nil)) { timeline in
                let t = start.map { min(1, timeline.date.timeIntervalSince($0) / Self.duration) } ?? 0
                let light = Self.intensity(t)
                ZStack {
                    // The warm wash, brightest where the light is.
                    Capsule().fill(
                        RadialGradient(colors: [Self.pale.opacity(0.95 * light), Self.sun.opacity(0.75 * light)],
                                       center: UnitPoint(x: reduceMotion ? 0.5 : 0.15 + 0.7 * t, y: 0.2),
                                       startRadius: 4, endRadius: 220))
                    // A band of light passing across the glass.
                    if !reduceMotion {
                        GeometryReader { geo in
                            LinearGradient(colors: [.clear, .white.opacity(0.55 * light), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                // Tall enough that its ends never show once tilted, and soft-edged.
                                .frame(width: geo.size.width * 0.35, height: geo.size.height * 4)
                                .blur(radius: 6)
                                .rotationEffect(.degrees(18))
                                .position(x: -geo.size.width * 0.2 + geo.size.width * 1.4 * Self.ease(t),
                                          y: geo.size.height / 2)
                        }
                        .blendMode(.plusLighter)
                    }
                    // White on clear glass, crossfading to dark as the yellow brightens (and back as it fades).
                    let dark = Self.ease((light - 0.3) / 0.35)
                    ZStack {
                        Text(title).foregroundColor(Mono.text).opacity(1 - dark)
                        Text(title).foregroundColor(Mono.onWhite).opacity(dark)
                    }
                    .font(.ui(size: 16, weight: .semibold))
                }
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Self.pale.opacity(0.8 * light), lineWidth: 1))
                // The glow the sunlit glass throws around itself.
                .shadow(color: Self.sun.opacity(0.55 * light), radius: 18 * light)
            }
            .frame(maxWidth: .infinity).frame(height: Self.height)
            .glass(.clear, in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(LiquidPressStyle())
        .disabled(start != nil)
        .accessibilityLabel(Text(title))
    }

    /// How sunlit the glass is over the animation: in over the first quarter, held, out over the last third.
    static func intensity(_ t: Double) -> Double {
        if t <= 0 || t >= 1 { return 0 }
        if t < 0.25 { return ease(t / 0.25) }
        if t < 0.62 { return 1 }
        return 1 - ease((t - 0.62) / 0.38)
    }

    static func ease(_ x: Double) -> Double { let c = max(0, min(1, x)); return c * c * (3 - 2 * c) }

    private func shine() {
        guard start == nil else { return }
        Haptics.tap()
        start = .now
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) {
            Haptics.success()
            onShone()
        }
    }
}


/// Press feedback without the tap haptic (the pour gives its own).
private struct LiquidPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The pour's physics: 1D shallow-water equations, solved with a finite-volume (Rusanov) scheme. Each column has a
/// water depth `h` and a momentum `q` (depth × speed); every step moves mass and momentum between neighbours, with
/// gravity pushing water from deep to shallow. The left edge is an inlet (a full-height stream flowing in), the right
/// edge a wall that reflects it. Steps are sized by the CFL condition, so it's stable at any frame rate, and the
/// steps for one frame are capped so a stalled frame can't make it jump.
@MainActor final class LiquidSim {
    struct Frame {
        var body: Path
        var surface: Path
        var full: Bool
    }

    private static let columns = 110
    /// Gravity (pt/s²) and the inlet's speed (pt/s): tuned so the button fills in about three quarters of a second.
    private static let gravity: CGFloat = 14_000
    private static let inflow: CGFloat = 820

    private var h = [CGFloat](repeating: 0, count: columns)
    private var q = [CGFloat](repeating: 0, count: columns)
    private var started = false
    private var lastTime: Date?
    private var elapsed: CGFloat = 0
    /// Once nearly full, the last bit is eased in over a short top-off so it doesn't creep.
    private var topOff: CGFloat = 0
    private var size: CGSize = .zero
    private var cached: (Date, Frame)?

    func start() {
        h = [CGFloat](repeating: 0, count: Self.columns)
        q = [CGFloat](repeating: 0, count: Self.columns)
        started = true
        lastTime = nil
        elapsed = 0
        topOff = 0
        cached = nil
    }

    func frame(at date: Date, size: CGSize, reduceMotion: Bool, faded: Bool) -> Frame {
        if let cached, cached.0 == date, self.size == size { return cached.1 }
        if self.size != size, started, elapsed > 0 {
            // Laid out again mid-pour (rare): rescale the depths to the new height.
            let k = size.height / max(self.size.height, 1)
            h = h.map { $0 * k }; q = q.map { $0 * k }
        }
        self.size = size
        let w = size.width, H = size.height
        guard started, w > 0, H > 0 else { return Frame(body: Path(), surface: Path(), full: false) }
        if reduceMotion {
            let rect = Path(CGRect(origin: .zero, size: size))
            let f = Frame(body: faded ? rect : Path(), surface: Path(), full: faded)
            cached = (date, f); return f
        }

        let dt = lastTime.map { CGFloat(min(max(date.timeIntervalSince($0), 0), 1.0 / 30)) } ?? 1.0 / 120
        lastTime = date
        var remaining = dt
        var steps = 0
        while remaining > 1e-6 && steps < 80 {
            let s = min(remaining, stableStep(width: w, height: H))
            advance(s, width: w, height: H)
            remaining -= s
            elapsed += s
            steps += 1
        }

        let lowest = h.min() ?? 0
        if lowest > 0.9 * H { topOff = min(1, topOff + dt / 0.14) }
        let f = Self.draw(h: h, width: w, height: H, topOff: topOff)
        let frame = Frame(body: f.body, surface: f.surface, full: topOff >= 1)
        cached = (date, frame)
        return frame
    }

    /// The largest stable step: no wave may cross more than ~0.45 of a column per step.
    private func stableStep(width w: CGFloat, height H: CGFloat) -> CGFloat {
        let g = Self.gravity
        var fastest = Self.inflow + (g * H).squareRoot()
        for i in 0..<Self.columns where h[i] > 1e-3 {
            fastest = max(fastest, abs(q[i] / h[i]) + (g * h[i]).squareRoot())
        }
        return 0.45 * (w / CGFloat(Self.columns)) / fastest
    }

    private func advance(_ dt: CGFloat, width w: CGFloat, height H: CGFloat) {
        let n = Self.columns, g = Self.gravity
        let dx = w / CGFloat(n)
        // The inlet ramps up over the first 50 ms, like a tap opening.
        let speed = Self.inflow * min(1, elapsed / 0.05)
        @inline(__always) func flux(_ hh: CGFloat, _ qq: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            guard hh > 1e-4 else { return (0, 0, 0) }
            let u = qq / hh
            return (qq, qq * u + 0.5 * g * hh * hh, abs(u) + (g * hh).squareRoot())
        }
        // Fluxes through the n + 1 faces; ghost cells: the inlet on the left, a mirror (wall) on the right.
        var fh = [CGFloat](repeating: 0, count: n + 1)
        var fq = [CGFloat](repeating: 0, count: n + 1)
        for i in 0...n {
            let hl = i == 0 ? H : h[i - 1], ql = i == 0 ? H * speed : q[i - 1]
            let hr = i == n ? h[n - 1] : h[i], qr = i == n ? -q[n - 1] : q[i]
            let a = flux(hl, ql), b = flux(hr, qr)
            let s = max(a.2, b.2)
            fh[i] = 0.5 * (a.0 + b.0) - 0.5 * s * (hr - hl)
            fq[i] = 0.5 * (a.1 + b.1) - 0.5 * s * (qr - ql)
        }
        let r = dt / dx
        for i in 0..<n {
            h[i] -= r * (fh[i + 1] - fh[i])
            q[i] -= r * (fq[i + 1] - fq[i])
            if h[i] < 1e-4 { h[i] = 0; q[i] = 0 }
            // The button's ceiling: water can't rise above it, and loses its upward push there.
            if h[i] > H { q[i] *= H / h[i]; h[i] = H }
            q[i] *= 1 - 0.6 * dt          // a little friction with the floor
        }
    }

    /// The water as a filled shape and its surface line, smoothed through the column depths.
    private static func draw(h: [CGFloat], width w: CGFloat, height H: CGFloat, topOff: CGFloat)
        -> (body: Path, surface: Path) {
        let n = h.count
        let dx = w / CGFloat(n)
        // Light smoothing so single columns don't show as steps.
        var s = h
        for i in 0..<n {
            let a = h[max(i - 1, 0)], b = h[i], c = h[min(i + 1, n - 1)]
            s[i] = (a + 2 * b + c) / 4
        }
        let ease = topOff * topOff * (3 - 2 * topOff)
        var pts: [CGPoint] = [CGPoint(x: -2, y: H - (H + (H - H) * ease))]
        for i in 0..<n {
            let depth = s[i] + (H + 2 - s[i]) * ease
            pts.append(CGPoint(x: (CGFloat(i) + 0.5) * dx, y: H - depth))
        }
        pts.append(CGPoint(x: w + 2, y: pts.last!.y))
        // The dry part ahead of the front sits on the floor, so the front is a sloped edge that reaches it.
        var surface = Path()
        surface.move(to: pts[0])
        for i in 1..<pts.count {
            let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
            surface.addQuadCurve(to: mid, control: pts[i - 1])
        }
        surface.addLine(to: pts[pts.count - 1])
        var body = surface
        body.addLine(to: CGPoint(x: w + 2, y: H + 4))
        body.addLine(to: CGPoint(x: -2, y: H + 4))
        body.closeSubpath()
        return (body, surface)
    }
}

// MARK: - Sun

/// Adding time outside, from the Sun tile — the same sheet as water, in minutes: drag the line slider (5 to 120
/// minutes) and add it as a session.
struct SunSheet: View {
    /// Today's minutes so far (manual sessions or Apple Watch daylight, whichever is larger) and the goal.
    let minutes: Double
    let goal: Int
    let onAdd: (Double) -> Void
    @State private var amount = 15.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add time outside").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                Text("\(Int(minutes)) of \(goal) min today").font(.bentoBody).foregroundColor(Mono.label)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(amount))").font(.bentoNumber(44)).tracking(Font.bentoTracking(44))
                    .contentTransition(.numericText())
                    .animation(Motion.small, value: amount)
                Text("min").font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.label)
            }
            .foregroundColor(Mono.text)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)

            LineRuler(amount: $amount, range: 5...120, step: 5, major: 15, spokenUnit: "minutes") { "\($0)" }
                .padding(.horizontal, -20)

            SunShineButton(title: "Add \(Int(amount)) min", onShone: add)
        }
        .padding(20)
        .presentationDetents([.height(380)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func add() {
        onAdd(amount)
        dismiss()
    }
}

// MARK: - Weather

/// The weather card from Home's header: the conditions' symbol, the temperature large and a short summary, with a
/// nudge towards the sun goal in clear daylight. Without location it explains why and offers the prompt.
struct WeatherSheet: View {
    let current: WeatherService.Current?
    let status: CLAuthorizationStatus
    let sunGoal: Int
    /// Decides the hemisphere for the season; without a location, the northern one is assumed.
    let latitude: Double?
    let onAllowLocation: () -> Void

    var body: some View {
        let season = Season(date: .now, latitude: latitude)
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
                if let current {
                    HStack(alignment: .center, spacing: 18) {
                        Image(systemName: current.symbol).symbolRenderingMode(.multicolor)
                            .font(.system(size: 54))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current.temperature).font(.display(52)).foregroundColor(Mono.text)
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(current.summary).font(.bentoBody).foregroundColor(Mono.label)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if current.isDay && current.code <= 2 {
                        Text("Clear and light out — a good time for your \(sunGoal) minutes outside.")
                            .font(.ui(size: 13)).foregroundColor(Mono.label)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().tint(Mono.text)
                        Text("Checking the weather…").font(.bentoBody).foregroundColor(Mono.label)
                    }
                }
            }
            Spacer(minLength: 8)

            // The season, brutalist: a mono label over the name in heavy caps, flush left and as big as the card
            // allows.
            VStack(alignment: .leading, spacing: 0) {
                Text("Season").font(.mono(11, .semibold)).tracking(1.6).textCase(.uppercase)
                    .foregroundColor(Mono.label)
                Text(season.name.uppercased()).font(.display(76)).tracking(-2.2).foregroundColor(Mono.text)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.leading, -3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 20)
        .background(alignment: .bottomTrailing) {
            Image(LineArt.sun.rawValue).resizable().scaledToFit().frame(width: 150, height: 150)
                .opacity(0.14).offset(x: 30, y: 30).accessibilityHidden(true)
        }
        .presentationDetents([.height(360)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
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
    let readOnly: Bool
    let onAdd: () -> Void
    let onEdit: (MealEntry) -> Void
    var onEditHome: () -> Void = {}
    let onDelete: (MealEntry) -> Void
    @State private var pendingDelete: MealEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(meals.isEmpty ? "Meals" : "Meals · \(meals.count)").font(.bentoLabel).foregroundColor(Mono.label)
                Spacer()
                if !readOnly {
                    Button(action: onAdd) { Label("Add", systemImage: "plus").padding(.horizontal, 4) }
                        .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 36))
                        .fixedSize()
                        .accessibilityLabel("Log food")
                }
            }
            .padding(.bottom, 4)

            if meals.isEmpty {
                Text(readOnly ? "Nothing logged this day" : "Nothing logged yet. Add a meal or scan one.")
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
                            if !readOnly {
                                Button(role: .destructive) { pendingDelete = meal } label: { Label("Remove", systemImage: "trash") }
                            }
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
            Text("It's removed from today's totals and from anything you've shared.")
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
        .accessibilityHint(readOnly ? "Opens the portion" : "Opens the portion. Touch and hold to remove")
    }
}
