import Foundation
import SwiftData

// MARK: - User Profile (one instance, persisted)
@Model
final class UserProfile {
    var name: String = ""
    var age: Int = 25
    var ageGroup: String = "18-35" // "Under 18" | "18-35" | "36-50" | "Over 50"
    var sex: String = "Male"       // "Male" | "Female"
    var pregnancyStatus: String = "None" // "None" | "Pregnant" | "Postpartum"
    var location: String = ""
    var weightKg: Double = 70.0
    var goalWeightKg: Double = 70.0
    var heightCm: Double = 170.0
    var activityLevel: String = "moderate"  // sedentary|light|moderate|active|veryActive
    var dietType: String = "No preference"
    var lastLogDate: Date = Date.distantPast

    init() {}

    var isMale: Bool { sex.lowercased() == "male" }

    // MARK: - Mifflin-St Jeor TDEE
    var dailyCalorieGoal: Double {
        Self.tdee(male: isMale, weightKg: weightKg, heightCm: heightCm, age: age, activity: activityLevel)
    }

    /// The day's activity already counted in `dailyCalorieGoal`, over someone who sits all day.
    var assumedActiveEnergy: Double {
        max(0, dailyCalorieGoal - Self.tdee(male: isMale, weightKg: weightKg, heightCm: heightCm, age: age, activity: "sedentary"))
    }

    var isPregnant: Bool { !isMale && pregnancyStatus == "Pregnant" }
    var isPostpartum: Bool { !isMale && pregnancyStatus == "Postpartum" }
    var needsCarefulFoodTips: Bool { isPregnant || isPostpartum || age < 18 }

    static func tdee(male: Bool, weightKg: Double, heightCm: Double, age: Int, activity: String) -> Double {
        let bmr = (10 * weightKg) + (6.25 * heightCm) - (5 * Double(age)) + (male ? 5 : -161)
        let multiplier: Double
        switch activity {
        case "sedentary":  multiplier = 1.2
        case "light":      multiplier = 1.375
        case "moderate":   multiplier = 1.55
        case "active":     multiplier = 1.725
        case "veryActive": multiplier = 1.9
        default:           multiplier = 1.55
        }
        return max(1200, bmr * multiplier)
    }
}

// MARK: - Activity level display
extension String {
    var activityDisplayName: String {
        switch self {
        case "sedentary":  return "Sedentary"
        case "light":      return "Light (1-3x/week)"
        case "moderate":   return "Moderate (3-5x/week)"
        case "active":     return "Active (6-7x/week)"
        case "veryActive": return "Very Active"
        default: return self
        }
    }
}
