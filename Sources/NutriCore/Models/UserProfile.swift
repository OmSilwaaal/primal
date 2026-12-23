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
    /// What keeps their weight where it is.
    var maintenanceCalories: Double {
        Self.tdee(male: isMale, weightKg: weightKg, heightCm: heightCm, age: age, activity: activityLevel)
    }

    /// The day's target: maintenance, a little under it to lose weight or over it to gain.
    var dailyCalorieGoal: Double { maintenanceCalories + calorieAdjustment }

    /// How far the goal weight moves the target. Gentle on purpose: 15% under (500 kcal at most) or 10% over (300 at
    /// most), and back to maintenance within a kilo of the goal. Never a cut for anyone under 18, pregnant or
    /// breastfeeding, for a goal below a healthy weight (BMI 18.5), or under 1,500 kcal (men) or 1,200 (women).
    var calorieAdjustment: Double {
        switch WeightDirection(profile: self) {
        case .maintain: return 0
        case .gain: return min(300, maintenanceCalories * 0.10)
        case .lose:
            guard age >= 18, !isPregnant, !isPostpartum, goalIsHealthy else { return 0 }
            let floor: Double = isMale ? 1500 : 1200
            return -max(0, min(500, maintenanceCalories * 0.15, maintenanceCalories - floor))
        }
    }

    /// Grams a day, worked out from the target, the diet and which way the weight is heading. Carbs are what's left
    /// after protein and fat, so the three always add up to the calories.
    var macroTargets: (protein: Double, carbs: Double, fat: Double) {
        let kcal = dailyCalorieGoal
        // Very low-carb splits aren't suggested to anyone under 18, pregnant or breastfeeding.
        let careful = age < 18 || isPregnant || isPostpartum
        var share: (protein: Double, fat: Double) = switch dietType {
        case "Keto" where !careful: (0.25, 0.70)
        case "Carnivore" where !careful: (0.30, 0.70)
        case "Paleo": (0.25, 0.40)
        case "Mediterranean": (0.15, 0.35)
        default: (0.15, 0.30)
        }
        let carbShare = max(0, 1 - share.protein - share.fat)
        // Changing weight, protein protects muscle: 1.6 g per kilo (of a weight no higher than BMI 25), up to 35%.
        if calorieAdjustment != 0, age >= 18 {
            let m = heightCm / 100
            let kilos = m > 0 ? min(weightKg, 25 * m * m) : weightKg
            let wanted = min(0.35, kilos * 1.6 * 4 / max(kcal, 1))
            if wanted > share.protein {
                // Out of the carbs, or the fat on a diet that has hardly any.
                if carbShare < 0.2 { share.fat = 1 - carbShare - wanted }
                share.protein = wanted
            }
        }
        return (kcal * share.protein / 4, kcal * max(0, 1 - share.protein - share.fat) / 4, kcal * share.fat / 9)
    }

    private var goalIsHealthy: Bool {
        let m = heightCm / 100
        return m <= 0 || goalWeightKg / (m * m) >= 18.5
    }

    /// The day's activity already counted in `dailyCalorieGoal`, over someone who sits all day.
    var assumedActiveEnergy: Double {
        max(0, maintenanceCalories - Self.tdee(male: isMale, weightKg: weightKg, heightCm: heightCm, age: age, activity: "sedentary"))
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
