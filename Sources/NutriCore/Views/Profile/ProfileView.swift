import SwiftUI
import SwiftData
import Charts

enum ProfileRoute: Hashable { case settings, goals }

/// The Profile tab, as Liquid Glass over a dark base with slow coloured glows:
/// 1. Header: glass avatar with your initial, your name and membership, and Settings.
/// 2. Bento cluster in one clear-glass holder: Daily energy (lime glass, the last three meals as glossy bubbles), and a
///    2×2 of add food, the meal-photo stack (+N), the rune (streak and insights) and the latest meal with today's
///    count.
/// 3. Details card: weight, height, age, activity (tap one to change it), expanding with More info.
/// 4. Greeting, then the ask bar: ask about what you've logged, or jump to Scan.
/// Raw, Sun and Friends stay reachable at the bottom; Pro, legal and signing out live in Settings.
struct ProfileView: View {
    /// Opens the Add food page, which lives over the whole app.
    var onSearch: () -> Void = {}
    /// The same page, ready to write out a meal.
    var onWrite: () -> Void = {}
    enum Sheet: Identifiable {
        case editHeight, editAge, editGoal, weight, plan, trends, addWater, addSun, health
        var id: Self { self }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var profiles: [UserProfile]
    @Query(sort: \BiomarkerReading.date) private var readings: [BiomarkerReading]
    @Query private var recentMeals: [MealEntry]
    @StateObject private var social = SocialService.shared
    @StateObject private var subscription = SubscriptionManager.shared

    @State private var route: ProfileRoute?
    @State private var pushed: SecondaryScreen?
    @State private var sheet: Sheet?
    /// Log, Week and History open as edge-to-edge bottom panels.
    @State private var panel: Panel?
    enum Panel { case log, energy, history }
    @State private var showScan = false
    /// The small trophy tile's 3D cup, built off the main thread.
    @State private var trophyScene: TrophyScene?
    @State private var trophyShown = false
    /// The last day the daily brief was opened: the trophy tile shows an alert until today's has been seen.
    @AppStorage(DailyBriefGate.seenDayKey) private var briefSeenDay: Double = 0
    @ObservedObject private var auth = AuthManager.shared
    @State private var expanded = false
    /// The extra stats' natural height, measured, so the panel can open to exactly that.
    @State private var extraHeight: CGFloat = 0
    @Namespace private var glassSpace

    init(onSearch: @escaping () -> Void = {}, onWrite: @escaping () -> Void = {}) {
        self.onSearch = onSearch
        self.onWrite = onWrite
        let start = Calendar.current.date(byAdding: .day, value: -30, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _recentMeals = Query(filter: #Predicate<MealEntry> { $0.date >= start }, sort: \MealEntry.date, order: .reverse)
    }

    private var profile: UserProfile? { profiles.first }

    static let activities: [(String, String)] = [
        ("sedentary", "Sedentary"), ("light", "Light"), ("moderate", "Moderate"), ("active", "Active"), ("veryActive", "Very active"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header.padding(.top, 4)
                    if let profile {
                        bento(profile)
                        details(profile)
                        if SocialService.isEnabled { friendsCard }
                    } else {
                        setUp
                    }
                }
                .padding(.horizontal, Bento.margin)
                .padding(.bottom, 130)   // clears the tab bar
            }
            .scrollDisabled(AppTour.shared.isRunning)
            .glassLightFollowsScroll()
            .sharedBackdropRoot()
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Profile") // names the back button on pushed screens
            .navigationDestination(item: $pushed) { $0.destination }
            // The Friends card's faces and requests (bootstrap loads them at sign-in; this catches up on a return).
            .task {
                if trophyScene == nil { trophyScene = await TrophyScene.load() }
                await TrophyScene.preload()   // the brief's own cup, so opening it from the trophy is smooth
            }
            .task {
                if SocialService.isEnabled, social.myId != nil { await social.refreshFriends() }
                #if DEBUG
                // Screenshots: `-uiTestFriends` opens Friends (with `-demoFriends` for made-up friends).
                if ProcessInfo.processInfo.arguments.contains("-uiTestFriends") { pushed = .friends }
                if ProcessInfo.processInfo.arguments.contains("-uiTestSettings") { route = .settings }
                #endif
            }
            .navigationDestination(item: $route) { route in
                switch route {
                case .settings: SettingsView().pushedScreen()
                case .goals: GoalsDestination(month: MonthMath.start(of: .now)).pushedScreen()
                }
            }
            .sheet(item: $sheet) { sheet in sheetContent(sheet) }
            .bottomPanel(isPresented: Binding(get: { panel != nil }, set: { if !$0 { panel = nil } }),
                         fraction: panel == .log ? 0.6 : 0.62) {
                if let profile { panelContent(profile) }
            }
            .fullScreenCover(isPresented: $showScan) { CameraView(onClose: { showScan = false }) }
        }
        // While Settings or Goals is pushed, its own back-swipe owns the left edge, not page swiping.
        .preference(key: ShowsPushedScreenKey.self, value: route != nil || pushed != nil)
    }

    private func displayName(_ profile: UserProfile?) -> String {
        if let name = social.myProfile?.name, !name.isEmpty { return name }
        if let name = profile?.name, !name.isEmpty { return name }
        return "Friend"
    }

    // MARK: - Header

    private var header: some View {
        let name = displayName(profile)
        return HStack(spacing: 12) {
            Text(String(name.prefix(1)).uppercased())
                .font(.ui(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 50, height: 50)
                .vitalisGlass(Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.ui(size: 15, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                Text(subscription.isSubscribed ? "Avalon Pro member" : "Avalon member")
                    .font(.ui(size: 13)).foregroundColor(.white.opacity(0.75))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { route = .settings } label: {
                Image(systemName: "gearshape").font(.ui(size: 18, weight: .medium)).foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .vitalisGlass(Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    // MARK: - Friends

    /// Friends: a few faces, new meals sent to you, who's waiting on you, and the way in.
    private var friendsCard: some View {
        Button { Haptics.tap(); pushed = .friends } label: {
            HStack(spacing: 14) {
                ZStack {
                    if social.friends.isEmpty {
                        Image(systemName: "person.2.fill").font(.ui(size: 17, weight: .medium)).foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                    } else {
                        ForEach(Array(social.friends.prefix(3).enumerated()), id: \.element.id) { i, friend in
                            AvatarView(url: friend.avatarUrl, name: friend.name, size: 36)
                                .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 2))
                                .offset(x: CGFloat(i) * 18)
                                .zIndex(Double(3 - i))
                        }
                    }
                }
                .frame(width: social.friends.isEmpty ? 44 : 36 + CGFloat(min(social.friends.count, 3) - 1) * 18,
                       alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Friends").font(.ui(size: 17, weight: .semibold)).foregroundColor(.white)
                    Text(friendsCaption).font(.ui(size: 13)).foregroundColor(.white.opacity(0.65)).lineLimit(2)
                }
                Spacer(minLength: 8)
                if social.incoming.count + social.unseenCount > 0 {
                    Text("\(social.incoming.count + social.unseenCount)").font(.ui(size: 12, weight: .bold)).foregroundColor(.white)
                        .frame(minWidth: 22, minHeight: 22)
                        .padding(.horizontal, 3)
                        .vitalisGlass(Capsule(), tint: .ncEmber)
                }
                Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.6))
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Friends. \(friendsCaption)")
        .accessibilityHint("Shows your friends and what they send you")
    }

    private var friendsCaption: String {
        // Not `social.myId`, which reads the keychain every time it's asked.
        if !auth.isAuthenticated, !SocialService.isDemo { return "Sign in to add friends" }
        if !social.incoming.isEmpty {
            return social.incoming.count == 1 ? "1 friend request" : "\(social.incoming.count) friend requests"
        }
        if social.unseenCount > 0 {
            return social.unseenCount == 1 ? "1 new meal for you" : "\(social.unseenCount) new meals for you"
        }
        if social.friends.isEmpty { return "Send each other what you're eating" }
        return social.friends.count == 1 ? "1 friend · send them a meal" : "\(social.friends.count) friends · send a meal"
    }

    // MARK: - Bento cluster

    private func bento(_ profile: UserProfile) -> some View {
        let week = weekMeals
        let latestPhoto = week.first(where: { $0.photoData != nil })?.photoData

        return GlassGroup(spacing: 4) {
            FlexRow(ratios: [1.1, 1], spacing: 10) {
                // This month's goals: a dot per day, on target or not. (The week's energy is in Trends and History.)
                Button { route = .goals } label: {
                    GoalsMonthTile(meals: recentMeals, calorieGoal: profile.dailyCalorieGoal)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        // The landing page's line drawings: the sprig rising out of the corner.
                        .background(alignment: .bottomTrailing) {
                            Image(LineArt.sprig.rawValue).resizable().scaledToFit()
                                .frame(width: 104, height: 104)
                                .opacity(0.18)
                                .offset(x: 18, y: 22)
                                .accessibilityHidden(true)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                        .vitalisGlass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: .vitalisLime, interactive: true)
                        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens your goals")

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        smallTile(tint: nil, label: "Log", action: { panel = .log }) {
                            tileFace(icon: "square.and.pencil", title: "Log")
                        }
                        smallTile(tint: Color(hex: "#E0A458"), label: "Trends", action: { sheet = .trends }) {
                            tileFace(icon: "chart.line.uptrend.xyaxis", title: "Trends")
                        }
                    }
                    HStack(spacing: 10) {
                        // This week's trophy, the one the daily brief awards; tapping opens the brief.
                        let tier = weekTier(profile)
                        let briefNew = briefSeenDay < Calendar.current.startOfDay(for: .now).timeIntervalSinceReferenceDate
                        smallTile(tint: tier == .none ? nil : tier.colors.dark.opacity(0.55),
                                  label: (tier == .none ? "No trophy yet this week" : "This week's trophy, \(tier.title)")
                                      + (briefNew ? ". Today's brief is new" : ""),
                                  action: { Haptics.tap(); DailyBriefGate.open() }) {
                            // The daily brief's 3D cup, small, tilting with the phone; just the trophy, no name.
                            ZStack {
                                if let trophyScene {
                                    WhilePageVisible { visible in
                                        TrophyView(scene: trophyScene, tier: tier,
                                                   active: trophyShown && visible && route == nil && pushed == nil)
                                    }
                                        .padding(4)
                                        .transition(.opacity)
                                } else {
                                    TrophyBadge(tier: tier, size: 30)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // An alert, like History's count, until today's brief has been opened.
                            .overlay(alignment: .topTrailing) {
                                if briefNew {
                                    Text("1").font(.ui(size: 12, weight: .bold)).foregroundColor(.white)
                                        .frame(minWidth: 22, minHeight: 22)
                                        .padding(.horizontal, 3)
                                        .vitalisGlass(Capsule(), tint: .ncEmber)
                                        .padding(7)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .animation(Motion.small, value: briefNew)
                            .animation(.easeOut(duration: 0.3), value: trophyScene == nil)
                            .onAppear { trophyShown = true }
                            .onDisappear { trophyShown = false }
                            .accessibilityHidden(true)
                        }
                        .tourTarget(.trophy)
                        smallTile(tint: Color(hex: "#6E9A5B"), photo: latestPhoto,
                                  label: "History, \(week.count) meals in the last 7 days", action: { panel = .history }) {
                            ZStack {
                                tileFace(icon: "clock.arrow.circlepath", title: "History")
                                Text("\(week.count)").font(.ui(size: 12, weight: .bold)).foregroundColor(.white)
                                    .frame(minWidth: 22, minHeight: 22)
                                    .padding(.horizontal, 3)
                                    .vitalisGlass(Capsule(), tint: .ncEmber)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                    .padding(7)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .vitalisGlass(RoundedRectangle(cornerRadius: 38, style: .continuous), holder: true)
        }
        // No moving light on these tiles, and no tilt: the cluster stays still and centred.
        .environment(\.vitalisUnlit, true)
    }

    /// The week's trophy as the daily brief awards it (the seven full days before today).
    private func weekTier(_ profile: UserProfile) -> AwardTier {
        WeekReview.lastSevenDays(meals: recentMeals, goals: NutrientGoals.from(profile))
            .awards.first { $0.id == "week" }?.tier ?? .none
    }

    /// A small tile's face: an icon over its name, centred, so no tile is ever blank.
    private func tileFace(icon: String, title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.ui(size: 19, weight: .medium)).foregroundColor(.white.opacity(0.92))
            Text(title).font(.ui(size: 12, weight: .semibold)).foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
        .accessibilityHidden(true)
    }

    private func smallTile<Content: View>(tint: Color?, photo: Data? = nil, label: String,
                                          action: @escaping () -> Void,
                                          @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button(action: action) {
            content()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 80)
                .aspectRatio(1, contentMode: .fit)
                .background {
                    if let photo, let image = UIImage(data: photo) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .opacity(0.55)
                            .clipShape(shape)
                    }
                }
                .vitalisGlass(shape, tint: tint, interactive: true)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(minWidth: 0, maxWidth: .infinity)   // the four small tiles always share the width equally
        .accessibilityLabel(label)
    }

    // MARK: - Details

    /// Body stats as capsules, like the Body tab before: a small label over the value in dot-matrix numerals with
    /// its unit and a faint glow. Weight, height, age and goal first; More info adds BMI, daily energy, activity and
    /// sex. Tap one to change it.
    private func details(_ profile: UserProfile) -> some View {
        let activity = Self.activities.first { $0.0 == profile.activityLevel }?.1 ?? profile.activityLevel
        let bmi = profile.heightCm > 0 ? profile.weightKg / pow(profile.heightCm / 100, 2) : 0
        return VStack(spacing: 10) {
            pair {
                statCapsule("Weight", NutrientRow.dec(Units.weight(profile.weightKg)), Units.weightUnit, glow: .vitalisLime) { sheet = .weight }
            } right: {
                statCapsule("Height", "\(Int(Units.height(profile.heightCm).rounded()))", Units.heightUnit, glow: .ncPrimary) { sheet = .editHeight }
            }
            pair {
                statCapsule("Age", "\(profile.age)", "yrs", glow: .ncPrimary) { sheet = .editAge }
            } right: {
                statCapsule("Goal", NutrientRow.dec(Units.weight(profile.goalWeightKg)), Units.weightUnit, glow: .ncMoss) { sheet = .editGoal }
            }
            linkRow("moon.zzz", "Sleep and activity", hint: "Sleep, recovery, workouts and steps from Apple Health") { sheet = .health }
            linkRow("snowflake", "Raw food safety", hint: "Recalls, batches and your freezer log") { pushed = .raw }
            // The extra stats sit in a clipped panel whose height opens and closes, so nothing below ever overlaps
            // them mid-animation.
            VStack(spacing: 10) {
                    pair {
                        statCapsule("BMI", bmi > 0 ? String(format: "%.1f", bmi) : "-", "", glow: .ncPrimary, action: nil)
                    } right: {
                        statCapsule("Daily", "\(Int(profile.dailyCalorieGoal))", "kcal", glow: .ncEmber) { panel = .energy }
                    }
                    pair {
                        wordCapsule("Activity", activity) { sheet = .plan }
                    } right: {
                        wordCapsule("Sex", profile.isMale ? "Male" : "Female") { sheet = .plan }
                    }
                    wordCapsule("Diet", profile.dietType) { sheet = .plan }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { extraHeight = $0 }
            .frame(height: expanded ? extraHeight : 0, alignment: .top)
            .opacity(expanded ? 1 : 0)
            .clipped()
            .padding(.top, expanded ? 0 : -10)   // no extra gap while closed
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)

            Button {
                Haptics.tap()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.expand) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(expanded ? "Less info" : "More info").font(.ui(size: 15, weight: .medium))
                    Image(systemName: "chevron.down").font(.ui(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .vitalisGlass(Capsule(), interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Hides the extra body details" : "Shows the rest of your body details")
        }
    }

    private func linkRow(_ icon: String, _ title: LocalizedStringKey, hint: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18, weight: .light)).frame(width: 24)
                Text(title).font(.ui(size: 15, weight: .medium))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .light)).foregroundColor(.white.opacity(0.6))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 22).frame(minHeight: 56)
            .vitalisGlass(Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }

    /// Two equal capsules side by side; stacked at accessibility text sizes.
    @ViewBuilder private func pair<L: View, R: View>(@ViewBuilder _ left: () -> L, @ViewBuilder right: () -> R) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { left(); right() }.fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) { left(); right() }
        }
    }

    /// An 84 pt capsule: label, dot-matrix value and mono unit, with a faint glow at the top left.
    private func statCapsule(_ label: String, _ value: String, _ unit: String, glow: Color,
                             action: (() -> Void)?) -> some View {
        capsule(label: label, glow: glow, action: action, spoken: "\(value) \(unit)") {
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                DotMatrixText(text: value, pitch: 3.4).bloom()
                if !unit.isEmpty {
                    Text(unit).font(.mono(11, .semibold)).tracking(0.66).textCase(.uppercase)
                        .foregroundColor(.white.opacity(0.72))
                }
            }
        }
    }

    /// The same capsule for a word value (activity, sex).
    private func wordCapsule(_ label: String, _ value: String, action: @escaping () -> Void) -> some View {
        capsule(label: label, glow: .ncPrimary, action: action, spoken: value) {
            Text(value).font(.ui(size: 17, weight: .semibold)).foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func capsule<V: View>(label: String, glow: Color, action: (() -> Void)?, spoken: String,
                                  @ViewBuilder value: () -> V) -> some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.ui(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.72)).lineLimit(1)
            value()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .frame(minHeight: 84)
        .background {
            RadialGradient(colors: [glow.opacity(0.18), .clear], center: .topLeading, startRadius: 0, endRadius: 140)
                .clipShape(Capsule())
        }
        .vitalisGlass(Capsule(), interactive: action != nil)
        .contentShape(Capsule())
        return Group {
            if let action {
                Button(action: action) { content }
                    .buttonStyle(.plain)
                    .accessibilityHint("Changes \(label.lowercased())")
            } else {
                content
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spoken)
    }

    // MARK: - No profile and More

    private var setUp: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Set up your profile so your targets can be worked out for you.")
                .font(.ui(size: 15)).foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink(destination: ProfileSetupView()) { Text("Set up profile") }
                .buttonStyle(.bentoPrimary)
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    // MARK: - Sheets

    @ViewBuilder private func panelContent(_ profile: UserProfile) -> some View {
        switch panel {
        case .log:
            AddMenuSheet { choice in
                panel = nil
                switch choice {
                case .food: onSearch()
                case .write: onWrite()
                case .scan: showScan = true
                case .water: sheet = .addWater
                case .sun: sheet = .addSun
                case .weight: sheet = .weight
                }
            }
        case .energy:
            WeekEnergySheet(profile: profile, meals: weekMeals, days: Self.lastSevenDays)
        case .history:
            MealHistorySheet(meals: weekMeals, days: Self.lastSevenDays, goals: NutrientGoals.from(profile))
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        if let profile {
            switch sheet {
            case .editHeight:
                StatEditor(title: "Height", unit: Units.heightUnit, range: Units.isImperial ? 48...87 : 120...220, step: 1,
                           major: Units.isImperial ? 12 : 10, value: Units.height(profile.heightCm).rounded()) {
                    profile.heightCm = Units.cm(fromShown: $0); save("Height saved")
                }
            case .editAge:
                StatEditor(title: "Age", unit: "yrs", range: 13...100, step: 1, major: 5, value: Double(profile.age)) {
                    profile.age = Int($0); save("Age saved")
                }
            case .editGoal:
                StatEditor(title: "Goal weight", unit: Units.weightUnit, range: Units.isImperial ? 66...440 : 30...200, step: 1,
                           major: 10, value: Units.weight(profile.goalWeightKg).rounded()) {
                    profile.goalWeightKg = Units.kg(fromShown: $0); save("Goal saved. \(Int(profile.dailyCalorieGoal).formatted()) kcal a day")
                }
            case .weight:
                WeightTrendSheet(current: profile.weightKg, goal: profile.goalWeightKg,
                                 logs: readings.filter { $0.kind == BiomarkerKind.weight.rawValue }) { kg in
                    let reading = BiomarkerReading()
                    reading.date = .now
                    reading.kind = BiomarkerKind.weight.rawValue
                    reading.value = kg
                    reading.source = "manual"
                    modelContext.insert(reading)
                    profile.weightKg = kg
                    save("Weight logged")
                }
            case .plan:
                PlanEditor(sex: profile.isMale ? "Male" : "Female", activity: profile.activityLevel, diet: profile.dietType,
                           activities: Self.activities, profile: profile) { sex, activity, diet in
                    profile.sex = sex
                    profile.dietType = diet
                    profile.activityLevel = activity
                    save("Plan saved")
                }
            case .health: HealthSheet()
            case .trends: TrendsSheet(profile: profile, sunGoal: sunGoal)
            case .addWater:
                WaterSheet(drinksMl: todayWaterMl(), foodMl: FoodWater.millilitres(in: todaysMeals),
                           onAdd: { ml in addWater(ml) }, onRemove: { ml in removeWater(ml) })
            case .addSun:
                SunSheet(minutes: todaySunMinutes(), goal: sunGoal, lastAdded: lastManualSun()?.minutes,
                         onAdd: { minutes in addSun(minutes) }, onRemoveLast: { removeLastSun() })
            }
        }
    }

    @AppStorage(RawSettings.sunGoalKey) private var sunGoal = 30

    private var todaysMeals: [MealEntry] { recentMeals.filter { Calendar.current.isDateInToday($0.date) } }

    /// The last seven days, oldest first, ending today.
    static var lastSevenDays: [Date] {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        return (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Meals from the last seven days, newest first.
    private var weekMeals: [MealEntry] {
        let start = Self.lastSevenDays.first ?? .now
        return recentMeals.filter { $0.date >= start }
    }

    /// Average kcal a day over the days that have something logged (empty days would read as fasting).
    static func dailyAverage(_ meals: [MealEntry]) -> Double {
        let days = Set(meals.map { Calendar.current.startOfDay(for: $0.date) }).count
        return days > 0 ? meals.totalCalories / Double(days) : 0
    }

    private func removeWater(_ ml: Double) {
        let hydration = todayHydration()
        let ounces = min(ml / WaterSheet.mlPerOunce, hydration.waterOunces)
        hydration.waterOunces -= ounces
        try? modelContext.save()
        HealthKitManager.shared.removeDietaryWater(ounces: ounces)
        ToastCenter.shared.show("Removed \(Int(ml.rounded())) ml water")
    }

    /// The newest session added by hand today.
    private func lastManualSun() -> SunSession? {
        let start = Calendar.current.startOfDay(for: .now)
        let found = try? modelContext.fetch(FetchDescriptor<SunSession>(
            predicate: #Predicate { $0.start >= start && $0.source == "manual" }, sortBy: [SortDescriptor(\.start)]))
        return found?.last
    }

    private func removeLastSun() {
        guard let session = lastManualSun() else { return }
        let minutes = Int(session.minutes)
        modelContext.delete(session)
        try? modelContext.save()
        ToastCenter.shared.show("Removed \(minutes) min outside")
    }

    private func todayHydration() -> DailyHydration {
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? .now
        let found = try? modelContext.fetch(FetchDescriptor<DailyHydration>(predicate: #Predicate { $0.date >= start && $0.date < end }))
        if let first = found?.first { return first }
        let new = DailyHydration()
        modelContext.insert(new)
        return new
    }

    private func todayWaterMl() -> Double { todayHydration().waterOunces * WaterSheet.mlPerOunce }

    private func todaySunMinutes() -> Double {
        let start = Calendar.current.startOfDay(for: .now)
        let sessions = (try? modelContext.fetch(FetchDescriptor<SunSession>(predicate: #Predicate { $0.start >= start }))) ?? []
        return sessions.reduce(0) { $0 + $1.minutes }
    }

    private func addWater(_ ml: Double) {
        let ounces = ml / WaterSheet.mlPerOunce
        todayHydration().waterOunces += ounces
        HealthKitManager.shared.saveDietaryWater(ounces: ounces)
        try? modelContext.save()
        Haptics.success()
        ToastCenter.shared.show("Added \(Int(ml)) ml water", branded: true)
    }

    private func addSun(_ minutes: Double) {
        let session = SunSession()
        session.start = .now
        session.minutes = minutes
        session.source = "manual"
        modelContext.insert(session)
        try? modelContext.save()
        Haptics.success()
        ToastCenter.shared.show("Added \(Int(minutes)) min outside", branded: true)
    }

    private func save(_ message: String) {
        try? modelContext.save()
        Haptics.success()
        ToastCenter.shared.show(message)
    }
}

// MARK: - Liquid Glass

extension EnvironmentValues {
    /// Turns off the moving light on Vitalis glass inside (the Profile bento keeps still glass).
    @Entry var vitalisUnlit = false
}

extension Color {
    static let vitalisLime = Color(hex: "#D7F25A")
}

extension View {
    /// A slight bloom on numbers: a soft white glow that adds light (plus-lighter), so behind Liquid Glass it lifts
    /// the glass around the digits rather than sitting on top as a flat shadow. Off under Reduce Transparency.
    func bloom(_ radius: CGFloat = 6, strength: Double = 0.55) -> some View {
        modifier(Bloom(radius: radius, strength: strength))
    }
}

private struct Bloom: ViewModifier {
    let radius: CGFloat
    let strength: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
        } else {
            content
                .background {
                    content.blur(radius: radius).opacity(strength).blendMode(.plusLighter)
                        .accessibilityHidden(true)
                }
                .shadow(color: .white.opacity(0.18 * strength), radius: radius * 1.6)
        }
    }
}

/// Native Liquid Glass on iOS 26 (tinted, clear, interactive on tappable shapes); ultra-thin material with a thin
/// white highlight before; a solid dark surface under Reduce Transparency. `holder` is the clear frame around a
/// group of glass tiles: drawn see-through, so the tiles inside it keep their own edges instead of merging into it.
struct VitalisGlass<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive = false
    var holder = false
    /// Dark, unlit glass for controls that need contrast (the ask bar): an ink tint and no moving light.
    var dark = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.vitalisUnlit) private var unlit

    func body(content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(shape.fill(Color(hex: "#141614")))
                .overlay(shape.stroke(Color.white.opacity(contrast == .increased ? 0.5 : 0.14), lineWidth: 1))
        } else if holder {
            content
                .background(shape.fill(Color.white.opacity(0.03)))
                .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 1))
        } else if dark {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular.tint(Color.black.opacity(0.55)).interactive(interactive), in: shape)
            } else {
                content
                    .background(shape.fill(Color.black.opacity(0.5)))
                    .background(shape.fill(.ultraThinMaterial))
                    .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
                    .environment(\.colorScheme, .dark)
            }
        } else if #available(iOS 26.0, *) {
            // The moving light caught inside the glass, behind the content (none where unlit).
            content.glassSheen(in: shape, strength: unlit ? 0 : 0.9).glassEffect(glass, in: shape)
        } else {
            content
                .glassSheen(in: shape, strength: unlit ? 0 : 0.9)
                .background(shape.fill(.ultraThinMaterial))
                .background(shape.fill((tint ?? .clear).opacity(0.25)))
                .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .environment(\.colorScheme, .dark)
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        let base: Glass = tint.map { Glass.regular.tint($0.opacity(0.32)) } ?? .clear
        return base.interactive(interactive)
    }
}

extension View {
    /// Vitalis's glass (Liquid Glass on iOS 26, a frosted fallback before): Profile's panels, Ask's bar and chat.
    func vitalisGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false, holder: Bool = false,
                                dark: Bool = false) -> some View {
        modifier(VitalisGlass(shape: shape, tint: tint, interactive: interactive, holder: holder, dark: dark))
    }

    /// Lets a glass shape morph as it changes (iOS 26), unless Reduce Motion is on.
    @ViewBuilder fileprivate func vitalisGlassID(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(iOS 26.0, *), !UIAccessibility.isReduceMotionEnabled {
            glassEffectID(id, in: ns)
        } else {
            self
        }
    }
}

/// Home's calorie ring at tile size: gray track, white arc, the kcal with the target under it.
private struct TileRing: View {
    let eaten: Double
    let goal: Double
    var caption = "of"
    private let size: CGFloat = 112
    private let width: CGFloat = 10

    var body: some View {
        let progress = goal > 0 ? eaten / goal : 0
        ZStack {
            Circle().stroke(Color.white.opacity(0.22), lineWidth: width)
            Circle()
                .trim(from: 0, to: min(progress, 1))
                .stroke(Color.white, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.glide(0.6), value: progress)
            VStack(spacing: 0) {
                AlgizMark().fill(Color.white.opacity(progress >= 1 ? 1 : 0.5)).frame(width: 8, height: 10)
                    .padding(.bottom, 3)
                Text(Int(eaten).formatted()).font(.bentoNumber(26)).tracking(Font.bentoTracking(26))
                    .foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("\(caption) \(Int(goal).formatted())").font(.ui(size: 11, weight: .medium)).foregroundColor(.white.opacity(0.8))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, width + 8)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Lays children out side by side in proportion to `ratios`, all at the height of the tallest.
private struct FlexRow: Layout {
    let ratios: [CGFloat]
    var spacing: CGFloat = 10

    private func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
        let r = (0..<count).map { $0 < ratios.count ? ratios[$0] : 1 }
        let sum = r.reduce(0, +)
        let room = max(0, total - spacing * CGFloat(max(0, count - 1)))
        return r.map { room * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 360
        let ws = widths(total, count: subviews.count)
        let h = zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ws = widths(bounds.width, count: subviews.count)
        var x = bounds.minX
        for (view, w) in zip(subviews, ws) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

// MARK: - Add menu

/// What the + tile adds: a meal (search or scan), water, time outside, or today's weight.
private struct AddMenuSheet: View {
    enum Choice { case food, write, scan, water, sun, weight }
    let onChoose: (Choice) -> Void

    private let items: [(Choice, String, String, String)] = [
        (.food, "fork.knife", "Food", "Search and log a meal"),
        (.write, "text.alignleft", "Write it out", "Type or say a whole meal"),
        (.scan, "viewfinder", "Scan", "Barcode or a photo of your plate"),
        (.water, "drop", "Water", "A glass or a bottle"),
        (.sun, "sun.max", "Time outside", "Minutes in daylight"),
        (.weight, "scalemass", "Weight", "Today's weigh-in"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Log").font(.ui(size: 22, weight: .bold)).foregroundColor(.white)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 8) {
                ForEach(items, id: \.2) { choice, icon, title, detail in
                    Button {
                        Haptics.tap()
                        onChoose(choice)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: icon).font(.ui(size: 17, weight: .medium)).foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .vitalisGlass(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.ui(size: 16, weight: .semibold)).foregroundColor(.white)
                                Text(detail).font(.ui(size: 12)).foregroundColor(.white.opacity(0.72))
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.5))
                        }
                        .padding(.horizontal, 14).frame(minHeight: 60)
                        .vitalisGlass(Capsule(), interactive: true)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }
}

// MARK: - Week and History sheets

/// This week's energy: the daily average against the target, a bar per day (Moss on target, Ember off, faint when
/// nothing was logged) under a dashed target line, how many days landed on target, and where the target comes from.
private struct WeekEnergySheet: View {
    let profile: UserProfile
    let meals: [MealEntry]
    let days: [Date]

    var body: some View {
        let goal = NutrientGoals.from(profile).calories
        let cal = Calendar.current
        var byDay: [Date: Double] = [:]
        for m in meals { byDay[cal.startOfDay(for: m.date), default: 0] += m.calories }
        let onTarget = days.filter { DayGoal(kcal: byDay[$0] ?? 0, goal: goal) == .onTarget }.count
        let ceiling = max(goal * 1.3, byDay.values.max() ?? 0)
        let chartHeight: CGFloat = 120

        return VStack(alignment: .leading, spacing: 16) {
            Text("This week").font(.ui(size: 22, weight: .bold)).foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(Int(ProfileView.dailyAverage(meals)).formatted()).font(.display(44)).foregroundColor(.white)
                Text("kcal a day · target \(Int(goal).formatted())").font(.ui(size: 15)).foregroundColor(.white.opacity(0.72))
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(days, id: \.self) { day in
                    let kcal = byDay[day] ?? 0
                    let status = DayGoal(kcal: kcal, goal: goal)
                    VStack(spacing: 6) {
                        Capsule()
                            .fill(status == .onTarget ? Color.ncMoss : status == .offTarget ? Color.ncEmber : Color.white.opacity(0.18))
                            .frame(height: max(10, chartHeight * kcal / max(ceiling, 1)))
                            .frame(height: chartHeight, alignment: .bottom)
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.mono(10, .semibold))
                            .foregroundColor(cal.isDateInToday(day) ? .white : .white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(Int(kcal)) kilocalories, \(status.spoken)")
                }
            }
            // The target as a dashed line across the bars.
            .overlay(alignment: .bottom) {
                Rectangle()
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundColor(.white.opacity(0.5))
                    .frame(height: 1)
                    .padding(.bottom, 16 + chartHeight * goal / max(ceiling, 1))
                    .accessibilityHidden(true)
            }

            Text("\(onTarget) of 7 days on target").font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                .foregroundColor(.white.opacity(0.72))
            Text("The target is worked out from your weight, height, age, sex and activity (Mifflin–St Jeor), a little under or over to reach your goal weight, plus what Apple Health says you've burned on Home. The average counts the days you logged.")
                .font(.ui(size: 13)).foregroundColor(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// History: every meal from the last seven days, grouped by day (newest first) with each day's total. Home shows one
/// day at a time; this is the week in one list.
private struct MealHistorySheet: View {
    let meals: [MealEntry]
    let days: [Date]
    let goals: NutrientGoals
    @State private var selected: MealEntry?

    var body: some View {
        let cal = Calendar.current
        let filled = days.reversed().compactMap { day -> (Date, [MealEntry])? in
            let list = meals.filter { cal.isDate($0.date, inSameDayAs: day) }.sorted { $0.date > $1.date }
            return list.isEmpty ? nil : (day, list)
        }
        return VStack(alignment: .leading, spacing: 14) {
            Text("History").font(.ui(size: 22, weight: .bold)).foregroundColor(.white)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            Text("Last 7 days · \(meals.count) meals").font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                .foregroundColor(.white.opacity(0.72))
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if filled.isEmpty {
                        Text("Nothing logged in the last 7 days.").font(.ui(size: 15)).foregroundColor(.white.opacity(0.72))
                    }
                    ForEach(filled, id: \.0) { day, list in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(cal.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                                    .font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                                Spacer()
                                Text("\(Int(list.totalCalories).formatted()) kcal").font(.ui(size: 13, weight: .medium))
                                    .foregroundColor(.white.opacity(0.72))
                            }
                            .accessibilityElement(children: .combine)
                            VStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { i, meal in
                                    // Tap a meal for everything in it.
                                    Button { Haptics.selection(); selected = meal } label: {
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(meal.foodName.components(separatedBy: ",").first?.capitalized ?? meal.foodName)
                                                    .font(.ui(size: 15, weight: .medium)).foregroundColor(.white).lineLimit(1)
                                                Text("\(MealSlot.name(for: meal.date)) · \(meal.date.formatted(date: .omitted, time: .shortened)) · \(Int(meal.servingSize)) g")
                                                    .font(.ui(size: 12)).foregroundColor(.white.opacity(0.65))
                                            }
                                            Spacer(minLength: 8)
                                            Text("\(Int(meal.calories).formatted()) kcal").font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                                            Image(systemName: "chevron.right").font(.ui(size: 11, weight: .semibold))
                                                .foregroundColor(.white.opacity(0.5))
                                        }
                                        .frame(minHeight: 56)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1) } }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityHint("Shows what was in it")
                                }
                            }
                            .padding(.horizontal, 16)
                            .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $selected) { MealDetailSheet(meal: $0, goals: goals) }
    }
}

/// One logged meal in full: what and when, where the data came from, energy and macros, its water, whether it was
/// and every vitamin and mineral it gave as a share of the day's target — the biggest first.
struct MealDetailSheet: View {
    let meal: MealEntry
    let goals: NutrientGoals
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var sending = false
    @StateObject private var social = SocialService.shared

    var body: some View {
        let nutrients = buildNutrientList(from: [meal], goals: goals)
            .filter { $0.group != .macros && $0.current > 0 }
            .sorted { $0.share > $1.share }
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(meal.foodName).font(.ui(size: 22, weight: .bold)).foregroundColor(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("\(MealSlot.name(for: meal.date)) · \(meal.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) · \(meal.amountText)")
                            .font(.ui(size: 13)).foregroundColor(.white.opacity(0.7))
                        if !meal.source.isEmpty {
                            Text("Data: \(meal.source)").font(.mono(11, .semibold)).tracking(0.6).textCase(.uppercase)
                                .foregroundColor(.white.opacity(0.6))
                        }
                    }
                    Spacer(minLength: 8)
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Close")
                }

                HStack(spacing: 8) {
                    Button { editing = true } label: { Label("Edit portion", systemImage: "slider.horizontal.3") }
                        .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 36))
                        .fixedSize()
                        .sheet(isPresented: $editing) { MealEditSheet(meal: meal) }
                    if SocialService.isEnabled, social.canSend, !social.friends.isEmpty {
                        Button { sending = true } label: { Label("Send to a friend", systemImage: "paperplane") }
                            .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 36))
                            .fixedSize()
                            .sheet(isPresented: $sending) { SendMealSheet(foods: SendMealSheet.short(meal.foodName)) }
                    }
                }

                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(Int(meal.calories).formatted()).font(.display(44)).foregroundColor(.white)
                    Text("kcal · \(Int((meal.calories / max(goals.calories, 1) * 100).rounded()))% of your day")
                        .font(.ui(size: 14)).foregroundColor(.white.opacity(0.72))
                }
                .accessibilityElement(children: .combine)

                HStack(spacing: 8) {
                    macro("Protein", meal.protein)
                    macro("Carbs", meal.carbohydrates)
                    macro("Fat", meal.totalFat)
                    macro("Water", FoodWater.grams(in: meal), unit: "ml")
                }

                Text("Vitamins and minerals").font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                    .foregroundColor(.white.opacity(0.72)).padding(.top, 4)
                VStack(spacing: 0) {
                    if nutrients.isEmpty {
                        Text("No vitamins or minerals are recorded for this food.").font(.ui(size: 14))
                            .foregroundColor(.white.opacity(0.72)).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    }
                    ForEach(Array(nutrients.enumerated()), id: \.element.id) { i, n in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(n.name).font(.ui(size: 15, weight: .medium)).foregroundColor(.white).lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(NutrientRow.dec(n.current)) \(n.unit)").font(.mono(11)).foregroundColor(.white.opacity(0.7))
                                Text("\(Int((n.current / max(n.goal, 0.0001) * 100).rounded()))%")
                                    .font(.ui(size: 14, weight: .semibold)).foregroundColor(.white).monospacedDigit()
                                    .frame(minWidth: 46, alignment: .trailing)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.14))
                                    Capsule().fill(NutrientStatus(percent: n.share * 100).color)
                                        .frame(width: geo.size.width * min(n.share, 1))
                                }
                            }
                            .frame(height: 4)
                        }
                        .padding(.vertical, 10)
                        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1) } }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 16)
                .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                Text("Percent of your daily target from this meal alone.")
                    .font(.ui(size: 12)).foregroundColor(.white.opacity(0.6))
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 30)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func macro(_ name: String, _ grams: Double, unit: String = "g") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.ui(size: 12)).foregroundColor(.white.opacity(0.7))
            Text("\(NutrientRow.dec(grams)) \(unit)").font(.ui(size: 16, weight: .semibold)).foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Dot-matrix numerals

/// The Data wheel's position, for the dot numbers on its cards: each number comes apart into drifting points as its
/// card leaves the centre and gathers as it arrives. The wheel writes `position` every frame; only the numbers read
/// it, so a swipe redraws just their dots, not the cards around them. Pure position, no timers: it follows the finger
/// exactly at any swipe speed, and scrubbing back reverses it.
@MainActor @Observable final class DotWheel {
    static let shared = DotWheel()
    var position: Double = 0
    var count = 0
}

extension EnvironmentValues {
    /// The card's place on the Data wheel, for its dot number (nil off the wheel: the number stays whole).
    @Entry var dotWheelSlot: Int? = nil
}

/// Numbers drawn in a 5 × 7 dot font, in Paper. `pitch` is the distance between dot centres. On the Data wheel the
/// dots come apart into drifting points as the card moves off centre (see `DotWheel`).
struct DotMatrixText: View {
    let text: String
    var pitch: CGFloat = 4
    /// Set to scatter it by hand (0 whole … 1 apart) instead of following the Data wheel: `GatheringDots`.
    var scatterOverride: CGFloat? = nil
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1
    @Environment(\.dotWheelSlot) private var slot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let glyphs: [Character: [String]] = [
        "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
        "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"],
        "3": ["11111", "00010", "00100", "00010", "00001", "10001", "01110"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
        "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
        "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"],
        "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
        "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
        ".": ["0", "0", "0", "0", "0", "0", "1"],
        ",": ["0", "0", "0", "0", "0", "1", "1"],
        "-": ["000", "000", "000", "111", "000", "000", "000"],
        "°": ["111", "101", "111", "000", "000", "000", "000"],
        "—": ["000", "000", "000", "111", "000", "000", "000"],
        " ": ["00", "00", "00", "00", "00", "00", "00"],
    ]

    fileprivate static func glyphs(for text: String) -> [[String]] { text.map { glyphs[$0] ?? glyphs[" "]! } }

    /// -1 ... 1: 0 whole, towards ±1 come apart; the sign is the side the card is moving to (points trail behind it).
    private var scatter: CGFloat {
        if let scatterOverride { return scatterOverride }
        guard let slot else { return 0 }
        let wheel = DotWheel.shared
        let n = Double(wheel.count)
        guard n > 0 else { return 0 }
        var rel = (Double(slot) - wheel.position).truncatingRemainder(dividingBy: n)
        if rel >= n / 2 { rel -= n }
        if rel < -n / 2 { rel += n }
        // Spread over most of the swipe between cards, so it's slow enough to watch: the leaving number is well
        // apart by the wheel's switch halfway (the line under the wheel and the haptic change there) and the arriving
        // one gathers from there, eased so it starts and lands softly rather than snapping at the ends.
        let x = min(1, abs(rel) / 0.85)
        let eased = x * x * (3 - 2 * x)
        return CGFloat(rel < 0 ? -eased : eased)
    }

    /// Room around the number for the points to drift into, in pitches.
    fileprivate static let spread: CGFloat = 12

    var body: some View {
        let p = pitch * min(scale, 1.6)
        let glyphs = Self.glyphs(for: text)
        let columns = glyphs.reduce(0) { $0 + ($1.first?.count ?? 0) } + max(0, glyphs.count - 1)
        let m = Self.spread * p
        let amount = reduceMotion ? 0 : min(1, abs(scatter))
        let side: CGFloat = scatter < 0 ? 1 : -1
        DotCanvas(text: text, pitch: p, amount: amount, side: amount == 0 ? 0 : side).equatable()
        .frame(width: CGFloat(columns) * p + 2 * m, height: 7 * p + 2 * m)
        .padding(-m)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(text)
    }
}

/// The dots themselves. Drawn again only when what it shows changes: on the Data wheel, the numbers on the cards that
/// aren't turning stay as they are instead of being redrawn on every frame.
private struct DotCanvas: View, Equatable {
    let text: String
    let pitch: CGFloat
    let amount: CGFloat
    let side: CGFloat

    var body: some View {
        let glyphs = DotMatrixText.glyphs(for: text)
        let p = pitch
        let m = DotMatrixText.spread * p
        Canvas { ctx, _ in
            ctx.translateBy(x: m, y: m)
            var x: CGFloat = 0
            let r = p * 0.36
            var k = 0
            for g in glyphs {
                let width = g.first?.count ?? 0
                for (row, bits) in g.enumerated() {
                    for (col, bit) in bits.enumerated() where bit == "1" {
                        let c = CGPoint(x: x + CGFloat(col) * p + p / 2, y: CGFloat(row) * p + p / 2)
                        k += 1
                        if amount < 0.001 {
                            ctx.fill(Circle().path(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                     with: .color(.ncPrimary))
                        } else {
                            Self.drawScattered(ctx: ctx, at: c, radius: r, pitch: p, seed: k, amount: amount, side: side)
                        }
                    }
                }
                x += CGFloat(width + 1) * p
            }
        }
    }

    /// One dot, come apart: six smaller points leaving it on their own paths, each easing out and fading. Every
    /// path is fixed by the dot's index, so the same amount always draws the same frame (scrubbing back reverses it).
    private static func drawScattered(ctx: GraphicsContext, at c: CGPoint, radius r: CGFloat, pitch p: CGFloat,
                                      seed: Int, amount: CGFloat, side: CGFloat) {
        for j in 0..<6 {
            let n = seed &* 7 &+ j &* 131
            let angle = hash(n) * 2 * .pi
            let reach = (2.5 + hash(n &+ 17) * 6) * p
            // Each point starts at its own moment, so the dot doesn't burst all at once.
            let delay = hash(n &+ 29) * 0.35
            let t = max(0, min(1, (amount - delay) / (1 - delay)))
            // Eased at both ends: a point leaves its dot from a standstill and lands on it the same way. (Easing only
            // the far end made every point stop dead as it landed, each at its own moment, which read as a shiver.)
            let e = t * t * (3 - 2 * t)
            let dx = cos(angle) * reach * e + side * 3.5 * p * e * hash(n &+ 41)
            let dy = sin(angle) * reach * e * 0.7 - p * 1.2 * e  // a little lift, like dust
            // They stay bright for most of the way and fade only near the end.
            let alpha = Double(max(0, 1 - pow(amount, 2) * (0.8 + 0.4 * hash(n &+ 53))))
            let pr = r * (j == 0 ? 1 - 0.4 * e : 0.66 - 0.22 * e - 0.06 * CGFloat(j % 3))
            let pt = CGPoint(x: c.x + dx, y: c.y + dy)
            ctx.fill(Circle().path(in: CGRect(x: pt.x - pr, y: pt.y - pr, width: pr * 2, height: pr * 2)),
                     with: .color(Color.ncPrimary.opacity(alpha)))
        }
    }

    /// A fixed pseudo-random number in 0 ..< 1 for `n`.
    private static func hash(_ n: Int) -> CGFloat {
        var x = UInt64(bitPattern: Int64(n)) &+ 0x9E3779B97F4A7C15
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        x ^= x >> 31
        return CGFloat(x % 10_000) / 10_000
    }
}

/// A dot number that gathers from scattered points when it first appears (the Data cards' come-apart, played in
/// reverse), then stays whole as its value changes. Still under Reduce Motion.
struct GatheringDots: View {
    let text: String
    var pitch: CGFloat = 4
    var delay: Double = 0.1
    @State private var apart: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DotScatterFrame(text: text, pitch: pitch, apart: reduceMotion ? 0 : apart)
            .onAppear {
                withAnimation(.easeOut(duration: 0.85).delay(delay)) { apart = 0 }
            }
    }
}

/// Interpolates the scatter frame by frame while it animates.
private struct DotScatterFrame: View, Animatable {
    let text: String
    let pitch: CGFloat
    var apart: CGFloat
    var animatableData: CGFloat {
        get { apart }
        set { apart = newValue }
    }

    var body: some View {
        DotMatrixText(text: text, pitch: pitch, scatterOverride: apart)
    }
}

// MARK: - Sheets

/// Sets one stat on the line slider.
private struct StatEditor: View {
    let title: String
    let unit: String
    let range: ClosedRange<Int>
    let step: Int
    let major: Int
    @State var value: Double
    let onSave: (Double) -> Void
    @Environment(\.dismiss) private var dismiss

    init(title: String, unit: String, range: ClosedRange<Int>, step: Int, major: Int, value: Double,
         onSave: @escaping (Double) -> Void) {
        self.title = title; self.unit = unit; self.range = range; self.step = step; self.major = major
        _value = State(initialValue: min(max(value, Double(range.lowerBound)), Double(range.upperBound)))
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                DotMatrixText(text: "\(Int(value))", pitch: 5)
                Text(unit).font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase).foregroundColor(Mono.label)
            }
            .frame(maxWidth: .infinity)
            LineRuler(amount: $value, range: range, step: step, major: major, spokenUnit: unit) { "\($0)" }
                .padding(.horizontal, -20)
            Button("Save") { onSave(value); dismiss() }.buttonStyle(.bentoPrimary)
        }
        .padding(20)
        .presentationDetents([.height(360)])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }
}

/// Weight over time as a Liquid Glass chart. A smooth line through every logged weight with a soft fill, the goal as
/// a dashed line, and a range switch. Touch and drag across it: a white dot glides from log to log and a glass
/// tooltip shows that day's weight and the change since the start of the range. Above it, the numbers that matter
/// (now, change over the range, weekly pace, left to goal); below it, logging today's weight.
private struct WeightTrendSheet: View {
    struct Log: Identifiable, Equatable {
        let id: UUID
        let date: Date
        let kg: Double
    }

    enum Span: String, CaseIterable, Identifiable {
        case month = "1M", quarter = "3M", half = "6M", year = "1Y", all = "All"
        var id: Self { self }
        var days: Int? {
            switch self {
            case .month: 30
            case .quarter: 91
            case .half: 182
            case .year: 365
            case .all: nil
            }
        }
    }

    let current: Double
    let goal: Double
    let allLogs: [Log]
    let onLog: (Double) -> Void
    @State private var span: Span = .quarter
    @State private var selected: Log?
    /// The slider works in half kilos.
    @State private var halves: Double
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(current: Double, goal: Double, logs: [BiomarkerReading], onLog: @escaping (Double) -> Void) {
        // Everything in this sheet is in the person's own unit (`kg` below holds pounds for someone using them);
        // only what's logged goes back to kilos.
        self.current = Units.weight(current)
        self.goal = Units.weight(goal)
        self.onLog = { onLog(Units.kg(fromShown: $0)) }
        // One point per day (the day's last reading), oldest first.
        var byDay: [Date: BiomarkerReading] = [:]
        for r in logs { byDay[Calendar.current.startOfDay(for: r.date)] = r }
        allLogs = byDay.values.sorted { $0.date < $1.date }.map { Log(id: $0.id, date: $0.date, kg: Units.weight($0.value)) }
        // Start the slider at the latest weigh-in, else the profile's weight.
        let start = allLogs.last?.kg ?? Units.weight(current)
        _halves = State(initialValue: min(max((start * 2).rounded(), Double(Self.halfRange.lowerBound)), Double(Self.halfRange.upperBound)))
    }

    private static var halfRange: ClosedRange<Int> { Units.isImperial ? 132...1100 : 60...500 }

    private var logs: [Log] {
        guard let days = span.days, let start = Calendar.current.date(byAdding: .day, value: -days, to: .now) else { return allLogs }
        return allLogs.filter { $0.date >= start }
    }

    private var yDomain: ClosedRange<Double> {
        let values = logs.map(\.kg) + (goal > 0 ? [goal] : [])
        let lo = (values.min() ?? current) - 1, hi = (values.max() ?? current) + 1
        return lo...max(hi, lo + 2)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Weight").font(.ui(size: 22, weight: .bold)).foregroundColor(.white)
                    .padding(.top, 14)
                    .accessibilityAddTraits(.isHeader)
                summary
                chartCard
                logCard
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    // MARK: Summary

    private var summary: some View {
        let first = logs.first?.kg, last = logs.last?.kg ?? current
        let change = first.map { last - $0 }
        let weeks = logs.count > 1 ? max(1, (logs.last!.date.timeIntervalSince(logs.first!.date)) / (7 * 86_400)) : 0
        let pace = change.map { weeks > 0 ? $0 / weeks : 0 }
        let left = goal > 0 ? last - goal : nil
        return HStack(spacing: 10) {
            stat("Now", String(format: "%.1f", last), Units.weightUnit)
            stat("Change", change.map { signed($0) } ?? "—", Units.weightUnit, color: change.map(changeColor))
            stat("Per week", pace.map { signed($0) } ?? "—", Units.weightUnit)
            stat("To goal", left.map { abs($0) < 0.1 ? "0" : String(format: "%.1f", abs($0)) } ?? "—", Units.weightUnit)
        }
    }

    private func stat(_ label: String, _ value: String, _ unit: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.mono(11, .semibold)).tracking(0.5).textCase(.uppercase).foregroundColor(.white.opacity(0.72))
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value).font(.display(18)).foregroundColor(color ?? .white).lineLimit(1).minimumScaleFactor(0.6)
                Text(unit).font(.mono(11)).foregroundColor(.white.opacity(0.72))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Moving towards the goal is good news whichever way the goal lies.
    private func changeColor(_ delta: Double) -> Color {
        guard abs(delta) >= 0.05, goal > 0, let start = logs.first?.kg else { return .white }
        return (goal < start) == (delta < 0) ? .ncMoss : .ncEmber
    }

    private func signed(_ v: Double) -> String { abs(v) < 0.05 ? "0.0" : String(format: "%+.1f", v) }

    // MARK: Chart

    private var chartCard: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            // Range switch.
            HStack(spacing: 4) {
                ForEach(Span.allCases) { s in
                    let on = span == s
                    Button {
                        Haptics.selection()
                        withAnimation(reduceMotion ? nil : Motion.small) { span = s; selected = nil }
                    } label: {
                        Text(s.rawValue).font(.mono(11, .semibold))
                            .foregroundColor(on ? Mono.onWhite : .white)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background { if on { Capsule().fill(Color.white) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .liquidGlassPanel(in: Capsule())

            if logs.count < 2 {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "chart.xyaxis.line").font(.ui(size: 22)).foregroundColor(.white.opacity(0.8))
                    Text(logs.isEmpty ? "No weights logged in this range yet." : "One weight logged in this range.")
                        .font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                    Text("Log your weight a few times and your trend appears here. Weights from Apple Health show here too.")
                        .font(.ui(size: 13)).foregroundColor(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
            } else {
                chart.frame(height: 240)
                Text(selected == nil ? "Touch and drag along the line to see each weigh-in."
                                     : "Release to clear.")
                    .font(.ui(size: 12)).foregroundColor(.white.opacity(0.6))
            }
        }
        .padding(16)
        .glassSheen(in: shape, strength: 0.8)
        .liquidGlassPanel(in: shape)
    }

    private var chart: some View {
        let first = logs.first?.kg ?? current
        return Chart {
            ForEach(logs) { log in
                AreaMark(x: .value("Date", log.date), yStart: .value("Base", yDomain.lowerBound), yEnd: .value("Weight", log.kg))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Date", log.date), y: .value("Weight", log.kg))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.white)
                PointMark(x: .value("Date", log.date), y: .value("Weight", log.kg))
                    .symbolSize(selected == log ? 0 : 18)
                    .foregroundStyle(Color.white.opacity(0.8))
                    .accessibilityLabel(log.date.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue("\(String(format: "%.1f", log.kg)) \(Units.spokenWeight)")
            }
            if goal > 0, yDomain.contains(goal) {
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.ncMoss.opacity(0.9))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal \(NutrientRow.dec(goal))").font(.mono(11, .semibold)).foregroundColor(.ncMoss)
                    }
            }
            if let selected {
                RuleMark(x: .value("Selected", selected.date))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(Color.white.opacity(0.5))
                PointMark(x: .value("Selected", selected.date), y: .value("Weight", selected.kg))
                    .symbol {
                        ZStack {
                            Circle().fill(Color.white.opacity(0.18)).frame(width: 30, height: 30)
                            Circle().fill(Color.white).frame(width: 14, height: 14)
                                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                        }
                    }
                    .annotation(position: .top, spacing: 10, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        tooltip(selected, first: first)
                    }
            }
        }
        .chartYScale(domain: yDomain)
        .chartXScale(range: .plotDimension(startPadding: 6, endPadding: 8))
        .chartXAxis {
            ChartDates.axis(from: logs.first?.date ?? .now, to: logs.last?.date ?? .now,
                            count: typeSize.isAccessibilitySize ? 2 : 4)
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel().foregroundStyle(Color.white.opacity(0.7)).font(.mono(11))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(Color.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard let plot = proxy.plotFrame else { return }
                            let x = value.location.x - geo[plot].origin.x
                            guard let date: Date = proxy.value(atX: x) else { return }
                            // Snap to the nearest log, so the dot always sits on a real weigh-in.
                            let nearest = logs.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                            if nearest != selected {
                                Haptics.selection()
                                withAnimation(reduceMotion ? nil : Motion.small) { selected = nearest }
                            }
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : Motion.small) { selected = nil }
                        })
            }
        }
        .accessibilityLabel("Weight chart")
    }

    private func tooltip(_ log: Log, first: Double) -> some View {
        let delta = log.kg - first
        return VStack(alignment: .leading, spacing: 2) {
            Text(log.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.mono(11, .semibold)).textCase(.uppercase).foregroundColor(.white.opacity(0.75))
            Text("\(String(format: "%.1f", log.kg)) \(Units.weightUnit)").font(.display(17)).foregroundColor(.white)
            Text("\(signed(delta)) \(Units.weightUnit) since start").font(.ui(size: 11, weight: .semibold))
                .foregroundColor(changeColor(delta))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glass(.tinted, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fixedSize()
    }

    // MARK: Log

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log today").font(.bentoLabel).foregroundColor(.white.opacity(0.72))
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                DotMatrixText(text: String(format: "%.1f", halves / 2), pitch: 5)
                Text(Units.weightUnit).font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase).foregroundColor(.white.opacity(0.72))
            }
            .frame(maxWidth: .infinity)
            LineRuler(amount: $halves, range: Self.halfRange, step: 1, major: 10, spokenUnit: "half \(Units.spokenWeight)") {
                "\($0 / 2)"
            }
            .padding(.horizontal, -16)
            Button("Log \(String(format: "%.1f", halves / 2)) \(Units.weightUnit)") { onLog(halves / 2); dismiss() }
                .buttonStyle(.bentoPrimary)
        }
        .padding(16)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

/// Sex and activity, with the daily energy they work out to.
private struct PlanEditor: View {
    @State var sex: String
    @State var activity: String
    @State var diet: String
    let activities: [(String, String)]
    let profile: UserProfile
    let onSave: (String, String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    /// The profile as it would be with these choices (never saved itself).
    private var preview: UserProfile {
        let p = UserProfile()
        p.sex = sex; p.activityLevel = activity; p.dietType = diet
        p.age = profile.age; p.weightKg = profile.weightKg; p.goalWeightKg = profile.goalWeightKg; p.heightCm = profile.heightCm
        p.pregnancyStatus = profile.pregnancyStatus
        return p
    }

    private func why(_ p: UserProfile) -> String {
        let change = Int(p.calorieAdjustment.rounded())
        if change < 0 { return String(localized: "\((-change).formatted()) under what keeps your weight steady, to reach your goal gently.") }
        if change > 0 { return String(localized: "\(change.formatted()) over what keeps your weight steady, to reach your goal gently.") }
        return String(localized: "What keeps your weight steady.")
    }

    private func chips(_ options: [(String, String)], _ selection: Binding<String>) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(options, id: \.0) { key, label in
                let on = selection.wrappedValue == key
                Button {
                    Haptics.selection()
                    withAnimation(Motion.small) { selection.wrappedValue = key }
                } label: {
                    Text(LocalizedStringKey(label)).font(.ui(size: 14, weight: .semibold))
                        .foregroundColor(on ? Mono.onWhite : Mono.text)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background {
                            Capsule().fill(on ? Mono.text : Color.white.opacity(0.08))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0 : 0.16), lineWidth: 1))
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    var body: some View {
        let p = preview, macros = p.macroTargets
        return VStack(alignment: .leading, spacing: 16) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Edit plan").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                    BentoSegmented(options: [("Male", "Male"), ("Female", "Female")], selection: $sex)
                    Text("Activity").font(.bentoLabel).foregroundColor(Mono.label)
                    chips(activities, $activity)
                    Text("Diet").font(.bentoLabel).foregroundColor(Mono.label)
                    chips(DietStep.diets.map { ($0, $0) }, $diet)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text("Daily energy").font(.bentoLabel).foregroundColor(Mono.label)
                    Spacer()
                    DotMatrixText(text: Int(p.dailyCalorieGoal).formatted(), pitch: 4)
                    Text("kcal").font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase).foregroundColor(Mono.label)
                }
                Text("Protein \(Int(macros.protein.rounded())) g · Carbs \(Int(macros.carbs.rounded())) g · Fat \(Int(macros.fat.rounded())) g")
                    .font(.ui(size: 14, weight: .medium)).foregroundColor(Mono.text)
                    .accessibilityIdentifier("planMacros")
                Text(why(p)).font(.ui(size: 13)).foregroundColor(Mono.label).fixedSize(horizontal: false, vertical: true)
            }
            Button("Save") { onSave(sex, activity, diet); dismiss() }.buttonStyle(.bentoPrimary)
        }
        .padding(20)
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }
}

#if DEBUG
#Preview("Profile") {
    ProfileView()
        .modelContainer(VitalisPreviewData.container)
        .preferredColorScheme(.dark)
}
#endif
