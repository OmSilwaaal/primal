import SwiftUI
import SwiftData

/// Settings → Recurring meals: meals that log themselves on chosen days at a chosen time. Add one from a food you've
/// logged, set the portion, days and time, and switch any off without deleting it.
struct RecurringMealsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var meals = RecurringMeals.load()
    @State private var editing: RecurringMeal?
    @State private var choosing = false

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 12) {
                        Button { dismiss() } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.bentoRound)
                            .accessibilityLabel("Back")
                        Text("Recurring meals").font(.bentoTitle).foregroundColor(Mono.text)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                    }

                    Text("They log themselves once a day, at their time, on the days you choose. Remove one from Home and it stays removed for that day.")
                        .font(.ui(size: 13)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)

                    if meals.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No recurring meals yet").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                            Text("Breakfast you have every weekday, a nightly shake: add it once and it's logged for you.")
                                .font(.bentoBody).foregroundColor(Mono.label)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .bentoTile(padding: 18, art: .sprig)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(meals.enumerated()), id: \.element.id) { i, meal in
                                row(meal)
                                    .overlay(alignment: .top) {
                                        if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                                    }
                            }
                        }
                        .bentoTile(padding: 16)
                    }

                    Button {
                        Haptics.tap()
                        choosing = true
                    } label: {
                        Label("Add a recurring meal", systemImage: "plus")
                    }
                    .buttonStyle(.bentoPrimary)
                }
                .padding(.horizontal, Bento.margin)
                .padding(.top, 8)
                .padding(.bottom, 100)
            }
            .glassLightFollowsScroll()
        }
        .navigationBarHidden(true)
        .sheet(isPresented: $choosing) {
            RecurringFoodPicker { food in
                choosing = false
                let unit = food.loggedUnit ?? .gram
                editing = RecurringMeal(from: food, grams: food.defaultServingGrams, unit: unit)
            }
        }
        .sheet(item: $editing) { meal in
            RecurringMealEditor(meal: meal, isNew: !meals.contains { $0.id == meal.id }) { saved in
                withAnimation(Motion.page) {
                    if let i = meals.firstIndex(where: { $0.id == saved.id }) { meals[i] = saved } else { meals.append(saved) }
                }
                RecurringMeals.save(meals)
                ToastCenter.shared.show(String(localized: "Saved — \(saved.shortName)"), branded: true)
            } onDelete: { id in
                withAnimation(Motion.page) { meals.removeAll { $0.id == id } }
                RecurringMeals.save(meals)
            }
        }
    }

    private func row(_ meal: RecurringMeal) -> some View {
        HStack(spacing: 12) {
            Button { editing = meal } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meal.shortName).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
                    Text("\(meal.amountText) · \(Int(meal.kcal.rounded())) kcal").font(.ui(size: 12)).foregroundColor(Mono.label)
                    Text(meal.scheduleText).font(.ui(size: 12, weight: .medium)).foregroundColor(Mono.label)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edits the portion, days and time")

            Toggle("", isOn: Binding(get: { meal.isOn }, set: { on in
                guard let i = meals.firstIndex(where: { $0.id == meal.id }) else { return }
                Haptics.selection()
                withAnimation(Motion.small) { meals[i].isOn = on }
                RecurringMeals.save(meals)
            }))
            .labelsHidden()
            .tint(.ncMoss)
            .accessibilityLabel("\(meal.shortName) on")
        }
        .padding(.vertical, 12)
        .opacity(meal.isOn ? 1 : 0.55)
    }
}

// MARK: - Picking the food

/// Foods you've logged, newest first, with a search field.
private struct RecurringFoodPicker: View {
    let onPick: (FoodSearchResult) -> Void
    @Query(sort: \MealEntry.date, order: .reverse) private var meals: [MealEntry]
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let foods = FoodSearchResult.logged(from: meals, matching: query, limit: 60)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Choose a food").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.bentoRound)
                    .accessibilityLabel("Close")
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(Mono.label).accessibilityHidden(true)
                TextField("", text: $query)
                    .placeholder(when: query.isEmpty) { Text("Search your foods").foregroundColor(Mono.label) }
                    .foregroundColor(Mono.text)
                    .autocorrectionDisabled()
            }
            .font(.ui(size: 16))
            .padding(.horizontal, 18).frame(minHeight: 50)
            .glass(.clear, in: Capsule())

            ScrollView(showsIndicators: false) {
                if foods.isEmpty {
                    Text(meals.isEmpty ? "Log a food first, then make it recurring here." : "None of your foods match.")
                        .font(.bentoBody).foregroundColor(Mono.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(foods.enumerated()), id: \.offset) { i, food in
                            Button { onPick(food) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(food.description.components(separatedBy: ",").first?.capitalized ?? food.description)
                                            .font(.bentoBody).foregroundColor(Mono.text).lineLimit(1)
                                        Text((food.loggedUnit ?? .gram).describe(grams: food.defaultServingGrams))
                                            .font(.ui(size: 12)).foregroundColor(Mono.label)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle").foregroundColor(Mono.text)
                                }
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .top) {
                                if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                            }
                        }
                    }
                    .bentoTile(padding: 14)
                }
            }
        }
        .padding(20)
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }
}

// MARK: - Editing

/// Portion, days and time for one recurring meal.
private struct RecurringMealEditor: View {
    @State var meal: RecurringMeal
    let isNew: Bool
    let onSave: (RecurringMeal) -> Void
    let onDelete: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss

    /// One step of the portion: one of the unit, or 10 g.
    private var step: Double { meal.unit.isGram ? 10 : meal.unit.grams / (meal.unit.grams >= 30 ? 2 : 1) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isNew ? "New recurring meal" : "Recurring meal").font(.bentoLabel).foregroundColor(Mono.label)
                        Text(meal.shortName).font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Close")
                }

                // Portion.
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meal.amountText).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                            .contentTransition(.numericText())
                        Text("\(Int(meal.kcal.rounded())) kcal").font(.ui(size: 13)).foregroundColor(Mono.label)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    Stepper("Portion", value: Binding(get: { meal.grams }, set: { g in
                        withAnimation(Motion.small) { meal.grams = max(step, g) }
                    }), in: step...(step * 40), step: step)
                    .labelsHidden()
                }
                .bentoTile(padding: 16)

                // Days.
                VStack(alignment: .leading, spacing: 10) {
                    Text("Days").font(.bentoLabel).foregroundColor(Mono.label)
                    HStack(spacing: 6) {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                            let on = meal.weekdays.isEmpty || meal.weekdays.contains(day)
                            Button {
                                Haptics.selection()
                                withAnimation(Motion.small) { toggle(day) }
                            } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                                    .font(.ui(size: 14, weight: .semibold))
                                    .foregroundColor(on ? Mono.onWhite : Mono.text)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(Circle().fill(on ? Mono.text : Color.white.opacity(0.08)).frame(width: 40, height: 40))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .bentoTile(padding: 16)

                // Time.
                HStack {
                    Text("Time").font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                    Spacer()
                    DatePicker("Time", selection: Binding(get: { meal.time(on: .now) }, set: { date in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                        meal.hour = c.hour ?? meal.hour
                        meal.minute = c.minute ?? meal.minute
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                }
                .bentoTile(padding: 16)

                Button(isNew ? "Add recurring meal" : "Save") {
                    Haptics.success()
                    onSave(meal)
                    dismiss()
                }
                .buttonStyle(.bentoPrimary)

                if !isNew {
                    Button("Delete", role: .destructive) {
                        Haptics.tap()
                        onDelete(meal.id)
                        dismiss()
                    }
                    .font(.ui(size: 15, weight: .semibold))
                    .foregroundColor(.ncEmber)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(20)
        }
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    /// Days start as "every day"; tapping one off leaves the other six.
    private func toggle(_ day: Int) {
        var days = meal.weekdays.isEmpty ? Set(1...7) : meal.weekdays
        if days.contains(day) { if days.count > 1 { days.remove(day) } } else { days.insert(day) }
        meal.weekdays = days.count == 7 ? [] : days
    }
}
