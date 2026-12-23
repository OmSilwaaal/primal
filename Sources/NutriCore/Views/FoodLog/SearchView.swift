import SwiftUI
import SwiftData

/// Add food, laid out like Ask Avalon: the page behind goes out of focus, what you've eaten lately drifts through the
/// middle (tap one to log it again), and the search box sits near the bottom over the voice button, with writing out a
/// whole meal on one side and the camera on the other. Writing a meal happens in the same box: each food appears above
/// it as it's typed. Logging a food leaves the page up for the next one; Close, or a
/// swipe down or to the right, goes back. The camera button turns to Scan behind the blur, then clears it.
struct SearchView: View {
    var onClose: () -> Void = {}
    /// Turns the app to the Scan page, underneath this one.
    var onCamera: () -> Void = {}
    /// Opened from Home's microphone: start listening straight away.
    var startsListening = false
    /// Opened to write out a meal: the keyboard comes up straight away.
    var startsWriting = false
    /// Logging for a day gone by; nil for now.
    var day: Date?

    @ObservedObject private var shelf = FoodShelf.shared
    @State private var showMyFoods = false
    @Environment(\.modelContext) private var modelContext
    @StateObject private var usdaService = USDAService.shared
    @StateObject private var dictation = SpeechDictation()
    /// The most recent meals, for "Your foods": what you've logged comes first.
    /// Newest first, so finding your foods needn't sort the whole log on every redraw.
    @Query(sort: \MealEntry.date, order: .reverse) private var history: [MealEntry]
    /// The query once typing has paused long enough for its search to have begun, so "No foods match" never shows
    /// in the moment before.
    @State private var settledQuery = ""
    @State private var showAllBrands = false
    /// The box holds a whole meal rather than a search.
    @State private var writing = false
    @State private var meal = TypedMeal()
    @State private var reviewing = false
    @State private var when = Date.now
    /// What was typed before the microphone was turned on, so speaking adds to a meal.
    @State private var beforeSpeaking = ""

    /// 0 = the page as it was, 1 = Add food.
    @State private var focus = 0.0
    @State private var closing = false
    /// The results are scrolled away from their top: a swipe down scrolls them back first.
    @State private var scrolled = false
    @State private var dragStartedScrolled = false
    @State private var lastDrag = Date.distantPast
    @GestureState private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(onClose: @escaping () -> Void = {}, onCamera: @escaping () -> Void = {}, startsListening: Bool = false,
         startsWriting: Bool = false, day: Date? = nil) {
        self.day = day
        _when = State(initialValue: Self.time(on: day))
        self.onClose = onClose
        self.onCamera = onCamera
        self.startsListening = startsListening
        self.startsWriting = startsWriting
        _writing = State(initialValue: startsWriting)
        var recent = FetchDescriptor<MealEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        recent.fetchLimit = 600
        _history = Query(recent)
    }

    /// Now; or on a past day, at this time of that day.
    private static func time(on day: Date?) -> Date {
        guard let day else { return .now }
        let c = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return Calendar.current.date(bySettingHour: c.hour ?? 12, minute: c.minute ?? 0, second: 0, of: day) ?? day
    }
    /// Kept foods and the log, for reading a written meal.
    private var knownFoods: [FoodSearchResult] { shelf.first(FoodSearchResult.logged(from: history, limit: 200)) }

    @State private var query: String = ""
    @State private var selectedFood: FoodSearchResult? = nil
    @State private var servingSize: Double = 100.0
    @State private var unit: ServingUnit = .gram
    @State private var units: [ServingUnit] = ServingUnit.options([])
    @State private var portionsTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ZStack {
            GrowingBlur(amount: focus).ignoresSafeArea()
            Color.black.opacity(0.3 * focus).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { isSearchFocused = false }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                header
                middle
                controls
            }
            .modifier(AboveKeyboard())
            .opacity(focus * focus)
            .offset(y: reduceMotion ? 0 : 26 * (1 - focus))
            .accessibilityHidden(selectedFood != nil || reviewing)

            if let food = selectedFood {
                QuickLogSheet(title: quickLogTitle(food), foodName: food.description, per100g: .init(food),
                              servingSize: $servingSize, unit: $unit, units: units, secondaryTitle: "Cancel",
                              onLog: { log(food) },
                              onCancel: {
                                  portionsTask?.cancel()
                                  withAnimation(Motion.small) { selectedFood = nil }
                              })
            }
            if reviewing {
                PhotoMealSheet(meal: meal.result, typed: true, slot: MealSlot.name(for: when), onLog: logMeal,
                               onCancel: { withAnimation(Motion.small) { reviewing = false } })
            }
            // The app's own alerts are underneath this page.
            ToastOverlay().zIndex(60)
        }
        .simultaneousGesture(swipeAway, including: selectedFood == nil && !reviewing ? .all : .subviews)
        .onChange(of: dragging) { _, on in
            // Taken away mid-swipe (a call, a system gesture): come back into focus.
            if !on { DispatchQueue.main.async { if !closing, focus < 1 { withAnimation(Motion.page) { focus = 1 } } } }
        }
        .sheet(isPresented: $showMyFoods) { MyFoodsSheet { pick($0) } }
        .preferredColorScheme(.dark)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .onAppear { withAnimation(reduceMotion ? Motion.small : .smooth(duration: 0.6)) { focus = 1 } }
        .task {
            LocalUSDA.warmUp()
            guard startsListening || startsWriting else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if startsWriting { isSearchFocused = true } else { await dictation.start() }
        }
        // What's said becomes the search, live.
        .onChange(of: dictation.transcript) { _, said in
            guard !said.isEmpty else { return }
            // Several foods said at once are a meal.
            if !writing, TypedMeal.soundsLikeAMeal(said) { writing = true }
            query = beforeSpeaking.isEmpty ? said : beforeSpeaking + ", " + said
        }
        .onChange(of: isSearchFocused) { _, on in
            if on, dictation.isListening { dictation.stop() }
            // Put away with nothing written: back to searching.
            if !on, query.isEmpty { withAnimation(Motion.small) { writing = false } }
        }
        .onChange(of: query) { old, new in
            showAllBrands = false
            // Return finishes, rather than starting a new line.
            if new == old + "\n" {
                query = old
                if writing, !meal.foods.isEmpty { review() } else { isSearchFocused = false }
            }
        }
        // A beat after the last key, off the main thread: the first reading loads USDA's foods.
        .task(id: writing ? query : nil) {
            guard writing else { return }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let typed = query, logged = knownFoods
            let read = await Task.detached(priority: .userInitiated) {
                TypedMeal.read(typed, usda: LocalUSDA.shared, logged: logged)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(Motion.small) { meal = read }
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { settledQuery = query }
        }
        .onDisappear { dictation.stop() }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack {
            Button { Haptics.tap(); isSearchFocused = false; showMyFoods = true } label: { Image(systemName: "star") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("My foods")
            Spacer()
            if let day {
                Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                    .accessibilityLabel("Logging for \(day.formatted(date: .complete, time: .omitted))")
                Spacer()
            }
            Button { close() } label: { Image(systemName: "xmark") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Close")
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    /// What you've eaten lately, or what the search finds.
    private var middle: some View {
        ZStack(alignment: .top) {
            if query.isEmpty {
                RecentFoodsReel(foods: FoodSearchResult.logged(from: history, limit: 24),
                                paused: selectedFood != nil || reviewing || writing || closing) { pick($0) }
                    .padding(.horizontal, 28)
                    .padding(.top, 16)
                    .transition(reduceMotion ? .opacity : .outOfFocus)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) { if writing { written } else { results } }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -2 } action: { scrolled = $0 }
                }
                .scrollDismissesKeyboard(.immediately)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    }
                }
                .onDisappear { scrolled = false }
                .transition(reduceMotion ? .opacity : .outOfFocus)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Motion.page, value: query.isEmpty)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            if query.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(writing ? "Write your meal" : "Add food").font(.light(36)).foregroundColor(Mono.text)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)
                    Text(writing ? "Write it the way you'd say it, amounts and all."
                         : "Search, write out a whole meal, or take a photo.")
                        .font(.ui(size: 13)).foregroundColor(Mono.label)
                }
                .padding(.horizontal, 10)
                .transition(reduceMotion ? .opacity : .outOfFocus)
            }
            if let message = dictation.errorMessage {
                Text(message).font(.ui(size: 14)).foregroundColor(Mono.label)
                    .padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if writing, !query.isEmpty, !meal.foods.isEmpty {
                Button { Haptics.tap(); review() } label: {
                    Text(meal.foods.count == 1 ? "Review 1 food" : "Review \(meal.foods.count) foods").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bentoPrimary)
                .transition(.opacity)
            }
            searchField
            if !isSearchFocused {
                actionRow.transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .animation(Motion.page, value: query.isEmpty)
        .animation(Motion.small, value: isSearchFocused)
        .animation(Motion.small, value: dictation.errorMessage)
    }

    /// Writing out a meal, talking, and the camera.
    private var actionRow: some View {
        HStack(alignment: .center) {
            sideButton("text.alignleft", "Write a meal", spoken: "Write out a whole meal") { write() }
            Button {
                speak()
            } label: { VoiceOrb(phase: dictation.isListening ? .listening : .idle, level: dictation.level) }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(dictation.isListening ? "Stop listening" : "Talk to search")
            sideButton("camera", "Camera", spoken: "Open the camera") { openCamera() }
                .disabled(day != nil).opacity(day == nil ? 1 : 0.35)   // a photo is of now
        }
    }

    private func sideButton(_ icon: String, _ title: LocalizedStringKey, spoken: LocalizedStringKey,
                            action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .regular)).foregroundColor(Mono.text)
                    .frame(width: 52, height: 52)
                    .vitalisGlass(Circle(), interactive: true)
                Text(title).font(.ui(size: 12)).foregroundColor(Mono.label).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(spoken)
    }

    /// The way to several foods at once, when the search box holds more than one.
    private var writeRow: some View {
        Button {
            Haptics.tap()
            write()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "text.alignleft").font(.ui(size: 16, weight: .medium)).foregroundColor(Mono.text)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Log these together").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    Text("That looks like a whole meal").font(.ui(size: 13)).foregroundColor(Mono.label)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(14)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Brings up the keyboard in the box that's already here; what's typed is read as a meal from now on.
    private func write() {
        dictation.stop()
        if !writing { when = Self.time(on: day) }
        withAnimation(Motion.small) { writing = true }
        isSearchFocused = true
    }

    /// Starts or stops listening. While a meal is being written, what's said is added to it.
    private func speak() {
        beforeSpeaking = writing ? query.trimmingCharacters(in: CharacterSet(charactersIn: " ,\n")) : ""
        isSearchFocused = false
        dictation.toggle()
    }

    /// The foods read from what's been written so far.
    @ViewBuilder private var written: some View {
        if meal.foods.isEmpty && meal.unknown.isEmpty {
            Text("No foods in that yet.").font(.ui(size: 15)).foregroundColor(Mono.label)
        } else {
            TypedMealList(meal: meal)
            if !meal.foods.isEmpty {
                DatePicker(selection: $when, in: ...Date.now) {
                    Text("Eaten").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                }
                .tint(.vitalisLime)
            }
        }
    }

    /// The card with every food's amount to check, over this page.
    private func review() {
        isSearchFocused = false
        dictation.stop()
        withAnimation(Motion.small) { reviewing = true }
    }

    private func logMeal(_ entries: [MealEntry]) {
        for entry in entries {
            entry.date = when
            MealLogger.log(entry, in: modelContext)
        }
        ToastCenter.shared.show(entries.count == 1 ? "Logged \(entries[0].foodName)" : "Logged \(entries.count) foods", branded: true)
        withAnimation(Motion.small) { reviewing = false }
        clearSearch()
    }

    /// Over the portion card: where the food's numbers come from.
    private func quickLogTitle(_ food: FoodSearchResult) -> String {
        switch food.dataType {
        case FoodSearchResult.loggedDataType: food.loggedSource == SavedFood.ownSource ? String(localized: "Your own food") : String(localized: "From your log")
        case AvalonFoods.dataType: String(localized: "Avalon reference · approximate")
        default: food.brandOwner ?? String(localized: "Per serving")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            // Grows for a long meal; one line for a search.
            TextField("", text: $query, axis: .vertical)
                .lineLimit(1...4)
                .font(.ui(size: 17)).foregroundColor(Mono.text)
                .tint(Mono.text)
                .focused($isSearchFocused)
                .submitLabel(writing ? .done : .search)
                .autocorrectionDisabled()
                .placeholder(when: query.isEmpty) {
                    Text(dictation.isListening ? "Listening…" : writing ? "Two eggs, toast and a latte" : "Search foods").font(.ui(size: 17)).foregroundColor(Mono.label)
                }
                .frame(minHeight: 44)
                .accessibilityLabel(writing ? "What you ate" : "Search foods")
                .onChange(of: query) { _, newValue in if !writing { usdaService.search(newValue) } }
            if usdaService.isLoading && !dictation.isListening {
                ProgressView().tint(Mono.text).frame(width: 36)
            } else if !query.isEmpty && !dictation.isListening {
                Button { clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(.ui(size: 18)).foregroundColor(Mono.label)
                        .frame(width: 36, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            // With the keyboard up the round voice button is away, so its small one is here.
            if isSearchFocused {
                MicButton(listening: dictation.isListening, level: dictation.level) {
                    speak()
                }
                .transition(.opacity)
            } else {
                Image(systemName: "magnifyingglass").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.label)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 10)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture { isSearchFocused = true }
    }

    /// Your foods that match first; then plain foods; then brands, a few at a
    /// time. A search naming a brand puts its products first.
    @ViewBuilder private var results: some View {
        let yours = Array(shelf.first(FoodSearchResult.logged(from: history, matching: query, limit: 5), matching: query).prefix(5))
        if TypedMeal.soundsLikeAMeal(query) { writeRow }
        if !yours.isEmpty {
            section("Your foods", foods: yours, unit: "Last portion")
        }
        if let error = usdaService.errorMessage {
            Text(error).font(.bentoBody).foregroundColor(Mono.label)
        } else if !query.isEmpty && usdaService.results.isEmpty && usdaService.brands.isEmpty && yours.isEmpty
                    && !usdaService.isLoading && settledQuery == query {
            VStack(alignment: .leading, spacing: 6) {
                Text("No foods match \u{201C}\(query)\u{201D}.").font(.bentoBody).foregroundColor(Mono.text)
                Text("Try a simpler word, or scan the package's barcode.").font(.ui(size: 13)).foregroundColor(Mono.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if !query.isEmpty {
            if usdaService.brandsFirst { brandSection }
            if !usdaService.results.isEmpty {
                section("Foods", foods: usdaService.results, unit: "Per 100 g")
            }
            if !usdaService.brandsFirst { brandSection }
        }
    }

    @ViewBuilder private var brandSection: some View {
        let brands = usdaService.brands
        if !brands.isEmpty {
            let shown = showAllBrands ? brands : Array(brands.prefix(4))
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader("Brands", unit: "Per 100 g")
                rows(shown)
                if brands.count > shown.count {
                    Button {
                        Haptics.tap()
                        withAnimation(Motion.page) { showAllBrands = true }
                    } label: {
                        HStack {
                            Text("More brands (\(brands.count - shown.count))").font(.ui(size: 14, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.down").font(.ui(size: 12, weight: .semibold))
                        }
                        .foregroundColor(Mono.text)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                }
            }
            .transition(.opacity)
        }
    }

    private func section(_ title: LocalizedStringKey, foods: [FoodSearchResult], unit: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(title, unit: unit)
            rows(foods)
        }
        .transition(.opacity)
    }

    private func sectionHeader(_ title: LocalizedStringKey, unit: LocalizedStringKey) -> some View {
        HStack {
            Text(title).font(.bentoLabel).foregroundColor(Mono.label)
            Spacer()
            Text(unit).font(.ui(size: 12)).foregroundColor(Mono.label)
        }
        .padding(.bottom, 4)
    }

    private func rows(_ foods: [FoodSearchResult]) -> some View {
        ForEach(Array(foods.enumerated()), id: \.offset) { i, food in
            SearchResultRow(food: food) { pick(food) }
            .contextMenu {
                let kept = shelf.has(food.description)
                Button { Haptics.success(); shelf.toggle(food) } label: {
                    Label(kept ? "Remove from My foods" : "Add to My foods", systemImage: kept ? "star.slash" : "star")
                }
            }
            .overlay(alignment: .top) {
                if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
            }
        }
    }

    /// Opens a food's portion card. A swipe that ends on a food isn't a tap.
    private func pick(_ food: FoodSearchResult) {
        guard !closing, Date.now.timeIntervalSince(lastDrag) > 0.3 else { return }
        isSearchFocused = false
        dictation.stop()
        select(food)
        withAnimation(Motion.small) { selectedFood = food }
    }

    /// Opens the card on the label serving (packaged foods) or 100 g, then fetches the food's household units from
    /// USDA and, if the amount hasn't been touched yet, switches to a natural one ("1 medium" banana, "1 large" egg).
    private func select(_ food: FoodSearchResult) {
        portionsTask?.cancel()
        let label = food.loggedUnit ?? food.householdUnit
        servingSize = food.defaultServingGrams
        unit = label ?? .gram
        units = ServingUnit.options([label].compactMap { $0 })
        // Your own food opens on what you had last time; don't swap it for USDA's household unit.
        guard food.dataType != FoodSearchResult.loggedDataType else { return }
        guard food.hasUSDAPortions else { return }
        let opening = servingSize
        portionsTask = Task {
            let portions = await USDAService.portions(fdcId: food.fdcId)
            guard !Task.isCancelled, selectedFood?.fdcId == food.fdcId, !portions.isEmpty else { return }
            units = ServingUnit.options([label].compactMap { $0 } + portions)
            if unit.isGram, servingSize == opening, let natural = ServingUnit.preferred(in: portions) {
                withAnimation(Motion.page) {
                    unit = natural
                    servingSize = natural.grams
                }
            }
        }
    }

    private func log(_ food: FoodSearchResult) {
        let entry = MealEntry(from: food, servingSize: servingSize)
        entry.unit = unit
        entry.date = Self.time(on: day)
        MealLogger.log(entry, in: modelContext)
        ToastCenter.shared.show(QuickLogCard.loggedMessage(food.description, amount: entry.amountText), branded: true)
        // Still here for the next food; only Close or a swipe leaves.
        withAnimation(Motion.small) { selectedFood = nil }
        clearSearch()
    }

    private func clearSearch() {
        query = ""
        beforeSpeaking = ""
        meal = TypedMeal()
        when = Self.time(on: day)
        if !isSearchFocused { writing = false }
        usdaService.clearResults()
    }

    // MARK: - Leaving

    /// Turns to the camera underneath, gives it a moment to come up, then clears the blur to show it.
    private func openCamera() {
        guard !closing else { return }
        onCamera()
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            close()
        }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        dictation.stop()
        isSearchFocused = false
        withAnimation(reduceMotion ? Motion.small : .unblur, completionCriteria: .removed) { focus = 0 } completion: {
            clearSearch()
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { onClose() }
        }
    }

    /// The page comes back into focus under the finger, and the rest of the way when it's let go (as in Ask).
    private var swipeAway: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { value in
                guard !closing else { return }
                lastDrag = .now
                if focus == 1 { dragStartedScrolled = scrolled }
                guard !dragStartedScrolled else { return }
                let away = Self.away(value.translation)
                if away > 0, isSearchFocused { isSearchFocused = false }
                focus = 1 - min(0.85, away / 420)
            }
            .onEnded { value in
                lastDrag = .now
                guard !closing, !dragStartedScrolled else { return }
                if Self.away(value.translation) > 120 || (Self.away(value.translation) > 30 && Self.away(value.predictedEndTranslation) > 320) {
                    Haptics.selection()
                    close()
                } else {
                    withAnimation(Motion.page) { focus = 1 }
                }
            }
    }

    private static func away(_ t: CGSize) -> CGFloat { max(0, max(t.height, t.width) - 16) }
}

// MARK: - What you've eaten lately

/// Foods from the log, drifting by: they come into focus one by one, then every few seconds the bottom one blurs away
/// and another comes in at the top. Each is a button. Holds still while something's open over it, with Reduce Motion
/// or VoiceOver, and when there are no more foods than fit.
private struct RecentFoodsReel: View {
    let foods: [FoodSearchResult]
    let paused: Bool
    let onPick: (FoodSearchResult) -> Void
    /// Names, top first.
    @State private var shown: [String] = []
    /// The last one brought in: the next comes after it in the log.
    @State private var cursor: String?
    @State private var room = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private static let rowHeight: CGFloat = 68

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.self) { name in
                if let food = foods.first(where: { $0.description == name }) {
                    Button { onPick(food) } label: { row(food) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .transition(reduceMotion ? .opacity : .outOfFocus)
                }
            }
            if foods.isEmpty {
                Text("What you eat will show up here, ready to add again.")
                    .font(.light(22)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // From nothing up: without the minimum it's never shorter than the rows it already has, so the keyboard would push
        // the page (and Close) off the top instead of leaving room for fewer.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: Int.self) { min(6, max(1, Int($0.size.height / Self.rowHeight))) } action: { room = $0 }
        .task(id: room) { await fill() }
        .task(id: paused) { await drift() }
        // Just logged something new: it goes on top.
        .onChange(of: foods.first?.description) { _, newest in
            guard let newest, !shown.isEmpty, !shown.contains(newest) else { return }
            withAnimation(.smooth(duration: 0.8)) {
                shown.insert(newest, at: 0)
                shown = Array(shown.prefix(max(1, room)))
            }
        }
    }

    private func row(_ food: FoodSearchResult) -> some View {
        let kcal = Int((food.caloriesPer100g * food.defaultServingGrams / 100).rounded())
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(food.description.prefix(1).uppercased() + food.description.dropFirst())
                    .font(.light(23)).foregroundColor(Mono.text).lineLimit(1).minimumScaleFactor(0.75)
                Text("\((food.loggedUnit ?? .gram).describe(grams: food.defaultServingGrams)) · \(kcal.formatted()) kcal")
                    .font(.ui(size: 13)).foregroundColor(Mono.label).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "plus").font(.system(size: 15, weight: .light)).foregroundColor(Mono.label)
                .accessibilityHidden(true)
        }
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Adds it again")
        .accessibilityIdentifier("recentFood")
    }

    /// As many as there's room for, one after another; fewer once the keyboard takes some of it.
    private func fill() async {
        guard room > 0 else { return }
        if shown.count > room {
            withAnimation(.smooth(duration: 0.5)) { shown = Array(shown.prefix(room)) }
            return
        }
        if shown.isEmpty { try? await Task.sleep(for: .milliseconds(260)) }
        while shown.count < room, !Task.isCancelled {
            guard let next = foods.first(where: { !shown.contains($0.description) }) else { return }
            withAnimation(.smooth(duration: 0.8)) { shown.append(next.description) }
            cursor = next.description
            try? await Task.sleep(for: .milliseconds(130))
        }
    }

    private func drift() async {
        guard !paused, !reduceMotion, !voiceOver else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3.4))
            guard !Task.isCancelled, shown.count >= room, shown.count > 1, let next = following else { continue }
            withAnimation(.smooth(duration: 0.9)) { _ = shown.removeLast() }
            // The space it leaves is at the bottom, so nothing moves until the new one arrives on top.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, !shown.contains(next) else { continue }
            cursor = next
            withAnimation(.smooth(duration: 1.1)) { shown.insert(next, at: 0) }
        }
    }

    /// The next food in the log after the last one brought in that isn't on screen, going round.
    private var following: String? {
        let names = foods.map(\.description)
        let start = cursor.flatMap(names.firstIndex(of:)).map { $0 + 1 } ?? 0
        return (0..<names.count).lazy.map { names[(start + $0) % names.count] }.first { !shown.contains($0) }
    }
}

// MARK: - Search Result Row
/// Food name, brand (when there is one), kcal per 100 g.
private struct SearchResultRow: View {
    let food: FoodSearchResult
    let onTap: () -> Void

    private var isLogged: Bool { food.dataType == FoodSearchResult.loggedDataType }
    /// Your own foods show the portion you had; everything else is per 100 g.
    private var kcal: Double {
        isLogged ? food.caloriesPer100g * food.defaultServingGrams / 100 : food.caloriesPer100g
    }
    private var detail: String? {
        if isLogged { return (food.loggedUnit ?? .gram).describe(grams: food.defaultServingGrams) }
        if food.dataType == AvalonFoods.dataType { return String(localized: "Avalon reference") }
        return food.brandOwner?.capitalized
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(food.description.capitalized)
                        .font(.bentoBody).foregroundColor(Mono.text)
                        .multilineTextAlignment(.leading).lineLimit(2)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.ui(size: 12, weight: .medium)).foregroundColor(Mono.label).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Int(kcal.rounded()).formatted()).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                    Text("kcal").font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                .fixedSize()
            }
            .padding(.vertical, 11)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - View extension for placeholder
extension View {
    func placeholder<Content: View>(when shouldShow: Bool, @ViewBuilder placeholder: () -> Content) -> some View {
        ZStack(alignment: .leading) {
            if shouldShow { placeholder() }
            self
        }
    }
}

// MARK: - Microphone

/// Talk instead of type. Listening, it fills in and breathes with your voice; tap again to stop.
struct MicButton: View {
    let listening: Bool
    var level: Double = 0
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if listening {
                    Circle().fill(Mono.text.opacity(0.18))
                        .scaleEffect(1 + 0.45 * level)
                        .animation(.smooth(duration: 0.18), value: level)
                }
                Circle().fill(listening ? Mono.text : Color.clear)
                Image(systemName: listening ? "waveform" : "mic")
                    .font(.ui(size: 15, weight: .semibold))
                    .foregroundColor(listening ? Mono.onWhite : Mono.text)
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: listening)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: size, height: size)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.9))
        .animation(Motion.small, value: listening)
        .accessibilityLabel(listening ? "Stop listening" : "Talk to search")
    }
}
