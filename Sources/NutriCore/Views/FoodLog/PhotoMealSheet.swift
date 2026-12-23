import SwiftUI

/// What a photo scan found, food by food: each with its own serving control, opening on what the model saw
/// ("3 bananas", "2 egg yolks", "200 g" of steak), and the plate's total energy. A mixed dish's parts sit together
/// under its name ("Chicken burrito bowl"); each can be ticked off if the model got it wrong, and likely-but-unseen
/// extras (cooking oil, dressing) say so. "Add" logs each ticked food as its own meal entry. A meal someone typed out
/// (`TypedMeal`) is reviewed here too.
struct PhotoMealSheet: View {
    let meal: PhotoMeal.Result
    /// Typed rather than photographed: nothing to learn about portions from, and going back keeps the text.
    var typed = false
    /// The meal it's added to; now's when nil.
    var slot: String?
    let onLog: ([MealEntry]) -> Void
    let onCancel: () -> Void

    @State private var grams: [Double]
    @State private var units: [ServingUnit]
    @State private var included: [Bool]
    /// The grams below are off a kitchen scale: PortionLearning counts them as the truth.
    @State private var weighed = false
    /// A tap outside asks first: the scan is already counted, and can't be brought back.
    @State private var confirmsDiscard = false

    init(meal: PhotoMeal.Result, typed: Bool = false, slot: String? = nil, onLog: @escaping ([MealEntry]) -> Void, onCancel: @escaping () -> Void) {
        self.meal = meal
        self.typed = typed
        self.slot = slot
        self.onLog = onLog
        self.onCancel = onCancel
        _grams = State(initialValue: meal.parts.map { $0.item.grams.rounded() })
        _units = State(initialValue: meal.parts.map { $0.item.servingUnit ?? .gram })
        _included = State(initialValue: meal.parts.map { _ in true })
    }

    private func kcal(_ i: Int) -> Double { meal.parts[i].food.energyKcal * grams[i] / 100 }
    private var totalKcal: Double { meal.parts.indices.filter { included[$0] }.reduce(0) { $0 + kcal($1) } }
    private var includedCount: Int { included.filter { $0 }.count }

    /// Parts in display order: each dish's parts together, in the order the dishes first appear.
    private var order: [Int] {
        var dishes: [String] = []
        for p in meal.parts where !dishes.contains(p.item.dishName) { dishes.append(p.item.dishName) }
        return dishes.flatMap { d in meal.parts.indices.filter { meal.parts[$0].item.dishName == d } }
    }

    /// A dish's name above its parts, unless the whole photo is that one dish (already the headline).
    private func showsHeader(_ dish: String, after previous: String?) -> Bool {
        guard !dish.isEmpty, dish != previous else { return false }
        let dishes = Set(meal.parts.map(\.item.dishName))
        return !(dishes.count == 1 && dish == meal.mealName)
    }

    private var headline: String {
        if !meal.mealName.isEmpty { return meal.mealName }
        return meal.parts.count == 1 ? meal.parts[0].item.name.capitalized : "\(meal.parts.count) foods"
    }

    /// Say how much of it is real USDA data, so an estimate never passes for a measurement.
    private var title: String {
        let n = meal.parts.count
        if typed { return "Check the amounts" }
        return meal.matched == n ? "Detected · matched to USDA" : "Detected · \(meal.matched) of \(n) matched to USDA"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture { if typed { onCancel() } else { confirmsDiscard = true } }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Dismiss")
            card.padding(10)
        }
        .confirmationDialog("Discard this scan?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: onCancel)
            Button("Keep", role: .cancel) {}
        } message: {
            Text("These foods haven't been logged yet.")
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .zIndex(40)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(Color.white.opacity(0.3)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, -6)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label).lineLimit(1)
                    Text(headline)
                        .font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Int(totalKcal).formatted()).font(.bentoNumber(34)).tracking(Font.bentoTracking(34))
                        .foregroundColor(Mono.text)
                        .lineLimit(1).fixedSize()
                        .contentTransition(.numericText())
                    Text("kcal").font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                .accessibilityElement(children: .combine)
            }

            if let remembered = meal.rememberedMeal {
                Text(remembered.caseInsensitiveCompare(meal.mealName) == .orderedSame
                     ? "Started from your usual portions." : "Started from your usual portions of \(remembered).")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
            } else if abs(meal.portionFactor - 1) >= 0.03 {
                let percent = Int((abs(meal.portionFactor - 1) * 100).rounded())
                Text("Sized to your past logs: \(percent)% \(meal.portionFactor < 1 ? "smaller" : "larger") than the AI's estimate.")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if meal.photoKind == "screen_or_print" {
                Text("This looks like a photo of a screen or print, so amounts are a typical serving. Adjust them below.")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(order.enumerated()), id: \.element) { position, i in
                        let dish = meal.parts[i].item.dishName
                        let previous = position > 0 ? meal.parts[order[position - 1]].item.dishName : nil
                        if showsHeader(dish, after: previous) {
                            Text(dish.uppercased())
                                .font(.ui(size: 11, weight: .semibold)).tracking(1.2).foregroundColor(Mono.label)
                                .padding(.top, position > 0 ? 14 : 2).padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(i)
                            .overlay(alignment: .top) {
                                if position > 0 && dish == (previous ?? "") {
                                    Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                                }
                            }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 360)
            .fixedSize(horizontal: false, vertical: meal.parts.count <= 2)

            if !typed { Toggle(isOn: $weighed) {
                HStack(spacing: 8) {
                    Image(systemName: "scalemass").font(.ui(size: 14)).foregroundColor(Mono.label)
                    Text("I weighed these on a scale").font(.ui(size: 14)).foregroundColor(Mono.text)
                }
            }
            .tint(.white.opacity(0.85))
            .padding(.top, 2) }

            HStack(spacing: 10) {
                Button(typed ? "Edit text" : "Retake", action: onCancel).buttonStyle(.bentoSecondary)
                Button("Add to \(slot ?? MealSlot.name())") {
                    Haptics.success()
                    if typed { onLog(entries()); return }
                    // What was logged against what the AI estimated, so later scans start closer (PortionLearning).
                    let logged = meal.parts.indices.filter { included[$0] }.map { (meal.parts[$0].item, grams[$0]) }
                    if PhotoMeal.isServed(meal.photoKind) {
                    PortionLearning.record(logged, factorUsed: meal.portionFactor, weighed: weighed)
                    // And this meal's portions, for the next photo of it (MealMemory).
                    MealMemory.record(mealName: meal.mealName, logged: logged)
                    }
                    onLog(entries())
                }
                .buttonStyle(.bentoPrimary)
                .disabled(includedCount == 0)
                .opacity(includedCount == 0 ? 0.45 : 1)
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
        .glass(.thick, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func row(_ i: Int) -> some View {
        let part = meal.parts[i]
        let on = included[i]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                // Tick off anything the model got wrong; it isn't logged.
                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) { included[i].toggle() }
                } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.ui(size: 20)).foregroundColor(on ? Mono.text : Mono.label)
                        .frame(width: 28, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(on ? "Remove \(part.item.name)" : "Include \(part.item.name)")

                Text(part.item.name.capitalized).font(.bentoBody).foregroundColor(Mono.text).lineLimit(1)
                    .layoutPriority(1)
                if part.item.isInferred {
                    // Likely but not seen (oil, dressing): worth a glance before logging.
                    tag("Likely")
                } else if part.item.isUnsure {
                    tag("Check amount")
                } else if part.match == nil {
                    // No trustworthy USDA record: the model's own macros, and no vitamins or minerals.
                    tag("Estimate")
                }
                Spacer(minLength: 8)
                Text("\(Int(kcal(i).rounded())) kcal").font(.ui(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundColor(Mono.text)
                    .contentTransition(.numericText())
            }
            if part.item.isInferred {
                // Oil, butter, dressing: the photo can't show how much, so ask (one tap) instead of guessing.
                hiddenAmount(i).padding(.leading, 38)
            } else if on {
                if asksSize(i) { sizeChoices(i).padding(.leading, 38) }
                PortionControl(grams: $grams[i], unit: $units[i],
                               units: ServingUnit.options([part.item.servingUnit].compactMap { $0 }))
                    .padding(.leading, 38)
                    .transition(.opacity)
            }
        }
        .opacity(on || part.item.isInferred ? 1 : 0.5)
        .padding(.vertical, 8)
    }

    /// An unsure amount worth asking about: the AI said so, it's weighed not counted, and it's 100 kcal or more.
    private func asksSize(_ i: Int) -> Bool {
        let item = meal.parts[i].item
        return item.isUnsure && !item.isInferred && item.servingUnit == nil
            && meal.parts[i].food.energyKcal * item.grams / 100 >= 100
    }

    /// Smaller / As shown / Bigger for an unsure amount: one tap instead of guessing grams.
    private func sizeChoices(_ i: Int) -> some View {
        let estimate = meal.parts[i].item.grams.rounded()
        return choiceRow([("Smaller", (estimate * 0.67).rounded()), ("As shown", estimate), ("Bigger", (estimate * 1.5).rounded())],
                         current: grams[i]) { grams[i] = $0 }
            .accessibilityLabel("How big was the \(meal.parts[i].item.name.lowercased())")
    }

    private func choiceRow(_ choices: [(String, Double)], current: Double, pick: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(choices, id: \.0) { label, value in
                let selected = abs(current - value) < 0.5
                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) { pick(value) }
                } label: {
                    Text(label).font(.ui(size: 13, weight: .semibold))
                        .foregroundColor(selected ? .black : Mono.text)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(selected ? Color.white : Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// None / A little (the AI's estimate) / A lot (twice it), for a likely-but-unseen extra.
    private func hiddenAmount(_ i: Int) -> some View {
        let estimate = meal.parts[i].item.grams.rounded()
        let choices: [(String, Double)] = [("None", 0), ("A little", estimate), ("A lot", (estimate * 2).rounded())]
        return choiceRow(choices, current: included[i] ? grams[i] : 0) { value in
            included[i] = value > 0
            if value > 0 { grams[i] = value }
        }
        .accessibilityLabel("How much \(meal.parts[i].item.name.lowercased())")
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.ui(size: 11, weight: .semibold)).foregroundColor(Mono.label)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 7).frame(height: 20)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
    }

    private func entries() -> [MealEntry] {
        meal.parts.indices.filter { included[$0] }.map { i in
            let entry = MealEntry(from: meal.parts[i].food, servingSize: grams[i])
            entry.unit = units[i]
            if typed {
                // Named as it was typed; the record it came from stays for editing.
                entry.foodName = meal.parts[i].item.name
                return entry
            }
            // No USDA record behind it: say so, rather than pass the AI's own numbers off as USDA's.
            if meal.parts[i].match == nil { entry.source = "Photo estimate" }
            // The USDA record it matched, so editing it later can offer that food's sizes ("medium", "cup").
            if let match = meal.parts[i].match, match.hasUSDAPortions { entry.fdcId = match.fdcId }
            return entry
        }
    }
}
