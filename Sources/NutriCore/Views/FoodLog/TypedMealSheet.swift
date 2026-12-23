import SwiftUI
import SwiftData

/// Text to open `TypedMealSheet` with.
struct TypedMealText: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

/// Write out a whole meal, or say it: each food appears underneath as it's typed, with the amount understood and its
/// energy. Review opens the same card as a photo scan, where every amount can be changed before it's logged.
struct TypedMealSheet: View {
    var onLogged: () -> Void = {}
    @State private var text: String
    @State private var meal = TypedMeal()
    @State private var reviewing = false
    @State private var when = Date.now
    @StateObject private var dictation = SpeechDictation()
    /// What was typed before the microphone was turned on, so speaking adds to it.
    @State private var beforeSpeaking = ""
    @Query private var history: [MealEntry]
    @FocusState private var typing: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(text: String = "", onLogged: @escaping () -> Void = {}) {
        _text = State(initialValue: text)
        self.onLogged = onLogged
        var recent = FetchDescriptor<MealEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        recent.fetchLimit = 600
        _history = Query(recent)
    }

    var body: some View {
        ZStack {
            page
            if reviewing {
                PhotoMealSheet(meal: meal.result, typed: true, slot: MealSlot.name(for: when), onLog: log,
                               onCancel: { withAnimation(Motion.small) { reviewing = false } })
            }
        }
        .task(id: text) {
            // A beat after the last key, off the main thread: the first reading loads USDA's foods.
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let typed = text, logged = FoodSearchResult.logged(from: history, limit: 200)
            let read = await Task.detached(priority: .userInitiated) {
                TypedMeal.read(typed, usda: LocalUSDA.shared, logged: logged)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(Motion.small) { meal = read }
        }
        .task {
            guard text.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(380))
            typing = true
        }
        .onChange(of: dictation.transcript) { _, said in
            guard !said.isEmpty else { return }
            text = beforeSpeaking.isEmpty ? said : beforeSpeaking + ", " + said
        }
        .onDisappear { dictation.stop() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .environment(\.colorScheme, .dark)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Write your meal").font(.ui(size: 24, weight: .bold)).foregroundColor(Mono.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.bentoRound)
                    .accessibilityLabel("Close")
            }
            .padding(.top, 24)

            field

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = dictation.errorMessage {
                        Text(message).font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                    if meal.foods.isEmpty && meal.unknown.isEmpty { hint } else { TypedMealList(meal: meal); if !meal.foods.isEmpty { eaten } }
                }
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)

            if !meal.foods.isEmpty {
                VStack(spacing: 12) {
                    Button {
                        Haptics.tap()
                        typing = false
                        dictation.stop()
                        withAnimation(Motion.small) { reviewing = true }
                    } label: {
                        Text(meal.foods.count == 1 ? "Review 1 food" : "Review \(meal.foods.count) foods").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bentoPrimary)
                }
                .padding(.bottom, 14)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .accessibilityHidden(reviewing)
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("", text: $text, prompt: Text("Two scrambled eggs, a slice of sourdough with butter, and a latte").foregroundColor(Mono.label),
                      axis: .vertical)
                .font(.ui(size: 18)).foregroundColor(Mono.text)
                .lineLimit(2...6)
                .focused($typing)
                .autocorrectionDisabled(false)
                .padding(.vertical, 14)
                .accessibilityLabel("What you ate")
            MicButton(listening: dictation.isListening, level: dictation.level) {
                typing = false
                beforeSpeaking = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,\n"))
                dictation.toggle()
            }
            .padding(.bottom, 8)
        }
        .padding(.leading, 18).padding(.trailing, 8)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Write it the way you'd say it, amounts and all. Leave an amount out and Avalon uses a usual serving.")
                .font(.ui(size: 15)).foregroundColor(Mono.label)
                .fixedSize(horizontal: false, vertical: true)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No foods in that yet.").font(.ui(size: 15)).foregroundColor(Mono.text)
            }
        }
    }

    private var eaten: some View {
        DatePicker(selection: $when, in: ...Date.now) {
            Text("Eaten").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
        }
        .tint(.vitalisLime)
    }

    private func log(_ entries: [MealEntry]) {
        for entry in entries {
            entry.date = when
            MealLogger.log(entry, in: context)
        }
        ToastCenter.shared.show(entries.count == 1 ? "Logged \(entries[0].foodName)" : "Logged \(entries.count) foods", branded: true)
        onLogged()
        dismiss()
    }
}

/// What a typed meal was understood as: its energy, each food with its amount, and anything that couldn't be placed.
struct TypedMealList: View {
    let meal: TypedMeal

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Int(meal.kcal.rounded()).formatted()).font(.display(26)).foregroundColor(Mono.text)
                    .contentTransition(.numericText())
                Text("kcal").font(.ui(size: 15)).foregroundColor(Mono.label)
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 6)
            ForEach(meal.foods) { food in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.item.name).font(.ui(size: 16, weight: .medium)).foregroundColor(Mono.text).lineLimit(1)
                        Text(food.amount + (food.item.isUnsure ? " · check amount" : "")).font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                    Spacer(minLength: 8)
                    Text("\(Int(food.kcal.rounded())) kcal").font(.ui(size: 14, weight: .semibold)).monospacedDigit().foregroundColor(Mono.text)
                }
                .padding(.vertical, 9)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
            ForEach(meal.unknown, id: \.self) { phrase in
                HStack(spacing: 10) {
                    Image(systemName: "questionmark.circle").font(.ui(size: 15)).foregroundColor(.ncEmber)
                    Text("Couldn't place \u{201C}\(phrase)\u{201D}. Try a simpler name.").font(.ui(size: 14)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 9)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
