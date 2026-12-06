import SwiftUI

/// What a photo scan found, food by food: each with its own serving control, opening on what the model saw
/// ("3 bananas", "2 egg yolks", "200 g" of steak), and the plate's total energy. "Add" logs each food as its own meal
/// entry, so each can be edited or removed later on its own.
struct PhotoMealSheet: View {
    let meal: PhotoMeal.Result
    let onLog: ([MealEntry]) -> Void
    let onCancel: () -> Void

    @State private var grams: [Double]
    @State private var units: [ServingUnit]

    init(meal: PhotoMeal.Result, onLog: @escaping ([MealEntry]) -> Void, onCancel: @escaping () -> Void) {
        self.meal = meal
        self.onLog = onLog
        self.onCancel = onCancel
        _grams = State(initialValue: meal.parts.map { $0.item.grams.rounded() })
        _units = State(initialValue: meal.parts.map { $0.item.servingUnit ?? .gram })
    }

    private func kcal(_ i: Int) -> Double { meal.parts[i].food.energyKcal * grams[i] / 100 }
    private var totalKcal: Double { meal.parts.indices.reduce(0) { $0 + kcal($1) } }

    /// Say how much of it is real USDA data, so an estimate never passes for a measurement.
    private var title: String {
        let n = meal.parts.count
        return meal.matched == n ? "Detected · matched to USDA" : "Detected · \(meal.matched) of \(n) matched to USDA"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Dismiss")
            card.padding(10)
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
                    Text(meal.parts.count == 1 ? meal.parts[0].item.name.capitalized : "\(meal.parts.count) foods")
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

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(meal.parts.indices, id: \.self) { i in
                        row(i)
                            .overlay(alignment: .top) {
                                if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
                            }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 330)
            .fixedSize(horizontal: false, vertical: meal.parts.count <= 2)

            HStack(spacing: 10) {
                Button("Retake", action: onCancel).buttonStyle(.bentoSecondary)
                Button("Add to \(MealSlot.name())") {
                    Haptics.success()
                    onLog(entries())
                }
                .buttonStyle(.bentoPrimary)
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
        .glass(.thick, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func row(_ i: Int) -> some View {
        let part = meal.parts[i]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(part.item.name.capitalized).font(.bentoBody).foregroundColor(Mono.text).lineLimit(1)
                if part.match == nil {
                    // No trustworthy USDA record: the model's own macros, and no vitamins or minerals.
                    Text("Estimate").font(.ui(size: 11, weight: .semibold)).foregroundColor(Mono.label)
                        .padding(.horizontal, 7).frame(height: 20)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                }
                Spacer(minLength: 8)
                Text("\(Int(kcal(i).rounded())) kcal").font(.ui(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundColor(Mono.text)
                    .contentTransition(.numericText())
            }
            PortionControl(grams: $grams[i], unit: $units[i],
                           units: ServingUnit.options([part.item.servingUnit].compactMap { $0 }))
        }
        .padding(.vertical, 10)
    }

    private func entries() -> [MealEntry] {
        meal.parts.indices.map { i in
            let entry = MealEntry(from: meal.parts[i].food, servingSize: grams[i])
            entry.unit = units[i]
            // The USDA record it matched, so editing it later can offer that food's sizes ("medium", "cup").
            if let match = meal.parts[i].match, match.hasUSDAPortions { entry.fdcId = match.fdcId }
            return entry
        }
    }
}
