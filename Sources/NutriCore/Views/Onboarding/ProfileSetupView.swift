import SwiftUI
import SwiftData

struct ProfileSetupView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @Query private var profiles: [UserProfile]
    
    @State private var currentStep = 1
    let totalSteps = 6
    
    // State Variables
    @State private var ageGroup = "18-35"
    @State private var sex = "Male"
    @State private var pregnancyStatus = "None"
    @State private var lifestyle = "Medium"
    @State private var measurements = BodyEntry()
    @State private var prefilled = false
    @State private var location: String = ""
    @State private var selectedDiet = "No preference"
    
    var body: some View {
        ZStack {
            AppBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        if currentStep > 1 {
                            Button { withAnimation { currentStep -= 1 } } label: {
                                Image(systemName: "chevron.left").font(.ui(size: 15, weight: .semibold)).foregroundColor(.ncPrimary)
                                    .frame(width: 44, height: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back")
                        }
                        Text("Setup").serifCaps(11).foregroundColor(.ncPrimary.opacity(0.8))
                        Spacer()
                        Text(String(format: "%02d / %02d", currentStep, totalSteps))
                            .font(.ui(size: 12, weight: .medium).monospacedDigit()).foregroundColor(.ncSecondary)
                    }
                    .frame(minHeight: 44)
                    LineGauge(value: Double(currentStep) / Double(totalSteps), height: 2)
                }
                .padding(.horizontal, Space.margin)
                .padding(.top, 16)

                ScrollView(showsIndicators: false) {
                // Content with sliding transition
                Group {
                    switch currentStep {
                    case 1:
                        AgeGroupStep(selected: $ageGroup, onNext: nextStep)
                    case 2:
                        BiologicalStep(sex: $sex, pregnancyStatus: $pregnancyStatus, onNext: nextStep)
                    case 3:
                        LifestyleStep(selected: $lifestyle, onNext: nextStep)
                    case 4:
                        StatsStep(entry: $measurements, onNext: nextStep)
                    case 5:
                        LocationStep(location: $location, onNext: nextStep)
                    case 6:
                        DietStep(selected: $selectedDiet, onFinish: finishSetup)
                    default:
                        EmptyView()
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                .id(currentStep)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .animation(Motion.page, value: currentStep)
        .onAppear(perform: prefill)
    }

    /// Redoing setup starts from the answers already given.
    private func prefill() {
        guard !prefilled else { return }
        prefilled = true
        guard let p = profiles.first else { return }
        ageGroup = Self.group(forAge: p.age)
        sex = p.sex
        pregnancyStatus = p.pregnancyStatus
        lifestyle = switch p.activityLevel { case "sedentary": "Not Active"; case "active", "very_active": "Active"; default: "Medium" }
        location = p.location
        selectedDiet = p.dietType
        measurements = BodyEntry(weightKg: p.weightKg, heightCm: p.heightCm)
    }

    private static func group(forAge age: Int) -> String {
        age < 18 ? "Under 18" : age <= 35 ? "18-35" : age <= 50 ? "36-50" : "Over 50"
    }

    private func nextStep() {
        withAnimation {
            if currentStep < totalSteps {
                currentStep += 1
            }
        }
    }
    
    private func finishSetup() {
        // Redoing setup updates the one profile; only a first setup makes a new one.
        let existing = profiles.first
        let profile = existing ?? UserProfile()
        profile.ageGroup = ageGroup
        // An exact age set on Profile stays if it's still in the chosen range.
        if existing == nil || Self.group(forAge: profile.age) != ageGroup {
            switch ageGroup {
            case "Under 18": profile.age = 16
            case "36-50":    profile.age = 43
            case "Over 50":  profile.age = 58
            default:         profile.age = 26
            }
        }
        profile.sex = sex
        profile.pregnancyStatus = sex == "Male" ? "None" : pregnancyStatus
        
        switch lifestyle {
        case "Not Active": profile.activityLevel = "sedentary"
        case "Medium": profile.activityLevel = "moderate"
        case "Active": profile.activityLevel = "active"
        default: profile.activityLevel = "moderate"
        }
        
        if let kg = measurements.weightKg { profile.weightKg = kg }
        if let cm = measurements.heightCm { profile.heightCm = cm }
        // The goal starts at today's weight; it's changed on Profile, and kept when redoing setup.
        if existing == nil { profile.goalWeightKg = profile.weightKg }
        
        profile.location = location
        profile.dietType = selectedDiet
        
        if existing == nil { modelContext.insert(profile) }
        try? modelContext.save()
        
        FoodSafety.update(from: profile)

        // Immediately dismiss the onboarding so the user isn't stuck
        withAnimation {
            hasCompletedOnboarding = true
        }
        UserDefaults.standard.set(true, forKey: HealthPrimingView.pendingKey)
        // Opened from the Profile tab (guests): go back to it. At the root this does nothing.
        dismiss()
        
        Task {
            // The name on the account, if Google or Apple gave one. The answers above stay on this iPhone.
            if let user = try? await supabase.auth.session.user {
                let fullName = user.userMetadata["full_name"]?.stringValue ?? user.userMetadata["name"]?.stringValue
                if let fullName, !fullName.isEmpty {
                    profile.name = fullName
                    try? modelContext.save()
                }
            }

            // Apple Health is offered on Home with an explanation first (HealthPrimingView), not here.
        }
    }
}

// MARK: - Step 1: Age Group
struct AgeGroupStep: View {
    @Binding var selected: String
    let onNext: () -> Void
    let options = ["Under 18", "18-35", "36-50", "Over 50"]
    
    var body: some View {
        StepContainer(title: "Age", subtitle: "Which range are you in?") {
            OptionList(options: options, selected: $selected)
            NextButton(action: onNext, isDisabled: false)
        }
    }
}

// MARK: - Step 2: Biological Status
struct BiologicalStep: View {
    @Binding var sex: String
    @Binding var pregnancyStatus: String
    let onNext: () -> Void
    
    var body: some View {
        StepContainer(title: "Sex", subtitle: "Used to estimate your energy and nutrient needs.") {
            OptionList(options: ["Male", "Female"], selected: $sex)
            
            if sex == "Female" {
                VStack(alignment: .leading, spacing: 12) {
                    FieldLabel(text: "Status (optional)")
                    OptionList(options: ["None", "Pregnant", "Postpartum"], selected: $pregnancyStatus)
                }
                .padding(.top, 20)
                .transition(.opacity)
            }
            
            NextButton(action: onNext, isDisabled: false)
        }
    }
}

// MARK: - Step 3: Lifestyle
struct LifestyleStep: View {
    @Binding var selected: String
    let onNext: () -> Void
    let options = ["Not Active", "Medium", "Active"]
    
    var body: some View {
        StepContainer(title: "Movement", subtitle: "How much do you move on a normal day?") {
            OptionList(options: options, selected: $selected)
            NextButton(action: onNext, isDisabled: false)
        }
    }
}

// MARK: - Step 4: Stats
struct StatsStep: View {
    @Binding var entry: BodyEntry
    let onNext: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        StepContainer(title: "Body", subtitle: "Height and weight set your daily energy target.") {
            Picker("Units", selection: Binding { entry.imperial } set: { entry.switchUnits(imperial: $0) }) {
                Text("ft · lb").tag(true)
                Text("cm · kg").tag(false)
            }
            .pickerStyle(.segmented)
            VStack(spacing: 20) {
                if entry.imperial {
                    HStack(spacing: 16) {
                        SetupTextField(title: "Height (ft)", text: $entry.feet, keyboardType: .numberPad)
                        SetupTextField(title: "Height (in)", text: $entry.inches, keyboardType: .decimalPad)
                    }
                } else {
                    SetupTextField(title: "Height (cm)", text: $entry.centimetres, keyboardType: .decimalPad)
                }
                SetupTextField(title: entry.imperial ? "Current Weight (lbs)" : "Current Weight (kg)", text: $entry.weight,
                               keyboardType: .decimalPad)
            }
            .focused($typing)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = false }
                }
            }
            if let problem = entry.problem {
                Text(problem).font(.ui(size: 14)).foregroundColor(.ncEmber)
            }
            NextButton(action: { typing = false; onNext() }, isDisabled: entry.weightKg == nil || entry.heightCm == nil)
        }
    }
}

/// Height and weight as typed, in either system, read back in metric. Nil until they make sense for a person.
struct BodyEntry: Equatable {
    var imperial = Units.isImperial
    var weight = "", feet = "", inches = "", centimetres = ""

    init() {}

    init(weightKg: Double, heightCm: Double, imperial: Bool = Units.isImperial) {
        self.imperial = imperial
        fill(weightKg: weightKg, heightCm: heightCm)
    }

    static let weightRange = 30.0...250.0, heightRange = 120.0...220.0

    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private var typedKg: Double? { Self.number(weight).map { imperial ? $0 / 2.20462 : $0 } }
    private var typedCm: Double? {
        guard imperial else { return Self.number(centimetres) }
        guard let ft = Self.number(feet) else { return nil }
        let inch = inches.isEmpty ? 0 : Self.number(inches)
        guard let inch, (0..<12).contains(inch) else { return nil }
        return (ft * 12 + inch) * 2.54
    }

    var weightKg: Double? { typedKg.flatMap { Self.weightRange.contains($0) ? $0 : nil } }
    var heightCm: Double? { typedCm.flatMap { Self.heightRange.contains($0) ? $0 : nil } }

    /// What to fix, once something has been typed that can't be right.
    var problem: String? {
        if imperial, let inch = Self.number(inches), inch >= 12 { return "Inches go from 0 to 11." }
        // Not while a number is still being typed (1, 17, 170).
        if let cm = typedCm, cm > Self.heightRange.upperBound || (heightCm == nil && !weight.isEmpty) {
            return imperial ? "Height should be between 4 ft and 7 ft 2 in." : "Height should be between 120 and 220 cm."
        }
        if let kg = typedKg, kg > Self.weightRange.upperBound { return imperial ? "Weight should be between 66 and 551 lbs." : "Weight should be between 30 and 250 kg." }
        return nil
    }

    /// The same body in the other system. The choice is kept for the rest of the app.
    mutating func switchUnits(imperial new: Bool) {
        guard new != imperial else { return }
        let kg = typedKg, cm = typedCm
        imperial = new
        UserDefaults.standard.set((new ? Units.imperial : .metric).rawValue, forKey: Units.storageKey)
        fill(weightKg: kg, heightCm: cm)
    }

    private mutating func fill(weightKg: Double?, heightCm: Double?) {
        func text(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US"))) }
        weight = weightKg.map { text(imperial ? $0 * 2.20462 : $0) } ?? ""
        (feet, inches, centimetres) = ("", "", "")
        guard let heightCm else { return }
        if imperial {
            let total = Int((heightCm / 2.54).rounded())
            feet = "\(total / 12)"; inches = "\(total % 12)"
        } else { centimetres = text(heightCm) }
    }
}

// MARK: - Step 5: Location
struct LocationStep: View {
    @Binding var location: String
    let onNext: () -> Void
    
    var body: some View {
        StepContainer(title: "Place", subtitle: "Where are you based? Shown on your profile. You can skip this.") {
            SetupTextField(title: "Location (optional)", text: $location, keyboardType: .default)
            NextButton(action: onNext, isDisabled: false)
        }
    }
}

// MARK: - Step 6: Diet
struct DietStep: View {
    @Binding var selected: String
    let onFinish: () -> Void
    static let diets = ["No preference", "Omnivore", "Vegetarian", "Vegan", "Pescatarian", "Mediterranean", "Keto", "Paleo", "Carnivore"]
    
    var body: some View {
        StepContainer(title: "Diet", subtitle: "Do you follow a particular way of eating? It sets your protein, carbs and fat.") {
            OptionList(options: Self.diets, selected: $selected)
            
            Button(action: onFinish) { Text("Finish setup") }
                .buttonStyle(.vitalis)
                .padding(.top, 20)
        }
    }
}

// MARK: - Shared UI Components

struct StepContainer<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.brutal(40)).foregroundColor(.ncPrimary)
                    .lineLimit(2).minimumScaleFactor(0.6)
                Text(subtitle).font(.serif(19)).foregroundColor(.ncPrimary.opacity(0.8)).lineSpacing(3)
            }
            VStack(alignment: .leading, spacing: 16) { content }
        }
        .padding(.horizontal, Space.margin)
        .padding(.top, 48)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The choices in one glass tile: each a row with a tick circle, like the rest of the app's lists.
struct OptionList: View {
    let options: [String]
    @Binding var selected: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.element) { i, option in
                let on = selected == option
                Button {
                    Haptics.selection()
                    withAnimation(Motion.small) { selected = option }
                } label: {
                    HStack(spacing: 14) {
                        Text(option).font(.ui(size: 17, weight: .semibold)).foregroundColor(.ncPrimary)
                        Spacer()
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22))
                            .foregroundColor(on ? .vitalisLime : .ncPrimary.opacity(0.45))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) } }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .bentoTile(padding: 16)
    }
}

struct NextButton: View {
    let action: () -> Void
    let isDisabled: Bool

    var body: some View {
        Button(action: action) { Text("Continue") }
            .buttonStyle(.vitalis)
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.45 : 1.0)
            .padding(.top, 20)
    }
}

struct SetupTextField: View {
    let title: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default

    var body: some View { RawField(title: title, text: $text, keyboard: keyboardType) }
}
