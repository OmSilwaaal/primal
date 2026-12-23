import SwiftUI

/// Favourites and the person's own foods. Tap one to log it; make a new one from a label or a recipe.
struct MyFoodsSheet: View {
    let onPick: (FoodSearchResult) -> Void
    @ObservedObject private var shelf = FoodShelf.shared
    @State private var creating = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(creating ? "New food" : "My foods").font(.display(26)).foregroundColor(Mono.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { if creating { withAnimation(Motion.small) { creating = false } } else { dismiss() } } label: {
                        Image(systemName: creating ? "chevron.left" : "xmark")
                    }
                    .buttonStyle(.bentoRound)
                    .accessibilityLabel(creating ? "Back" : "Close my foods")
                }
                if creating {
                    NewFoodForm { food in shelf.add(food); pick(food) }
                } else {
                    Button { withAnimation(Motion.small) { creating = true } } label: {
                        Label("Create a food", systemImage: "plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bentoPrimary)
                    if shelf.foods.isEmpty {
                        Text("Touch and hold any food, in your meals or in search, to keep it here.")
                            .font(.light(20)).foregroundColor(Mono.label).fixedSize(horizontal: false, vertical: true)
                    }
                    list("Your own", shelf.own)
                    list("Favorites", shelf.favourites)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    private func pick(_ food: SavedFood) {
        dismiss()
        onPick(food.food)
    }

    @ViewBuilder private func list(_ title: LocalizedStringKey, _ foods: [SavedFood]) -> some View {
        if !foods.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.bentoLabel).foregroundColor(Mono.label).padding(.bottom, 4)
                ForEach(foods) { food in
                    HStack(spacing: 4) {
                        Button { pick(food) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(food.name.capitalized).font(.bentoBody).foregroundColor(Mono.text).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(food.unit.describe(grams: food.grams)).font(.ui(size: 12)).foregroundColor(Mono.label)
                                }
                                Spacer(minLength: 8)
                                Text("\(Int(food.kcal.rounded())) kcal").font(.ui(size: 14)).foregroundColor(Mono.label)
                            }
                            .frame(minHeight: 56).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.tap()
                            withAnimation(Motion.small) { shelf.remove(named: food.name) }
                        } label: {
                            Image(systemName: food.isOwn ? "trash" : "star.slash").font(.system(size: 15, weight: .light))
                                .foregroundColor(Mono.label).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(food.name)")
                    }
                }
            }
            .bentoTile()
        }
    }
}

/// A food as its label gives it: what one serving weighs and holds.
private struct NewFoodForm: View {
    let onSave: (SavedFood) -> Void
    @State private var name = ""
    @State private var grams = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var fiber = ""

    /// "12,5" and "12.5" both count.
    private func value(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
    private var problem: String? {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, let g = value(grams), g > 0, let k = value(kcal), k >= 0 else {
            return String(localized: "Name, serving size and calories are needed.")
        }
        if g > ServingUnit.maxGrams { return String(localized: "Use a serving under 3,000 g.") }
        let macros = [protein, carbs, fat, fiber]
        if macros.contains(where: { !$0.isEmpty && (value($0) ?? -1) < 0 }) { return String(localized: "Check the numbers.") }
        // Fat is the densest food there is, at 9 kcal a gram; and the parts can't outweigh the whole.
        if k > g * 9.1 { return String(localized: "That's more calories than \(Int(g)) g of food can hold.") }
        if (value(protein) ?? 0) + (value(carbs) ?? 0) + (value(fat) ?? 0) > g * 1.02 {
            return String(localized: "Protein, carbs and fat add up to more than the serving.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Name", $name, unit: "", numeric: false)
            Text("In one serving").font(.bentoLabel).foregroundColor(Mono.label)
            field("Serving size", $grams, unit: "g")
            field("Calories", $kcal, unit: "kcal")
            field("Protein", $protein, unit: "g")
            field("Carbs", $carbs, unit: "g")
            field("Fat", $fat, unit: "g")
            field("Fiber", $fiber, unit: "g")
            if let problem { Text(problem).font(.ui(size: 13)).foregroundColor(Mono.label).accessibilityIdentifier("newFoodProblem") }
            Button("Save food") {
                Haptics.success()
                onSave(SavedFood(name: name.trimmingCharacters(in: .whitespaces), servingGrams: value(grams) ?? 0, kcal: value(kcal) ?? 0,
                                 protein: value(protein) ?? 0, carbs: value(carbs) ?? 0, fat: value(fat) ?? 0, fiber: value(fiber) ?? 0))
            }
            .buttonStyle(.bentoPrimary)
            .disabled(problem != nil).opacity(problem == nil ? 1 : 0.45)
        }
    }

    private func field(_ title: LocalizedStringKey, _ text: Binding<String>, unit: String, numeric: Bool = true) -> some View {
        HStack {
            Text(title).foregroundColor(Mono.label)
            TextField("", text: text).multilineTextAlignment(.trailing).foregroundColor(Mono.text)
                .keyboardType(numeric ? .decimalPad : .default)
                .accessibilityLabel(Text(title))
            if !unit.isEmpty { Text(unit).foregroundColor(Mono.label) }
        }
        .font(.ui(size: 16))
        .padding(.horizontal, 18).frame(minHeight: 50)
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
    }
}
