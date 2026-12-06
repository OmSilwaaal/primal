import SwiftUI
import SwiftData

/// Change the portion of a meal that's already logged: the same card as logging, opening on the amount and unit it
/// was logged in. Saving rescales every nutrient (see `MealEntry.resize`) and updates Apple Health.
struct MealEditSheet: View {
    let meal: MealEntry
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var grams: Double
    @State private var unit: ServingUnit
    @State private var units: [ServingUnit]
    /// The sheet fits the card, so larger text sizes never cut off Save.
    @State private var height: CGFloat = 470
    private let per100g: Per100g

    init(meal: MealEntry) {
        self.meal = meal
        per100g = Per100g(meal)
        _grams = State(initialValue: meal.servingSize)
        _unit = State(initialValue: meal.unit)
        _units = State(initialValue: ServingUnit.options(meal.unit.isWeight ? [] : [meal.unit]))
    }

    var body: some View {
        QuickLogCard(title: "Edit portion · \(MealSlot.name(for: meal.date))", foodName: meal.foodName, per100g: per100g,
                     servingSize: $grams, unit: $unit, units: units,
                     secondaryTitle: "Cancel", primaryTitle: "Save", inSheet: true,
                     onLog: save, onCancel: { dismiss() })
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.hidden)
            .glassSheetBackground()
            .presentationCornerRadius(Bento.radius)
            .task {
                // Foods from USDA (searched, or matched from a photo) can offer their household units too ("medium",
                // "cup, sliced"). Barcode and photo estimates have no USDA record (fdcId 0).
                guard meal.fdcId > 0 else { return }
                let portions = await USDAService.portions(fdcId: meal.fdcId)
                if !portions.isEmpty { units = ServingUnit.options((meal.unit.isWeight ? [] : [meal.unit]) + portions) }
            }
    }

    private func save() {
        if abs(grams - meal.servingSize) > 0.01 || unit != meal.unit {
            MealLogger.update(meal, grams: grams, unit: unit, in: modelContext)
            let name = meal.foodName.components(separatedBy: ",").first ?? meal.foodName
            ToastCenter.shared.show("Updated — \(name), \(meal.amountText)", branded: true)
        }
        dismiss()
    }
}
