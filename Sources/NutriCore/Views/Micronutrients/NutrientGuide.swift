import SwiftUI

/// What one nutrient does in the body, where it's found and its limits.
struct NutrientFacts {
    /// One short line for the card.
    let short: String
    /// What it does in the body.
    let role: String
    /// Foods that provide it: plant and animal sources alike wherever both exist.
    let sources: String
    /// Too little, too much, and who should take care.
    let notes: String
    /// The adult tolerable upper intake level, when one is set.
    let upperLimit: String?
}

/// The Data tab's Guide card: every nutrient the app tracks, explained. Neutral, general information summarised from
/// the NIH Office of Dietary Supplements fact sheets and the US Dietary Reference Intakes for adults. It favours no way
/// of eating. Keys are `NutrientInfo` ids.
enum NutrientGuide {
    static func facts(for id: String) -> NutrientFacts? { all[id] }

    static let footnote = "General information for adults, based on the NIH Office of Dietary Supplements and the US Dietary Reference Intakes. Needs differ with age, sex, pregnancy, health and medicines. This isn't medical advice: ask a doctor or registered dietitian about your own needs."

    private static let all: [String: NutrientFacts] = [
        // MARK: Macros
        "cal": NutrientFacts(
            short: "The energy that runs the body",
            role: "Calories measure the energy food provides: 4 per gram of carbohydrate or protein, 9 per gram of fat and 7 per gram of alcohol. The body uses it for everything from breathing and keeping warm to digestion and movement.",
            sources: "Every food that contains carbohydrate, protein or fat.",
            notes: "Needs depend on body size, age, sex and activity. Over time, taking in more than you use is stored mainly as body fat, and taking in less draws on those stores.",
            upperLimit: nil),
        "pro": NutrientFacts(
            short: "Builds and repairs tissue",
            role: "Protein supplies amino acids, nine of which the body can't make. They're used to build and repair muscle, skin and organs, and to make enzymes, hormones and antibodies.",
            sources: "Meat, poultry, fish, eggs, dairy, beans, lentils, tofu and other soy foods, nuts, seeds and whole grains.",
            notes: "Most adults need about 0.8 g per kg of body weight a day. Needs are higher in pregnancy and may be higher for older adults and very active people. Plant proteins differ in their amino acids, so eating a mix of them covers all nine.",
            upperLimit: nil),
        "carb": NutrientFacts(
            short: "The body's main fuel",
            role: "Carbohydrates are broken down into glucose, the brain's main fuel and a key fuel for working muscles. What isn't needed straight away is stored as glycogen in the liver and muscles.",
            sources: "Grains, bread, rice, pasta, potatoes, fruit, vegetables, beans, lentils and milk.",
            notes: "US guidance suggests 45–65% of calories from carbohydrate, with added sugars under 10%. Whole-food sources also bring fiber, vitamins and minerals.",
            upperLimit: nil),
        "fat": NutrientFacts(
            short: "Energy, cells and vitamin absorption",
            role: "Fat is the most concentrated source of energy. It's needed to absorb vitamins A, D, E and K, forms part of every cell membrane, and supplies essential fatty acids the body can't make.",
            sources: "Oils, nuts, seeds, avocado, olives, fish, meat, eggs and dairy.",
            notes: "US guidance suggests 20–35% of calories from fat, keeping saturated fat under 10% of calories and avoiding trans fat.",
            upperLimit: nil),
        "fib": NutrientFacts(
            short: "Digestion and gut health",
            role: "Fiber is the part of plant foods the body can't digest. It keeps digestion regular, feeds helpful gut bacteria and slows how fast sugar is absorbed. Soluble fiber also helps lower LDL cholesterol.",
            sources: "Whole grains, beans, lentils, vegetables, fruit, nuts and seeds. Animal foods contain none.",
            notes: "The adequate intake is about 14 g per 1,000 kcal: around 25 g a day for women and 38 g for men. Adding it gradually, with enough fluid, avoids bloating.",
            upperLimit: nil),
        "o3": NutrientFacts(
            short: "Cell membranes, heart and brain",
            role: "Omega-3 fats (ALA, EPA and DHA) are built into cell membranes, especially in the brain and eyes, and are used to make signalling molecules that affect the heart, blood vessels and inflammation. ALA is essential; the body turns only a little of it into EPA and DHA.",
            sources: "ALA: flaxseed, chia seeds, walnuts, hemp seeds, and canola and soybean oil. EPA and DHA: fatty fish such as salmon, sardines and mackerel, other seafood, and algae oil.",
            notes: "The adequate intake (as ALA) is 1.6 g a day for men and 1.1 g for women. High-dose supplements can affect bleeding, so check with a doctor if you take a blood thinner.",
            upperLimit: nil),

        // MARK: Vitamins
        "va": NutrientFacts(
            short: "Vision, immunity and skin",
            role: "Vitamin A lets the eyes see in low light and keeps the surface of the eye healthy. It also supports the immune system, cell growth, and the skin and the linings of the lungs and gut.",
            sources: "Preformed vitamin A (retinol): liver, fish oils, eggs, milk and cheese. Provitamin A carotenoids, which the body converts: sweet potatoes, carrots, spinach, kale, pumpkin, cantaloupe and mangoes.",
            notes: "Too much preformed vitamin A, from liver, supplements or retinoid medicines, can harm the liver and cause birth defects, so it matters most in pregnancy. Carotenoids from plants don't carry that risk.",
            upperLimit: "3,000 mcg a day of preformed vitamin A"),
        "vc": NutrientFacts(
            short: "Collagen, immunity and iron absorption",
            role: "Vitamin C is an antioxidant the body needs to make collagen for skin, blood vessels, bones and wound healing. It also supports the immune system and helps absorb iron from plant foods.",
            sources: "Citrus fruit, bell peppers, kiwifruit, strawberries, broccoli, Brussels sprouts, tomatoes and potatoes.",
            notes: "The body stores little, so it's needed regularly; going without for weeks causes scurvy. Smokers need 35 mg more a day. Very high doses can upset the stomach.",
            upperLimit: "2,000 mg a day"),
        "vd": NutrientFacts(
            short: "Calcium absorption and bones",
            role: "Vitamin D helps the gut absorb calcium and phosphorus, which keeps bones and teeth strong. It also has roles in muscles, nerves and the immune system.",
            sources: "Made in the skin in sunlight. Food: fatty fish such as salmon, trout and sardines, egg yolks, fortified milk and plant milks, fortified cereals, and mushrooms exposed to UV light.",
            notes: "Few foods are rich in it, so sunlight, fortified foods or supplements often make up the difference, especially in winter and far from the equator. Too much, almost always from supplements, raises blood calcium.",
            upperLimit: "100 mcg (4,000 IU) a day"),
        "ve": NutrientFacts(
            short: "Protects cells",
            role: "Vitamin E is an antioxidant that protects cell membranes from damage. It also supports immune function and helps keep blood vessels open.",
            sources: "Sunflower seeds, almonds, hazelnuts, peanuts and peanut butter, sunflower and safflower oil, spinach and broccoli.",
            notes: "Deficiency is rare and usually linked to conditions that affect fat absorption. High-dose supplements can increase the risk of bleeding.",
            upperLimit: "1,000 mg a day from supplements"),
        "vk": NutrientFacts(
            short: "Blood clotting and bones",
            role: "Vitamin K is needed to make the proteins that let blood clot and proteins that help build bone.",
            sources: "Vitamin K1: kale, spinach, collards, broccoli, Brussels sprouts, and soybean and canola oil. Vitamin K2: natto and other fermented foods, cheese, egg yolks and meat.",
            notes: "If you take warfarin or another blood thinner affected by vitamin K, keep your intake steady and talk to your doctor before changing it.",
            upperLimit: nil),
        "k2": NutrientFacts(
            short: "A form of vitamin K",
            role: "Vitamin K2 (menaquinones) does the same jobs as other forms of vitamin K: it activates proteins for blood clotting and for building bone. It's made by bacteria, including some in the gut.",
            sources: "Natto (fermented soybeans), cheese, egg yolks, chicken, beef and other fermented foods.",
            notes: "There's no separate official target for K2: the US adequate intake covers all forms of vitamin K together. The 100 mcg shown here is a reference point, not an official recommendation. The blood-thinner advice for vitamin K applies here too.",
            upperLimit: nil),
        "b1": NutrientFacts(
            short: "Turns food into energy",
            role: "Thiamin (vitamin B1) helps turn carbohydrates into energy and is needed for the nerves, muscles and heart to work normally.",
            sources: "Whole grains, enriched bread, cereals, rice and pasta, pork, trout, beans, lentils, peas and sunflower seeds.",
            notes: "Heavy drinking is the most common cause of deficiency. Excess is passed in urine, so no upper limit is set.",
            upperLimit: nil),
        "b2": NutrientFacts(
            short: "Energy and cell growth",
            role: "Riboflavin (vitamin B2) is part of enzymes that produce energy, help cells grow, and break down fats, medicines and steroid hormones.",
            sources: "Eggs, milk and yogurt, meat, organ meats, fortified cereals, mushrooms, almonds and spinach.",
            notes: "Deficiency is uncommon with a varied diet. Light breaks it down, which is why milk is often sold in opaque containers.",
            upperLimit: nil),
        "b3": NutrientFacts(
            short: "Energy, skin and nerves",
            role: "Niacin (vitamin B3) is used by hundreds of enzymes, mainly to turn food into energy, and helps repair DNA. It supports the skin, nerves and digestive system.",
            sources: "Poultry, fish, beef, pork, peanuts, beans, brown rice, and whole or enriched grains. The body also makes some from tryptophan in protein.",
            notes: "Supplements above the upper limit can cause flushing, and very high doses may affect the liver. The limit applies to supplements and fortified foods, not to niacin found naturally in food.",
            upperLimit: "35 mg a day from supplements and fortified foods"),
        "b6": NutrientFacts(
            short: "Protein, brain and blood",
            role: "Vitamin B6 helps the body use protein, make messengers in the brain such as serotonin, and form hemoglobin in red blood cells. It also supports immune function.",
            sources: "Chickpeas, fish, poultry, beef liver, potatoes, bananas, fortified cereals and nuts.",
            notes: "Taking high-dose supplements for a long time can damage nerves, causing numbness in the hands and feet.",
            upperLimit: "100 mg a day"),
        "fol": NutrientFacts(
            short: "DNA and new cells",
            role: "Folate (vitamin B9) is needed to make DNA and divide cells, including red blood cells. Getting enough before and early in pregnancy lowers the risk of neural tube defects in the baby.",
            sources: "Leafy greens, asparagus, Brussels sprouts, beans, peas, lentils, avocado, oranges, liver, and enriched bread, pasta and cereals (as folic acid).",
            notes: "Anyone who could become pregnant is advised to take 400 mcg of folic acid a day from supplements or fortified foods, on top of folate from food. Large amounts of folic acid can hide a vitamin B12 deficiency.",
            upperLimit: "1,000 mcg a day of folic acid from supplements and fortified foods"),
        "b12": NutrientFacts(
            short: "Nerves and red blood cells",
            role: "Vitamin B12 keeps nerve cells healthy and is needed to make red blood cells and DNA.",
            sources: "Found naturally in animal foods: fish, shellfish, meat, poultry, eggs and dairy. Also added to fortified foods such as plant milks, breakfast cereals and nutritional yeast.",
            notes: "People who eat few or no animal foods, adults over 50, and people taking metformin or stomach-acid medicines are more likely to run low, and may need fortified foods or a supplement. Excess is passed in urine, so no upper limit is set.",
            upperLimit: nil),
        "chol": NutrientFacts(
            short: "Cell membranes, memory and liver",
            role: "Choline is used to build cell membranes and to make acetylcholine, a messenger for memory, mood and muscle control. It also helps the liver move fat out.",
            sources: "Eggs, beef, chicken, fish, soybeans, kidney beans, quinoa, broccoli, Brussels sprouts, potatoes and peanuts.",
            notes: "The adequate intake is 550 mg a day for men and 425 mg for women, more in pregnancy and breastfeeding. Very high intakes, almost always from supplements, can cause a fishy body odor and low blood pressure.",
            upperLimit: "3,500 mg a day"),

        // MARK: Minerals
        "ca": NutrientFacts(
            short: "Bones, muscles and nerves",
            role: "Calcium builds and maintains bones and teeth, where 99% of it is stored. The rest helps muscles contract, nerves send signals, the heart keep its rhythm and blood clot.",
            sources: "Milk, yogurt and cheese, calcium-set tofu, fortified plant milks and juices, canned sardines and salmon with the bones, kale, bok choy, broccoli and almonds.",
            notes: "It's absorbed best with enough vitamin D. Very high intakes, usually from supplements, can cause kidney stones.",
            upperLimit: "2,500 mg a day (ages 19–50), 2,000 mg (51 and over)"),
        "fe": NutrientFacts(
            short: "Carries oxygen in the blood",
            role: "Iron is part of hemoglobin, which carries oxygen from the lungs around the body, and myoglobin, which holds oxygen in muscles. It's also needed for growth and to make some hormones.",
            sources: "Heme iron, the most easily absorbed: meat, poultry, fish and shellfish. Non-heme iron: beans, lentils, tofu, spinach, fortified cereals and bread, nuts and dried fruit. Vitamin C in the same meal helps absorb non-heme iron.",
            notes: "Women who menstruate need more (18 mg a day, against 8 mg for men and for women over 50), and pregnancy raises needs further. Too little causes anemia. Iron supplements are dangerous to young children, so keep them out of reach.",
            upperLimit: "45 mg a day"),
        "mg": NutrientFacts(
            short: "Muscles, nerves and energy",
            role: "Magnesium helps more than 300 enzymes work. It's needed for muscle and nerve function, energy production, blood sugar and blood pressure control, and building bone, DNA and protein.",
            sources: "Pumpkin seeds, almonds, cashews, spinach, black beans, edamame, whole grains, potatoes, yogurt, salmon and dark chocolate.",
            notes: "Many people get less than recommended from food. Too much from supplements or laxatives can cause diarrhea; the upper limit applies to supplements, not food.",
            upperLimit: "350 mg a day from supplements"),
        "ph": NutrientFacts(
            short: "Bones and stored energy",
            role: "Phosphorus works with calcium to build bones and teeth. It's part of ATP, the molecule cells use to store energy, and of DNA and every cell membrane.",
            sources: "Dairy, meat, poultry, fish, eggs, beans, lentils, nuts, seeds and whole grains. It's also added as phosphate to many processed foods and colas.",
            notes: "Deficiency is rare. People with kidney disease may need to limit it, so check with your doctor.",
            upperLimit: "4,000 mg a day (up to age 70), 3,000 mg (71 and over)"),
        "k": NutrientFacts(
            short: "Fluid balance, heart and muscles",
            role: "Potassium keeps fluid balanced inside cells and helps nerves fire and muscles contract, including the heart. Getting enough helps offset sodium's effect on blood pressure.",
            sources: "Potatoes, beans, lentils, dried apricots, bananas, oranges, spinach, squash, yogurt, milk, salmon and chicken.",
            notes: "Most people get less than the adequate intake: 3,400 mg a day for men and 2,600 mg for women. People with kidney disease or on some blood pressure medicines may need to limit it; ask your doctor before using salt substitutes or supplements.",
            upperLimit: nil),
        "zn": NutrientFacts(
            short: "Immunity and healing",
            role: "Zinc helps the immune system fight infection and wounds heal, and is needed to make proteins and DNA. It also supports growth and the senses of taste and smell.",
            sources: "Oysters, beef, crab, pork, chicken, beans, chickpeas, pumpkin seeds, cashews, whole grains, fortified cereals, yogurt and cheese.",
            notes: "Phytates in whole grains and legumes reduce how much is absorbed, so people who eat mostly plant foods may need more. Too much over time can cause copper deficiency.",
            upperLimit: "40 mg a day"),
        "se": NutrientFacts(
            short: "Thyroid and cell protection",
            role: "Selenium is part of proteins that help make thyroid hormones, protect cells from oxidative damage, make DNA and support reproduction.",
            sources: "Brazil nuts (one or two can exceed a day's need), fish and shellfish, meat, poultry, eggs, brown rice, whole grains and beans.",
            notes: "How much plant foods carry depends on the soil they grew in. Too much can cause brittle hair and nails, garlic-smelling breath and nerve problems.",
            upperLimit: "400 mcg a day"),
        "cu": NutrientFacts(
            short: "Red blood cells and energy",
            role: "Copper works with iron to make red blood cells, and helps produce energy, build connective tissue and keep the nerves and immune system working.",
            sources: "Shellfish, organ meats such as liver, nuts, seeds, whole grains, beans, potatoes, mushrooms, dark leafy greens and dark chocolate.",
            notes: "Deficiency is rare but can follow long-term high-dose zinc supplements. Too much can damage the liver.",
            upperLimit: "10 mg a day"),
        "mn": NutrientFacts(
            short: "Bones and metabolism",
            role: "Manganese is part of enzymes that help build bone, process carbohydrates, amino acids and cholesterol, and protect cells from oxidative damage.",
            sources: "Whole grains, brown rice, oats, nuts, beans, leafy greens, pineapple, tea and mussels.",
            notes: "Deficiency is rare. Too much, usually from breathing it in at work or from contaminated water, can affect the nervous system.",
            upperLimit: "11 mg a day"),
        "iod": NutrientFacts(
            short: "Makes thyroid hormones",
            role: "Iodine is needed to make thyroid hormones, which control metabolism, and for the brain and bones to develop normally in pregnancy and infancy.",
            sources: "Iodized salt, seaweed, fish, shellfish, milk, yogurt, cheese and eggs.",
            notes: "Many plant milks and sea salts carry little iodine, so people who avoid dairy and fish may need iodized salt or a supplement. Pregnancy and breastfeeding raise needs. Both too little and too much can upset the thyroid.",
            upperLimit: "1,100 mcg a day"),
    ]
}

// MARK: - Card

/// The Guide card's face: three nutrients with what each does. Today's three lowest once something is logged (the
/// ones most worth reading about), otherwise three to start with.
struct GuideFactsList: View {
    let items: [NutrientInfo]

    private var logged: Bool { items.contains { $0.current > 0 } }

    private var picks: [NutrientInfo] {
        let explained = items.filter { NutrientGuide.facts(for: $0.id) != nil && $0.group != .macros }
        if logged { return Array(explained.sorted { $0.share < $1.share }.prefix(3)) }
        return ["fe", "vd", "mg"].compactMap { id in explained.first { $0.id == id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(logged ? "Lowest today" : "A few to start with")
                .font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                .foregroundColor(.white.opacity(0.75))
            ForEach(picks) { n in
                VStack(alignment: .leading, spacing: 3) {
                    Text(n.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(.white)
                    Text(NutrientGuide.facts(for: n.id)?.short ?? "")
                        .font(.ui(size: 14)).foregroundColor(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sheet

/// The Guide in full: Vitamins, Minerals or Macros, each nutrient a row with today's amount against your target.
/// Tap one for what it does in the body, where it's found, its upper limit, things to know, and today's sources.
struct NutrientGuideSheet: View {
    let items: [NutrientInfo]
    let meals: [MealEntry]
    @State private var group: NutrientGroup = .vitamins
    @State private var expanded: Set<String> = []

    private let groups: [(NutrientGroup, String)] = [(.vitamins, "Vitamins"), (.minerals, "Minerals"), (.macros, "Macros")]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Group", selection: $group) {
                ForEach(groups, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    ForEach(items.filter { $0.group == group && NutrientGuide.facts(for: $0.id) != nil }) { n in
                        row(n)
                    }
                    Text(NutrientGuide.footnote)
                        .font(.ui(size: 12)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
                .padding(.bottom, 30)
            }
        }
    }

    private func row(_ n: NutrientInfo) -> some View {
        let facts = NutrientGuide.facts(for: n.id)
        let open = expanded.contains(n.id)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.selection()
                withAnimation(Motion.page) {
                    if open { expanded.remove(n.id) } else { expanded.insert(n.id) }
                }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(n.name).font(.ui(size: 17, weight: .semibold)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Text(facts?.short ?? "").font(.ui(size: 14)).foregroundColor(.white.opacity(0.75))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(NutrientRow.dec(n.current)) \(n.unit)")
                            .font(.ui(size: 15, weight: .semibold)).foregroundColor(.white).monospacedDigit()
                        Text("today").font(.ui(size: 12)).foregroundColor(.white.opacity(0.6))
                    }
                    Image(systemName: "chevron.down")
                        .font(.ui(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.6))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(n.name): \(facts?.short ?? "")")
            .accessibilityValue("\(NutrientRow.dec(n.current)) \(n.unit) today")
            .accessibilityHint(open ? "Hides the details" : "Shows what it does in the body")
            .accessibilityAddTraits(.isButton)

            if open, let facts {
                details(n, facts)
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background { shape.fill(Color.white.opacity(0.05)) }
        .overlay { shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
        .clipShape(shape)
    }

    private func details(_ n: NutrientInfo, _ facts: NutrientFacts) -> some View {
        let sources = n.sources(in: meals)
        return VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            section("What it does", facts.role)
            section("Found in", facts.sources)
            section("Your daily target", n.goal > 0
                    ? "\(NutrientRow.dec(n.goal)) \(n.unit). Today: \(NutrientRow.dec(n.current)) \(n.unit) (\(Int((n.share * 100).rounded()))%)."
                    : "No target set.")
            section("Upper limit", facts.upperLimit ?? "None set.")
            section("Good to know", facts.notes)
            if !sources.isEmpty {
                section("Where today's came from", sources.prefix(5)
                    .map { "\($0.name) \(NutrientRow.dec($0.amount)) \(n.unit)" }.joined(separator: " · "))
            }
        }
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.7))
                .accessibilityAddTraits(.isHeader)
            Text(text).font(.ui(size: 15)).foregroundColor(.white.opacity(0.9)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
