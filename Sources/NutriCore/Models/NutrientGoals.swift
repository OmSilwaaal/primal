import Foundation

// MARK: - Recommended Daily Allowances (based on NIH/DRI tables)

struct NutrientGoals {
    // Macros
    var calories: Double
    var protein: Double       // g
    var carbohydrates: Double // g
    var fat: Double           // g
    var fiber: Double         // g
    var sodium: Double        // mg (max)

    // Vitamins
    let vitaminA: Double   // mcg RAE
    let vitaminC: Double   // mg
    let vitaminD: Double   // mcg
    let vitaminE: Double   // mg
    let vitaminK: Double   // mcg
    let thiamin: Double    // mg
    let riboflavin: Double // mg
    let niacin: Double     // mg
    let vitaminB6: Double  // mg
    let folate: Double     // mcg DFE
    let vitaminB12: Double // mcg

    // Minerals
    let calcium: Double    // mg
    let iron: Double       // mg
    let magnesium: Double  // mg
    let phosphorus: Double // mg
    let potassium: Double  // mg
    let zinc: Double       // mg
    let selenium: Double   // mcg
    let copper: Double     // mg
    let manganese: Double  // mg

    // More nutrients the app tracks (adequate intakes, NIH; K2 has no separate target, so 100 mcg as a reference)
    var choline: Double = 550    // mg
    var omega3: Double = 1.6     // g
    var vitaminK2: Double = 100  // mcg
    var iodine: Double = 150     // mcg

    // MARK: - Build goals from user profile
    static func from(_ profile: UserProfile) -> NutrientGoals {
        let male = profile.isMale
        let age  = profile.age
        let cal  = profile.dailyCalorieGoal
        let macros = profile.macroTargets
        // Pregnancy and breastfeeding (NIH/DRI, ages 19-50). Postpartum takes the breastfeeding amounts, except iron,
        // which stays at the higher everyday amount in case they aren't. Energy needs change by trimester, which
        // the app doesn't ask, so calories stay as they are.
        let pregnant = profile.isPregnant, postpartum = profile.isPostpartum, teen = age < 18
        func pick(_ usual: Double, _ inPregnancy: Double, _ after: Double) -> Double {
            pregnant ? inPregnancy : postpartum ? after : usual
        }

        return NutrientGoals(
            calories:      cal,
            protein:       macros.protein,
            carbohydrates: macros.carbs,
            fat:           macros.fat,
            fiber:         pick(male ? 38 : 25, 28, 29),
            sodium:        2300,
            vitaminA:      pick(male ? 900 : 700, teen ? 750 : 770, 1300),
            vitaminC:      pick(teen ? (male ? 75 : 65) : (male ? 90 : 75), 85, 120),
            vitaminD:      age >= 70 ? 20 : 15,
            vitaminE:      pick(15, 15, 19),
            vitaminK:      teen ? 75 : (male ? 120 : 90),
            thiamin:       pick(teen && !male ? 1.0 : (male ? 1.2 : 1.1), 1.4, 1.4),
            riboflavin:    pick(teen && !male ? 1.0 : (male ? 1.3 : 1.1), 1.4, 1.6),
            niacin:        pick(male ? 16 : 14, 18, 17),
            vitaminB6:     pick(age >= 51 ? (male ? 1.7 : 1.5) : (teen && !male ? 1.2 : 1.3), 1.9, 2.0),
            folate:        pick(400, 600, 500),
            vitaminB12:    pick(2.4, 2.6, 2.8),
            calcium:       teen ? 1300 : (age >= 71 || (!male && age >= 51) ? 1200 : 1000),
            iron:          pick(teen ? (male ? 11 : 15) : (male || age >= 51 ? 8 : 18), 27, teen ? 15 : 18),
            magnesium:     teen ? pick(male ? 410 : 360, 400, 360)
                                : pick(male ? (age >= 31 ? 420 : 400) : (age >= 31 ? 320 : 310), age >= 31 ? 360 : 350, age >= 31 ? 320 : 310),
            phosphorus:    teen ? 1250 : 700,
            potassium:     teen ? pick(male ? 3000 : 2300, 2600, 2500) : pick(male ? 3400 : 2600, 2900, 2800),
            zinc:          pick(male ? 11 : (teen ? 9 : 8), teen ? 12 : 11, teen ? 13 : 12),
            selenium:      pick(55, 60, 70),
            copper:        pick(teen ? 0.89 : 0.9, 1.0, 1.3),
            manganese:     pick(teen ? (male ? 2.2 : 1.6) : (male ? 2.3 : 1.8), 2.0, 2.6),
            choline:       pick(teen && !male ? 400 : (male ? 550 : 425), 450, 550),
            omega3:        pick(male ? 1.6 : 1.1, 1.4, 1.3),
            vitaminK2:     100,
            iodine:        pick(150, 220, 290)
        )
    }

    /// Today's goals: the usual ones, plus any activity Apple Health measured beyond what the person's activity
    /// level already allows for. Used wherever today is shown, so the target is the same on every page.
    static func today(for profile: UserProfile?, activeEnergy: Double) -> NutrientGoals {
        guard let profile else { return .default }
        var g = from(profile)
        g.calories += max(0, activeEnergy - profile.assumedActiveEnergy)
        return g
    }

    static let `default` = NutrientGoals(
        calories: 2000, protein: 50, carbohydrates: 275, fat: 78,
        fiber: 28, sodium: 2300,
        vitaminA: 900, vitaminC: 90, vitaminD: 20, vitaminE: 15,
        vitaminK: 120, thiamin: 1.2, riboflavin: 1.3, niacin: 16,
        vitaminB6: 1.7, folate: 400, vitaminB12: 2.4,
        calcium: 1000, iron: 18, magnesium: 400, phosphorus: 700,
        potassium: 3500, zinc: 11, selenium: 55, copper: 0.9, manganese: 2.3
    )
}

// MARK: - A named, trackable nutrient for UI display
struct NutrientInfo: Identifiable {
    let id: String
    let name: String
    let unit: String
    let icon: String   // SF Symbol
    let group: NutrientGroup
    let current: Double
    let goal: Double

    var progress: Double { goal > 0 ? min(current / goal, 1.0) : 0 }
    var percentage: Int  { Int(progress * 100) }
    /// No target (carbs on a carnivore diet) is nothing to fall short of.
    var isDeficient: Bool { goal > 0 && progress < 0.5 }
    var isMet: Bool       { goal <= 0 || progress >= 0.9 }
}

enum NutrientGroup: String, CaseIterable {
    case macros    = "MACROS"
    case vitamins  = "VITAMINS"
    case minerals  = "MINERALS"
}

// MARK: - Build display list from daily totals + goals
func buildNutrientList(from meals: [MealEntry], goals: NutrientGoals) -> [NutrientInfo] {
    [
        // Macros
        NutrientInfo(id: "cal",  name: "Calories",  unit: "kcal", icon: "flame.fill",           group: .macros,   current: meals.totalCalories,   goal: goals.calories),
        NutrientInfo(id: "pro",  name: "Protein",   unit: "g",    icon: "bolt.fill",             group: .macros,   current: meals.totalProtein,    goal: goals.protein),
        NutrientInfo(id: "carb", name: "Carbs",     unit: "g",    icon: "leaf.fill",             group: .macros,   current: meals.totalCarbs,      goal: goals.carbohydrates),
        NutrientInfo(id: "fat",  name: "Fat",       unit: "g",    icon: "drop.fill",             group: .macros,   current: meals.totalFat,        goal: goals.fat),
        NutrientInfo(id: "fib",  name: "Fiber",     unit: "g",    icon: "circle.grid.cross.fill",group: .macros,   current: meals.totalFiber,      goal: goals.fiber),
        NutrientInfo(id: "o3",   name: "Omega-3",   unit: "g",    icon: "drop",                  group: .macros,   current: meals.reduce(0) { $0 + $1.omega3 }, goal: goals.omega3),
        // Vitamins
        NutrientInfo(id: "va",   name: "Vitamin A", unit: "mcg",  icon: "eye.fill",              group: .vitamins, current: meals.totalVitaminA,   goal: goals.vitaminA),
        NutrientInfo(id: "vc",   name: "Vitamin C", unit: "mg",   icon: "shield.fill",           group: .vitamins, current: meals.totalVitaminC,   goal: goals.vitaminC),
        NutrientInfo(id: "vd",   name: "Vitamin D", unit: "mcg",  icon: "sun.max.fill",          group: .vitamins, current: meals.totalVitaminD,   goal: goals.vitaminD),
        NutrientInfo(id: "ve",   name: "Vitamin E", unit: "mg",   icon: "allergens.fill",        group: .vitamins, current: meals.totalVitaminE,   goal: goals.vitaminE),
        NutrientInfo(id: "vk",   name: "Vitamin K", unit: "mcg",  icon: "staroflife.fill",       group: .vitamins, current: meals.totalVitaminK,   goal: goals.vitaminK),
        NutrientInfo(id: "b1",   name: "Thiamin (B1)", unit: "mg",   icon: "brain.fill",            group: .vitamins, current: meals.totalThiamin,    goal: goals.thiamin),
        NutrientInfo(id: "b2",   name: "Riboflavin (B2)", unit: "mg",   icon: "brain.fill",            group: .vitamins, current: meals.totalRiboflavin, goal: goals.riboflavin),
        NutrientInfo(id: "b3",   name: "Niacin (B3)", unit: "mg",   icon: "brain.fill",            group: .vitamins, current: meals.totalNiacin,     goal: goals.niacin),
        NutrientInfo(id: "b6",   name: "Vitamin B6",unit: "mg",   icon: "brain.fill",            group: .vitamins, current: meals.totalVitaminB6,  goal: goals.vitaminB6),
        NutrientInfo(id: "fol",  name: "Folate",    unit: "mcg",  icon: "dna",                   group: .vitamins, current: meals.totalFolate,     goal: goals.folate),
        NutrientInfo(id: "b12",  name: "Vitamin B12",unit:"mcg",  icon: "brain.fill",            group: .vitamins, current: meals.totalVitaminB12, goal: goals.vitaminB12),
        NutrientInfo(id: "chol", name: "Choline",   unit: "mg",   icon: "brain",                 group: .vitamins, current: meals.reduce(0) { $0 + $1.choline }, goal: goals.choline),
        NutrientInfo(id: "k2",   name: "Vitamin K2",unit: "mcg",  icon: "sparkles",              group: .vitamins, current: meals.reduce(0) { $0 + $1.vitaminK2 }, goal: goals.vitaminK2),
        // Minerals
        NutrientInfo(id: "ca",   name: "Calcium",   unit: "mg",   icon: "bolt.heart.fill",       group: .minerals, current: meals.totalCalcium,    goal: goals.calcium),
        NutrientInfo(id: "fe",   name: "Iron",      unit: "mg",   icon: "drop.fill",             group: .minerals, current: meals.totalIron,       goal: goals.iron),
        NutrientInfo(id: "mg",   name: "Magnesium", unit: "mg",   icon: "waveform.path.ecg",     group: .minerals, current: meals.totalMagnesium,  goal: goals.magnesium),
        NutrientInfo(id: "ph",   name: "Phosphorus",unit: "mg",   icon: "atom",                  group: .minerals, current: meals.totalPhosphorus, goal: goals.phosphorus),
        NutrientInfo(id: "k",    name: "Potassium", unit: "mg",   icon: "heart.fill",            group: .minerals, current: meals.totalPotassium,  goal: goals.potassium),
        NutrientInfo(id: "zn",   name: "Zinc",      unit: "mg",   icon: "shield.lefthalf.filled",group: .minerals, current: meals.totalZinc,       goal: goals.zinc),
        NutrientInfo(id: "se",   name: "Selenium",  unit: "mcg",  icon: "sparkles",              group: .minerals, current: meals.totalSelenium,   goal: goals.selenium),
        NutrientInfo(id: "cu",   name: "Copper",    unit: "mg",   icon: "circle.fill",           group: .minerals, current: meals.totalCopper,     goal: goals.copper),
        NutrientInfo(id: "mn",   name: "Manganese", unit: "mg",   icon: "circle.fill",           group: .minerals, current: meals.totalManganese,  goal: goals.manganese),
        NutrientInfo(id: "iod",  name: "Iodine",    unit: "mcg",  icon: "drop.triangle",         group: .minerals, current: meals.reduce(0) { $0 + $1.iodine }, goal: goals.iodine),
    ]
    // Nothing to reach (carbs on a carnivore diet): not listed, so it can't read as falling short.
    .filter { $0.goal > 0 }
}

// MARK: - Nutrition score (0-1) used for character mood
func nutrientScore(meals: [MealEntry], goals: NutrientGoals) -> Double {
    guard !meals.isEmpty else { return 0 }
    let scores: [Double] = [
        min(meals.totalCalories   / goals.calories,   1.0),
        min(meals.totalProtein    / goals.protein,    1.0),
        min(meals.totalVitaminC   / goals.vitaminC,   1.0),
        min(meals.totalVitaminD   / goals.vitaminD,   1.0),
        min(meals.totalCalcium    / goals.calcium,    1.0),
        min(meals.totalIron       / goals.iron,       1.0),
        min(meals.totalMagnesium  / goals.magnesium,  1.0),
        min(meals.totalZinc       / goals.zinc,       1.0),
    ]
    return scores.reduce(0, +) / Double(scores.count)
}
