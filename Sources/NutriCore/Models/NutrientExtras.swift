import Foundation

/// Practical extras for each nutrient, beside the Guide's facts: how to absorb more of it, a few everyday foods
/// that supply it, and the adult upper limit where that limit applies to food as well as supplements (so an amount
/// logged from food can sensibly be flagged against it). Same sources as the Guide: NIH Office of Dietary
/// Supplements fact sheets and the US Dietary Reference Intakes. Keys are `NutrientInfo` ids.
enum NutrientExtras {
    /// One practical line on getting more of it, or more out of it.
    static let tips: [String: String] = [
        "pro": "Spreading protein across meals, around 20–40 g each, supports muscle better than one large serving.",
        "fib": "Not found in meat, fish, eggs or dairy.",
        "o3": "Fatty fish twice a week covers EPA and DHA. Fish roe and cod liver oil are concentrated sources.",
        "va": "Fat-soluble: liver, egg yolks and butter already carry their own fat, which helps it absorb.",
        "vc": "Heat breaks it down, so raw organ meats and raw milk keep the most of it.",
        "vd": "Fat-soluble: absorbed best with a meal that has some fat. Sun on bare skin makes it too, less so in winter.",
        "ve": "Fat-soluble: egg yolks and fish roe bring their own fat, which helps it absorb.",
        "vk": "Fat-soluble: aged cheese, egg yolks and butter carry it with their own fat.",
        "k2": "Found in aged cheese, egg yolks, butter and liver. Absorbed best with some fat.",
        "b1": "Heat and alcohol break thiamin down. Pork and organ meats are the richest everyday sources.",
        "b2": "Light breaks riboflavin down, so store milk away from light.",
        "b6": "Spread across many foods: liver, fish, poultry, beef and eggs all add to it.",
        "fol": "Cooking destroys some folate: liver and egg yolks eaten raw or lightly cooked keep more.",
        "b12": "Found naturally only in animal foods. Absorption falls with age and with some medicines, like metformin and acid reducers.",
        "chol": "Eggs are the richest everyday source: one yolk gives about a quarter of the target.",
        "ca": "Absorbed best in amounts of about 500 mg at a time, and needs vitamin D to be taken in.",
        "fe": "Heme iron from red meat and organs absorbs best. Tea, coffee and calcium at the same meal reduce it.",
        "mg": "Fish, shellfish and dairy all add to it; mineral-rich water can help too.",
        "ph": "Most diets get plenty from meat, fish, eggs and dairy. Cola drinks add a lot of it too.",
        "k": "Fish, meat, milk and yogurt are good sources. Processed foods tend to be low in it and high in sodium.",
        "zn": "Zinc from meat and shellfish absorbs far better than from other foods. Oysters are the richest.",
        "se": "Fish, shellfish and kidney are rich in it. A varied diet of meat and eggs covers most needs.",
        "cu": "Beef liver, oysters and other shellfish are rich in it.",
        "mn": "Mussels and other shellfish are the richest animal sources.",
        "iod": "Seafood, dairy and eggs, or iodised salt. Sea salt and specialty salts usually aren't iodised.",
    ]

    /// A few everyday foods, in a phrase ("salmon, eggs or fortified milk").
    static let quickSources: [String: String] = [
        "pro": "eggs, beef, chicken, fish or cheese",
        "o3": "salmon, sardines, mackerel or fish roe",
        "va": "liver, egg yolks, butter or cod liver oil",
        "vc": "raw liver, spleen, fish roe or raw milk",
        "vd": "salmon, sardines, egg yolks or cod liver oil",
        "ve": "egg yolks, fish roe, trout or butter",
        "vk": "aged cheese, egg yolks, butter or liver",
        "b1": "pork, heart, kidney or salmon",
        "b2": "liver, eggs, milk or yogurt",
        "b3": "beef liver, chicken, tuna or beef",
        "b6": "beef liver, salmon, chicken or eggs",
        "fol": "liver, kidney, egg yolks or raw milk",
        "b12": "liver, clams, sardines, beef or eggs",
        "chol": "egg yolks, beef liver, beef or salmon",
        "ca": "milk, yogurt, cheese or sardines with bones",
        "fe": "beef, liver, oysters or mussels",
        "mg": "salmon, mackerel, shellfish or yogurt",
        "ph": "meat, fish, eggs or dairy",
        "k": "salmon, beef, chicken or milk",
        "zn": "oysters, beef, lamb or crab",
        "se": "kidney, tuna, sardines or eggs",
        "cu": "beef liver, oysters, crab or lobster",
        "mn": "mussels, clams, oysters or liver",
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
