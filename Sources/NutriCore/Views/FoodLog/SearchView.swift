import SwiftUI
import SwiftData

/// Add food, a sheet over Home (swipe down or the close button): a glass capsule search field, then matching foods
/// in one bento tile (kcal per 100 g), then the quick-log sheet.
struct SearchView: View {
    var onClose: () -> Void = {}
    /// Opened from Home's microphone: start listening straight away.
    var startsListening = false

    @Environment(\.modelContext) private var modelContext
    @StateObject private var usdaService = USDAService.shared
    @StateObject private var dictation = SpeechDictation()
    /// The most recent meals, for "Your foods": what you've logged comes first.
    /// Newest first, so finding your foods needn't sort the whole log on every redraw.
    @Query(sort: \MealEntry.date, order: .reverse) private var history: [MealEntry]
    @State private var showAllBrands = false

    init(onClose: @escaping () -> Void = {}, startsListening: Bool = false) {
        self.onClose = onClose
        self.startsListening = startsListening
        var recent = FetchDescriptor<MealEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        recent.fetchLimit = 600
        _history = Query(recent)
    }

    @State private var query: String = ""
    @State private var selectedFood: FoodSearchResult? = nil
    @State private var servingSize: Double = 100.0
    @State private var unit: ServingUnit = .gram
    @State private var units: [ServingUnit] = ServingUnit.options([])
    @State private var portionsTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ZStack {
            AppBackdrop()

            VStack(alignment: .leading, spacing: Bento.gap) {
                HStack(alignment: .center) {
                    Text("Add food").font(.bentoTitle).foregroundColor(Mono.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Close")
                }
                .padding(.top, 16)

                searchField

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: Bento.gap) {
                        results
                    }
                    .padding(.bottom, 120)
                }
                .scrollDismissesKeyboard(.immediately)
                .glassLightFollowsScroll()
            }
            .padding(.horizontal, Bento.margin)

            if let food = selectedFood {
                QuickLogSheet(title: quickLogTitle(food), foodName: food.description, per100g: .init(food),
                              servingSize: $servingSize, unit: $unit, units: units, secondaryTitle: "Cancel",
                              onLog: { log(food) },
                              onCancel: {
                                  portionsTask?.cancel()
                                  withAnimation(Motion.small) { selectedFood = nil }
                              })
            }
        }
        // The keyboard comes up once the sheet has slid in: both moving at once (and the keyboard's first load)
        // made the sheet stutter on its way up.
        .task {
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            if startsListening { await dictation.start() } else { isSearchFocused = true }
        }
        // What's said becomes the search, live.
        .onChange(of: dictation.transcript) { _, said in
            guard !said.isEmpty else { return }
            query = said
        }
        .onChange(of: query) { _, _ in showAllBrands = false }
        .onDisappear { dictation.stop() }
    }

    /// Over the portion card: where the food's numbers come from.
    private func quickLogTitle(_ food: FoodSearchResult) -> String {
        switch food.dataType {
        case FoodSearchResult.loggedDataType: String(localized: "From your log")
        case AvalonFoods.dataType: String(localized: "Avalon reference · approximate")
        default: food.brandOwner ?? String(localized: "Per serving")
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.label)
                .accessibilityHidden(true)
            TextField("", text: $query)
                .font(.ui(size: 16)).foregroundColor(Mono.text)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .placeholder(when: query.isEmpty) {
                    Text(dictation.isListening ? "Listening…" : "Search foods").font(.ui(size: 16)).foregroundColor(Mono.label)
                }
                .accessibilityLabel("Search foods")
                .onChange(of: query) { _, newValue in usdaService.search(newValue) }
            if usdaService.isLoading && !dictation.isListening {
                ProgressView().tint(Mono.text)
            } else if !query.isEmpty && !dictation.isListening {
                Button { query = ""; usdaService.clearResults() } label: {
                    Image(systemName: "xmark.circle.fill").font(.ui(size: 18)).foregroundColor(Mono.label)
                        .frame(width: 36, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            MicButton(listening: dictation.isListening, level: dictation.level) {
                isSearchFocused = false
                dictation.toggle()
            }
        }
        .padding(.leading, 18).padding(.trailing, 8)
        .frame(minHeight: 52)
        .glass(.clear, in: Capsule())
    }

    /// Your foods that match (or, before typing, your recent ones) first; then plain foods; then brands, a few at a
    /// time. A search naming a brand puts its products first.
    @ViewBuilder private var results: some View {
        let yours = FoodSearchResult.logged(from: history, matching: query, limit: query.isEmpty ? 12 : 5)
        if let message = dictation.errorMessage {
            Text(message).font(.bentoBody).foregroundColor(Mono.label).bentoTile()
        }
        if !yours.isEmpty {
            section(query.isEmpty ? "Recent" : "Your foods", foods: yours, unit: "Last portion")
        }
        if let error = usdaService.errorMessage {
            Text(error).font(.bentoBody).foregroundColor(Mono.label)
                .bentoTile()
        } else if !query.isEmpty && usdaService.results.isEmpty && usdaService.brands.isEmpty && yours.isEmpty
                    && !usdaService.isLoading {
            VStack(alignment: .leading, spacing: 6) {
                Text("No foods match \u{201C}\(query)\u{201D}.").font(.bentoBody).foregroundColor(Mono.text)
                Text("Try a simpler word, or scan the package's barcode.").font(.ui(size: 13)).foregroundColor(Mono.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bentoTile()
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
            .bentoTile()
            .transition(.opacity)
        }
    }

    private func section(_ title: LocalizedStringKey, foods: [FoodSearchResult], unit: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(title, unit: unit)
            rows(foods)
        }
        .bentoTile()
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
            SearchResultRow(food: food) {
                isSearchFocused = false
                dictation.stop()
                select(food)
                withAnimation(Motion.small) { selectedFood = food }
            }
            .overlay(alignment: .top) {
                if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
            }
        }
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
        MealLogger.log(entry, in: modelContext)
        ToastCenter.shared.show(QuickLogCard.loggedMessage(food.description, amount: entry.amountText), branded: true)
        selectedFood = nil
        close()
    }

    private func close() {
        isSearchFocused = false
        query = ""
        usdaService.clearResults()
        onClose()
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
