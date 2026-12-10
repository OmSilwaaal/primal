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
    @State private var lifestyle = "Moderate"
    @State private var weightLbs: String = ""
    @State private var heightFt: String = ""
    @State private var heightIn: String = ""
    @State private var location: String = ""
    @State private var selectedDiet = "No preference"
    
    var body: some View {
        ZStack {
            AppBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Setup").serifCaps(11).foregroundColor(.ncPrimary.opacity(0.8))
                        Spacer()
                        Text(String(format: "%02d / %02d", currentStep, totalSteps))
                            .font(.ui(size: 12, weight: .medium).monospacedDigit()).foregroundColor(.ncSecondary)
                    }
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
                        StatsStep(weightLbs: $weightLbs, heightFt: $heightFt, heightIn: $heightIn, onNext: nextStep)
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
            }
        }
        .animation(Motion.page, value: currentStep)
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
        switch ageGroup {
        case "Under 18": profile.age = 16
        case "36-50":    profile.age = 43
        case "Over 50":  profile.age = 58
        default:         profile.age = 26
        }
        profile.sex = sex
        profile.pregnancyStatus = pregnancyStatus
        
        switch lifestyle {
        case "Not Active": profile.activityLevel = "sedentary"
        case "Medium": profile.activityLevel = "moderate"
        case "Active": profile.activityLevel = "active"
        default: profile.activityLevel = "moderate"
        }
        
        let w = Double(weightLbs) ?? 150.0
        profile.weightKg = w / 2.20462
        profile.goalWeightKg = profile.weightKg // Simplified for now
        
        let ft = Double(heightFt) ?? 5.0
        let inc = Double(heightIn) ?? 8.0
        let totalInches = (ft * 12) + inc
        profile.heightCm = totalInches * 2.54
        
        profile.location = location
        profile.dietType = selectedDiet
        
        if existing == nil { modelContext.insert(profile) }
        try? modelContext.save()
        
        // Immediately dismiss the onboarding so the user isn't stuck
        withAnimation {
            hasCompletedOnboarding = true
        }
        UserDefaults.standard.set(true, forKey: HealthPrimingView.pendingKey)
        // Opened from the Profile tab (guests): go back to it. At the root this does nothing.
        dismiss()
        
        Task {
            // Push to Supabase
            if let user = try? await supabase.auth.session.user {
                let fullName = user.userMetadata["full_name"]?.stringValue ?? user.userMetadata["name"]?.stringValue
                if let fullName, !fullName.isEmpty {
                    profile.name = fullName
                    try? modelContext.save()
                }
                let supabaseProfile = SupabaseProfile(
                    id: user.id.uuidString,
                    name: profile.name,
                    ageGroup: ageGroup,
                    sex: sex,
                    pregnancyStatus: pregnancyStatus,
                    location: location,
                    weightKg: profile.weightKg,
                    heightCm: profile.heightCm,
                    activityLevel: profile.activityLevel,
                    dietType: selectedDiet
                )
                
                do {
                    try await supabase.from("profiles").upsert(supabaseProfile).execute()
                    print("Successfully pushed profile to Supabase.")
                } catch {
                    print("Error pushing to Supabase: \(error)")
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
    @Binding var weightLbs: String
    @Binding var heightFt: String
    @Binding var heightIn: String
    let onNext: () -> Void
    
    var body: some View {
        StepContainer(title: "Body", subtitle: "Height and weight set your daily energy target.") {
            VStack(spacing: 20) {
                HStack(spacing: 16) {
                    SetupTextField(title: "Height (ft)", text: $heightFt, keyboardType: .numberPad)
                    SetupTextField(title: "Height (in)", text: $heightIn, keyboardType: .numberPad)
                }
                SetupTextField(title: "Current Weight (lbs)", text: $weightLbs, keyboardType: .decimalPad)
            }
            NextButton(action: onNext, isDisabled: weightLbs.isEmpty || heightFt.isEmpty || heightIn.isEmpty)
        }
    }
}

// MARK: - Step 5: Location
struct LocationStep: View {
    @Binding var location: String
    let onNext: () -> Void
    
    var body: some View {
        StepContainer(title: "Place", subtitle: "Where are you based? Used for local sources and sunlight.") {
            SetupTextField(title: "Location", text: $location, keyboardType: .default)
            NextButton(action: onNext, isDisabled: location.isEmpty)
        }
    }
}

// MARK: - Step 6: Diet
struct DietStep: View {
    @Binding var selected: String
    let onFinish: () -> Void
    let options = ["No preference", "Omnivore", "Vegetarian", "Vegan", "Pescatarian", "Mediterranean", "Keto", "Paleo", "Carnivore"]
    
    var body: some View {
        StepContainer(title: "Diet", subtitle: "Do you follow a particular way of eating? This is just for your profile.") {
            OptionList(options: options, selected: $selected)
            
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
