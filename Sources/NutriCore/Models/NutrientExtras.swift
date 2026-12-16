import Foundation

/// Practical extras for each nutrient, beside the Guide's facts: how to absorb more of it, a few everyday foods
/// that supply it, and the adult upper limit where that limit applies to food as well as supplements (so an amount
/// logged from food can sensibly be flagged against it). Same sources as the Guide: NIH Office of Dietary
/// Supplements fact sheets and the US Dietary Reference Intakes. Keys are `NutrientInfo` ids.
enum NutrientExtras {
    /// One practical line on getting more of it, or more out of it.
    static let tips: [String: String] = [
        "pro": "Spreading protein across meals, around 20–40 g each, supports muscle better than one large serving.",
        "fib": "Raise fiber gradually and drink enough water with it, or it can cause bloating.",
        "o3": "Fatty fish twice a week covers EPA and DHA. Flax, chia and walnuts give ALA, which the body converts only in part.",
        "va": "Fat-soluble: carrots, sweet potato and greens give more of it when eaten with a little fat.",
        "vc": "Heat and water break it down, so raw or lightly steamed fruit and vegetables keep more of it.",
        "vd": "Fat-soluble: absorbed best with a meal that has some fat. Sun on bare skin makes it too, less so in winter.",
        "ve": "Fat-soluble: nuts and seeds bring their own fat, which helps it absorb.",
        "vk": "Fat-soluble: greens cooked with a little oil give more of it.",
        "k2": "Found in fermented foods, cheese and egg yolks. Absorbed best with some fat.",
        "b1": "Heat and alcohol break thiamin down. Whole and enriched grains are the easiest everyday sources.",
        "b2": "Light breaks riboflavin down, so store milk away from light.",
        "b6": "Spread across many foods: poultry, fish, potatoes, chickpeas and bananas all add to it.",
        "fol": "Cooking destroys some folate: raw or lightly cooked greens keep more.",
        "b12": "Found almost only in animal foods and fortified foods. Absorption falls with age and with some medicines, like metformin and acid reducers.",
        "chol": "Eggs are the richest everyday source: one yolk gives about a quarter of the target.",
        "ca": "Absorbed best in amounts of about 500 mg at a time, and needs vitamin D to be taken in.",
        "fe": "Iron from plants absorbs better with vitamin C in the same meal. Tea, coffee and calcium at the same meal reduce it.",
        "mg": "Refining grain removes most of its magnesium: whole grains, nuts, seeds and greens keep it.",
        "ph": "Most diets get plenty from protein foods and whole grains. Cola drinks add a lot of it too.",
        "k": "Fresh fruit, vegetables, beans and potatoes are rich in it. Processed foods tend to be low in it and high in sodium.",
        "zn": "Phytates in whole grains and beans lower zinc absorption. Soaking, sprouting or leavened bread helps.",
        "se": "Just one or two Brazil nuts cover a day's selenium. Eating many daily can go past the upper limit.",
        "cu": "Shellfish, nuts, seeds, whole grains and dark chocolate are rich in it.",
        "mn": "Whole grains, nuts, legumes and tea supply most of it.",
        "iod": "Iodised salt, seafood, dairy and eggs. Sea salt and specialty salts usually aren't iodised.",
    ]

    /// A few everyday foods, in a phrase ("salmon, eggs or fortified milk").
    static let quickSources: [String: String] = [
        "pro": "eggs, Greek yogurt, chicken, tofu or lentils",
        "fib": "beans, oats, berries or greens",
        "o3": "salmon, sardines, chia or walnuts",
        "va": "sweet potato, carrots, spinach or eggs",
        "vc": "peppers, kiwi, citrus or broccoli",
        "vd": "salmon, trout, eggs or fortified milk",
        "ve": "almonds, sunflower seeds or spinach",
        "vk": "kale, spinach, broccoli or Brussels sprouts",
        "b1": "pork, whole grains, beans or sunflower seeds",
        "b2": "eggs, milk, yogurt or mushrooms",
        "b3": "chicken, tuna, peanuts or brown rice",
        "b6": "chicken, salmon, chickpeas or potatoes",
        "fol": "lentils, spinach, asparagus or beans",
        "b12": "fish, eggs, dairy, meat or fortified cereal",
        "chol": "eggs, beef, salmon or soybeans",
        "ca": "yogurt, cheese, tofu or fortified plant milk",
        "fe": "beef, lentils, spinach or fortified cereal",
        "mg": "pumpkin seeds, almonds, spinach or black beans",
        "ph": "fish, dairy, beans or whole grains",
        "k": "potatoes, beans, bananas or spinach",
        "zn": "beef, oysters, pumpkin seeds or chickpeas",
        "se": "Brazil nuts, tuna, eggs or sunflower seeds",
        "cu": "cashews, lentils, mushrooms or dark chocolate",
        "mn": "oats, brown rice, nuts or tea",
        "iod": "fish, dairy, eggs or iodised salt",
    ]

    /// The adult upper limit for total intake (food and supplements), in the tracker's unit. Left out where the
    /// limit is for supplements or synthetic forms only (vitamins A, E, niacin, folic acid, magnesium), because a
    /// food total can't be judged against those.
    static func upperLimit(for id: String, age: Int = 30) -> Double? {
        switch id {
        case "vc": 2000
        case "vd": 100
        case "b6": 100
        case "chol": 3500
        case "ca": age >= 51 ? 2000 : 2500
        case "fe": 45
        case "ph": age >= 71 ? 3000 : 4000
        case "zn": 40
        case "se": 400
        case "cu": 10
        case "mn": 11
        case "iod": 1100
        default: nil
        }
    }
}
