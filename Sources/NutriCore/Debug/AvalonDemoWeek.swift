#if DEBUG
import Foundation
import SwiftData

/// Debug only: an in-memory store with three weeks of varied, realistic meals (rounded USDA values per portion), so
/// the 7-day views, the daily brief and the awards have something real to show. Launch with
/// `-uiTestTabs -demoWeek` (add `-showBrief` for the opener). Never touches the real store; compiled out of release.
@MainActor
enum AvalonDemoWeek {
    static let container: ModelContainer = {
        let container = try! ModelContainer(
            for: MealEntry.self, UserProfile.self, BiomarkerReading.self, Goal.self, DailyHydration.self, SunSession.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let ctx = container.mainContext
        let profile = UserProfile()
        profile.name = "Om"
        profile.age = 25
        profile.weightKg = 72
        profile.goalWeightKg = 70
        profile.heightCm = 175
        profile.activityLevel = "light"   // ≈ 2,330 kcal
        ctx.insert(profile)

        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        for back in 0..<22 {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            // Two days with nothing logged, so the charts show what a gap looks like.
            if back == 4 || back == 16 { continue }
            var menu = days[back % days.count]
            if back == 0 {
                // Today: only what's been eaten by now.
                let hour = cal.component(.hour, from: .now)
                menu = menu.filter { $0.hour <= hour }
                if menu.isEmpty { menu = Array(days[0].prefix(1)) }
            }
            for item in menu {
                let meal = item.food.entry()
                meal.date = cal.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: day) ?? day
                ctx.insert(meal)
            }
        }
        addGoals(to: ctx, today: today)
        try? ctx.save()
        return container
    }()

    /// Goals of every kind, with three weeks of water, time outside and ticks behind them.
    private static func addGoals(to ctx: ModelContext, today: Date) {
        let cal = Calendar.current
        func day(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: today) ?? today }
        for ago in 0..<22 {
            let water = DailyHydration()
            water.date = day(ago)
            water.waterOunces = (ago == 0 ? 1100 : [2300, 2600, 1900, 2500, 2700, 1500, 2400][ago % 7]) / WaterSheet.mlPerOunce
            ctx.insert(water)
            let sun = SunSession()
            sun.start = cal.date(bySettingHour: ago == 0 ? 0 : 9, minute: 5, second: 0, of: day(ago)) ?? day(ago)
            sun.minutes = ago == 0 ? 20 : [35, 40, 20, 45, 30, 15, 50][ago % 7]
            sun.source = "manual"
            ctx.insert(sun)
        }
        // Weighed most mornings, coming down slowly.
        for ago in 0..<60 where ago % 3 != 2 {
            let weight = BiomarkerReading()
            weight.date = cal.date(bySettingHour: ago == 0 ? 0 : 7, minute: 30, second: 0, of: day(ago)) ?? day(ago)
            weight.kind = BiomarkerKind.weight.rawValue
            weight.value = 72 + Double(ago) * 0.045 + [0.0, 0.3, -0.2, 0.1, -0.3][ago % 5]
            ctx.insert(weight)
        }
        let protein = Goal(title: "Hit protein", icon: "bolt", start: day(21), metric: "pro", target: 90)
        let water = Goal(title: "Drink water", icon: "drop", start: day(21), metric: GoalMetric.water, target: 3)
        let outside = Goal(title: "Time outside", icon: "sun.max", start: day(21), metric: GoalMetric.sun, target: 30)
        let fish = Goal(title: "Eat fish", icon: "fish", start: day(21), metric: "food:fish", target: 1, timesPerWeek: 2)
        let screens = Goal(title: "Eat without screens", icon: "iphone.slash", start: day(21))
        for ago in 1..<22 where ago != 5 && ago != 13 { screens.toggle(on: day(ago)) }
        for ago in [1, 3, 8, 10, 15, 17] { fish.toggle(on: day(ago)) }
        for (i, goal) in [protein, water, outside, screens, fish].enumerated() {
            goal.created = day(21).addingTimeInterval(Double(i))
            ctx.insert(goal)
        }
    }

    private struct Item { let food: Food; let hour: Int; var minute = 0 }

    /// A week of days, eaten in turn: mostly near target, one over, one light.
    private static let days: [[Item]] = [
        [Item(food: .eggs, hour: 8), Item(food: .latte, hour: 8, minute: 20), Item(food: .burritoBowl, hour: 12, minute: 30),
         Item(food: .applePB, hour: 15, minute: 30), Item(food: .bolognese, hour: 19), Item(food: .banana, hour: 21)],
        [Item(food: .oatmeal, hour: 7, minute: 45), Item(food: .latte, hour: 8), Item(food: .turkeySandwich, hour: 12, minute: 45),
         Item(food: .almonds, hour: 16), Item(food: .salmon, hour: 19, minute: 15), Item(food: .yogurt, hour: 21)],
        [Item(food: .eggs, hour: 8, minute: 10), Item(food: .burritoBowl, hour: 13), Item(food: .banana, hour: 16),
         Item(food: .steak, hour: 19, minute: 30), Item(food: .latte, hour: 9), Item(food: .almonds, hour: 17)],
        [Item(food: .yogurt, hour: 8), Item(food: .latte, hour: 8, minute: 15), Item(food: .pizza, hour: 13),
         Item(food: .pizza, hour: 13, minute: 5), Item(food: .applePB, hour: 16), Item(food: .bolognese, hour: 20),
         Item(food: .banana, hour: 21, minute: 30)],
        [Item(food: .oatmeal, hour: 8), Item(food: .turkeySandwich, hour: 12, minute: 15), Item(food: .banana, hour: 15),
         Item(food: .tofuStirFry, hour: 19), Item(food: .latte, hour: 8, minute: 30)],
        [Item(food: .sardines, hour: 8, minute: 30), Item(food: .latte, hour: 9), Item(food: .spinachSalad, hour: 12, minute: 30),
         Item(food: .almonds, hour: 15, minute: 45), Item(food: .steak, hour: 19, minute: 45), Item(food: .yogurt, hour: 21)],
        [Item(food: .eggs, hour: 8), Item(food: .oatmeal, hour: 8, minute: 5), Item(food: .burritoBowl, hour: 12, minute: 40),
         Item(food: .applePB, hour: 16), Item(food: .tofuStirFry, hour: 19, minute: 20), Item(food: .latte, hour: 10)],
    ]

    /// One portion of a food: macros, then vitamins and minerals.
    private struct Food {
        let name: String, grams: Double
        let kcal, protein, carbs, fat, fiber: Double
        let a, c, d, e, k, b1, b2, b3, b6, folate, b12: Double
        let ca, fe, mg, p, potassium, zn, se, cu, mn: Double
        let choline, omega3, iodine: Double

        func entry() -> MealEntry {
            let m = MealEntry()
            m.foodName = name; m.servingSize = grams; m.source = "USDA"
            m.calories = kcal; m.protein = protein; m.carbohydrates = carbs; m.totalFat = fat; m.fiber = fiber
            m.vitaminA = a; m.vitaminC = c; m.vitaminD = d; m.vitaminE = e; m.vitaminK = k
            m.thiamin = b1; m.riboflavin = b2; m.niacin = b3; m.vitaminB6 = b6; m.folate = folate; m.vitaminB12 = b12
            m.calcium = ca; m.iron = fe; m.magnesium = mg; m.phosphorus = p; m.potassium = potassium
            m.zinc = zn; m.selenium = se; m.copper = cu; m.manganese = mn
            m.choline = choline; m.omega3 = omega3; m.iodine = iodine
            return m
        }

        static let oatmeal = Food(name: "Oatmeal with berries", grams: 320, kcal: 300, protein: 10, carbs: 54, fat: 6, fiber: 8,
            a: 5, c: 10, d: 0, e: 0.6, k: 10, b1: 0.35, b2: 0.15, b3: 1, b6: 0.1, folate: 30, b12: 0,
            ca: 50, fe: 3.4, mg: 110, p: 300, potassium: 300, zn: 2.5, se: 12, cu: 0.3, mn: 2.5, choline: 30, omega3: 0.1, iodine: 0)
        static let eggs = Food(name: "Scrambled eggs", grams: 150, kcal: 270, protein: 19, carbs: 2, fat: 20, fiber: 0,
            a: 270, c: 0, d: 3.3, e: 1.5, k: 1, b1: 0.1, b2: 0.7, b3: 0.2, b6: 0.3, folate: 70, b12: 1.4,
            ca: 80, fe: 2.6, mg: 18, p: 300, potassium: 200, zn: 1.9, se: 46, cu: 0.1, mn: 0.05, choline: 440, omega3: 0.1, iodine: 75)
        static let yogurt = Food(name: "Greek yogurt with honey", grams: 200, kcal: 220, protein: 20, carbs: 25, fat: 4, fiber: 0,
            a: 30, c: 1, d: 0, e: 0, k: 0, b1: 0.05, b2: 0.5, b3: 0.4, b6: 0.1, folate: 15, b12: 1.3,
            ca: 230, fe: 0.2, mg: 22, p: 270, potassium: 280, zn: 1, se: 18, cu: 0.03, mn: 0.02, choline: 30, omega3: 0, iodine: 70)
        static let burritoBowl = Food(name: "Chicken burrito bowl", grams: 450, kcal: 640, protein: 42, carbs: 68, fat: 20, fiber: 12,
            a: 120, c: 25, d: 0.1, e: 2, k: 20, b1: 0.4, b2: 0.3, b3: 16, b6: 1.1, folate: 120, b12: 0.4,
            ca: 150, fe: 4, mg: 110, p: 450, potassium: 900, zn: 3, se: 30, cu: 0.4, mn: 0.8, choline: 120, omega3: 0.1, iodine: 10)
        static let salmon = Food(name: "Salmon with rice and broccoli", grams: 420, kcal: 620, protein: 40, carbs: 60, fat: 22, fiber: 5,
            a: 90, c: 80, d: 14, e: 3, k: 100, b1: 0.4, b2: 0.5, b3: 12, b6: 1.1, folate: 90, b12: 4.5,
            ca: 60, fe: 2, mg: 90, p: 500, potassium: 900, zn: 1.5, se: 45, cu: 0.3, mn: 0.9, choline: 120, omega3: 2.2, iodine: 30)
        static let turkeySandwich = Food(name: "Turkey sandwich", grams: 250, kcal: 450, protein: 30, carbs: 45, fat: 14, fiber: 5,
            a: 40, c: 5, d: 0.2, e: 1, k: 30, b1: 0.4, b2: 0.3, b3: 7, b6: 0.5, folate: 80, b12: 0.5,
            ca: 120, fe: 3, mg: 50, p: 300, potassium: 450, zn: 2.5, se: 35, cu: 0.15, mn: 0.7, choline: 60, omega3: 0.05, iodine: 20)
        static let bolognese = Food(name: "Pasta bolognese", grams: 400, kcal: 700, protein: 35, carbs: 85, fat: 22, fiber: 7,
            a: 100, c: 15, d: 0.2, e: 2.5, k: 15, b1: 0.6, b2: 0.4, b3: 9, b6: 0.6, folate: 150, b12: 2,
            ca: 90, fe: 5, mg: 90, p: 350, potassium: 800, zn: 6, se: 50, cu: 0.4, mn: 1, choline: 70, omega3: 0.1, iodine: 10)
        static let spinachSalad = Food(name: "Spinach salad with chickpeas", grams: 300, kcal: 380, protein: 15, carbs: 40, fat: 18, fiber: 11,
            a: 470, c: 30, d: 0, e: 3, k: 400, b1: 0.2, b2: 0.2, b3: 1.5, b6: 0.5, folate: 260, b12: 0,
            ca: 150, fe: 4.5, mg: 110, p: 250, potassium: 900, zn: 2, se: 5, cu: 0.5, mn: 1.5, choline: 50, omega3: 0.2, iodine: 0)
        static let steak = Food(name: "Steak with potatoes", grams: 450, kcal: 780, protein: 55, carbs: 45, fat: 40, fiber: 5,
            a: 10, c: 20, d: 0.2, e: 0.8, k: 5, b1: 0.3, b2: 0.4, b3: 13, b6: 1.3, folate: 40, b12: 5,
            ca: 40, fe: 5, mg: 90, p: 550, potassium: 1400, zn: 10, se: 50, cu: 0.4, mn: 0.4, choline: 150, omega3: 0.1, iodine: 5)
        static let applePB = Food(name: "Apple with peanut butter", grams: 220, kcal: 280, protein: 8, carbs: 30, fat: 16, fiber: 6,
            a: 5, c: 8, d: 0, e: 3, k: 5, b1: 0.05, b2: 0.05, b3: 4, b6: 0.2, folate: 25, b12: 0,
            ca: 20, fe: 0.7, mg: 55, p: 110, potassium: 380, zn: 0.9, se: 2, cu: 0.2, mn: 0.5, choline: 20, omega3: 0, iodine: 0)
        static let banana = Food(name: "Banana", grams: 118, kcal: 105, protein: 1, carbs: 27, fat: 0.4, fiber: 3,
            a: 4, c: 10, d: 0, e: 0.1, k: 0.6, b1: 0.04, b2: 0.09, b3: 0.8, b6: 0.4, folate: 24, b12: 0,
            ca: 6, fe: 0.3, mg: 32, p: 26, potassium: 420, zn: 0.2, se: 1, cu: 0.1, mn: 0.3, choline: 12, omega3: 0, iodine: 0)
        static let latte = Food(name: "Latte", grams: 350, kcal: 190, protein: 10, carbs: 18, fat: 7, fiber: 0,
            a: 140, c: 0, d: 2.5, e: 0.1, k: 0.5, b1: 0.1, b2: 0.5, b3: 0.3, b6: 0.1, folate: 12, b12: 1.1,
            ca: 350, fe: 0.1, mg: 40, p: 280, potassium: 450, zn: 1.2, se: 8, cu: 0.03, mn: 0.01, choline: 40, omega3: 0, iodine: 60)
        static let pizza = Food(name: "Margherita pizza slice", grams: 120, kcal: 285, protein: 12, carbs: 35, fat: 11, fiber: 2,
            a: 75, c: 1.5, d: 0.15, e: 0.5, k: 5, b1: 0.25, b2: 0.2, b3: 3, b6: 0.1, folate: 60, b12: 0.4,
            ca: 190, fe: 2, mg: 22, p: 200, potassium: 175, zn: 1.5, se: 20, cu: 0.1, mn: 0.3, choline: 20, omega3: 0.05, iodine: 20)
        static let almonds = Food(name: "Almonds", grams: 30, kcal: 170, protein: 6, carbs: 6, fat: 15, fiber: 3.5,
            a: 0, c: 0, d: 0, e: 7.3, k: 0, b1: 0.06, b2: 0.3, b3: 1, b6: 0.04, folate: 14, b12: 0,
            ca: 76, fe: 1, mg: 77, p: 140, potassium: 200, zn: 0.9, se: 1, cu: 0.3, mn: 0.6, choline: 15, omega3: 0, iodine: 0)
        static let sardines = Food(name: "Sardines on toast", grams: 180, kcal: 360, protein: 25, carbs: 28, fat: 17, fiber: 3,
            a: 30, c: 0, d: 4.8, e: 2, k: 3, b1: 0.2, b2: 0.3, b3: 6, b6: 0.2, folate: 40, b12: 8,
            ca: 380, fe: 3, mg: 50, p: 450, potassium: 400, zn: 1.6, se: 50, cu: 0.2, mn: 0.5, choline: 75, omega3: 1.4, iodine: 30)
        static let tofuStirFry = Food(name: "Tofu stir-fry with vegetables", grams: 400, kcal: 480, protein: 26, carbs: 45, fat: 20, fiber: 7,
            a: 300, c: 90, d: 0, e: 2, k: 90, b1: 0.3, b2: 0.3, b3: 4, b6: 0.4, folate: 100, b12: 0,
            ca: 450, fe: 5, mg: 120, p: 350, potassium: 800, zn: 2.5, se: 15, cu: 0.6, mn: 1.5, choline: 60, omega3: 0.6, iodine: 5)
    }
}
#endif
