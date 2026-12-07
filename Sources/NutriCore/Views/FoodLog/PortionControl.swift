import SwiftUI

/// The serving row used everywhere a portion is set (search, barcode, photo scan, editing a logged meal): a unit menu
/// (the food's own units — "medium", "banana", "cup, sliced" — then grams and ounces) and a − amount + stepper with
/// the weight in grams under the amount. `grams` stays the source of truth; the unit changes how it's shown and
/// stepped (see `ServingUnit`).
struct PortionControl: View {
    @Binding var grams: Double
    @Binding var unit: ServingUnit
    let units: [ServingUnit]

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Unit", selection: Binding(get: { unit }, set: { new in
                    Haptics.selection()
                    grams = new.switched(grams, from: unit)
                    unit = new
                })) {
                    ForEach(units) { Text($0.menuLabel).tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(unit.word(grams: grams)).font(.ui(size: 14, weight: .semibold)).lineLimit(1)
                    if units.count > 1 {
                        Image(systemName: "chevron.up.chevron.down").font(.ui(size: 10, weight: .bold))
                    }
                }
                .foregroundColor(Mono.text)
                .padding(.horizontal, 14).frame(minWidth: 56, minHeight: 44)
                .glass(.clear, in: Capsule())
                .contentShape(Capsule())
            }
            .disabled(units.count < 2)
            .accessibilityLabel("Unit")
            .accessibilityValue(unit.word(grams: grams))
            .accessibilityHint(units.count > 1 ? "Choose how to measure this food" : "")

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                step("minus", "Less") { grams = unit.stepped(grams, up: false) }
                VStack(spacing: 0) {
                    Text(unit.amountText(grams: grams))
                        .font(.ui(size: 16, weight: .semibold)).monospacedDigit()
                        .foregroundColor(Mono.text)
                        .contentTransition(.numericText())
                    if !unit.isGram {
                        Text("\(Int(grams.rounded())) g").font(.ui(size: 11)).monospacedDigit().foregroundColor(Mono.label)
                    }
                }
                .frame(minWidth: 64)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Amount")
                .accessibilityValue(unit.describe(grams: grams) + (unit.isGram ? "" : ", \(Int(grams.rounded())) grams"))
                step("plus", "More") { grams = unit.stepped(grams, up: true) }
            }
            .padding(4)
            .glass(.clear, in: Capsule())
            .animation(Motion.page, value: grams)
        }
    }

    private func step(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: symbol).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(label)
    }
}
