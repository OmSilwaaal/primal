import Foundation

/// One message in the Ask chat.
struct AskMessage: Identifiable, Equatable {
    enum Kind: Equatable {
        case question
        case answer
        /// Ranked on the phone from the person's own log: instant and free.
        case ranking(title: String, rows: [RankRow])
        /// Something went wrong; the text says what.
        case problem
        /// Answering needs Vitalis Pro.
        case proRequired
    }
    struct RankRow: Equatable { let food: String; let amount: String }

    let id = UUID()
    let kind: Kind
    let text: String
}

/// The Ask conversation. It lasts for the session, so closing Ask and opening it again picks up where you were.
@MainActor
final class AskChat: ObservableObject {
    static let shared = AskChat()
    private init() {}

    @Published private(set) var messages: [AskMessage] = []
    @Published private(set) var thinking = false
    /// The server's latest word on questions left today.
    @Published private(set) var questionsLeft: Int?

    /// Things worth asking, shown before the first question.
    static let suggestions = [
        "What did I eat yesterday?",
        "How was my protein this week?",
        "Which of my foods has the most iron?",
        "What does magnesium do?",
    ]

    /// Goes up when the chat is cleared, so an answer still on its way to the old one is dropped.
    private var conversation = 0

    func clear() {
        conversation += 1
        messages = []
        thinking = false
        questionsLeft = nil
    }

    /// Asks `text`. With Vitalis Pro it goes to the AI with the meal log (and, once the server accepts it, the
    /// conversation so far). Without Pro, a question that names a nutrient is still answered here on the phone
    /// from the log; anything else says Ask is part of Pro.
    func send(_ text: String, meals: [MealEntry], isPro: Bool) async {
        let question = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(VitalisAI.maxQuestionLength))
        guard question.count >= 3, !thinking else { return }
        let history = turns()
        messages.append(AskMessage(kind: .question, text: question))

        if !isPro {
            if let ranking = NutrientRanking.answer(question, meals: meals) {
                messages.append(ranking)
            } else {
                messages.append(AskMessage(kind: .proRequired,
                                           text: "Answers to any question about food and your meals are part of Avalon Pro. "
                                               + "Without it you can still ask which of your foods has the most of a nutrient."))
            }
            return
        }

        thinking = true
        let current = conversation
        defer { if conversation == current { thinking = false } }
        do {
            let reply = try await VitalisAI.ask(question, meals: meals, history: history)
            guard conversation == current else { return }
            messages.append(AskMessage(kind: .answer, text: reply.answer))
            questionsLeft = reply.remaining
        } catch let failure as VitalisAI.Failure {
            guard conversation == current else { return }
            if let left = failure.remaining { questionsLeft = left }
            if failure.code == "pro_required" {
                // Demo: the app shows Pro, but the server only counts a subscription Apple confirms, so a paywall
                // here would contradict the rest of the app. Say what's needed instead.
                messages.append(SubscriptionManager.demoAlwaysPro
                    ? AskMessage(kind: .problem, text: "Demo mode: the server hasn't confirmed an Avalon Pro subscription, "
                                 + "so Ask can't answer yet. Raise AI_ASK_FREE_PER_DAY on the server (and AI_ASK_GUEST_PER_DAY for guests) to try it.")
                    : AskMessage(kind: .proRequired, text: failure.message))
            } else if let ranking = NutrientRanking.answer(question, meals: meals) {
                // The AI couldn't answer, but the log can.
                messages.append(ranking)
            } else {
                messages.append(AskMessage(kind: .problem, text: failure.message))
            }
        } catch {
            guard conversation == current else { return }
            messages.append(AskMessage(kind: .problem, text: "That didn't work. Try again."))
        }
    }

    /// The conversation so far as the server takes it: questions and the AI's answers (a ranking as its title).
    private func turns() -> [VitalisAI.Turn] {
        messages.compactMap { m in
            switch m.kind {
            case .question: VitalisAI.Turn(role: "user", text: m.text)
            case .answer: VitalisAI.Turn(role: "assistant", text: m.text)
            case .ranking(let title, let rows):
                VitalisAI.Turn(role: "assistant", text: "\(title): " + rows.map { "\($0.food) \($0.amount)" }.joined(separator: ", "))
            case .problem, .proRequired: nil
            }
        }
    }
}

/// "Which of my foods has the most iron?": ranked on the phone from the last 30 days of meals.
enum NutrientRanking {
    private static let nutrients: [(words: [String], name: String, unit: String, value: (MealEntry) -> Double)] = [
        (["iron"], "Iron", "mg", { $0.iron }),
        (["protein"], "Protein", "g", { $0.protein }),
        (["fat"], "Fat", "g", { $0.totalFat }),
        (["carb"], "Carbs", "g", { $0.carbohydrates }),
        (["fiber", "fibre"], "Fiber", "g", { $0.fiber }),
        (["calorie", "kcal", "energy"], "Energy", "kcal", { $0.calories }),
        (["vitamin a"], "Vitamin A", "mcg", { $0.vitaminA }),
        (["vitamin c"], "Vitamin C", "mg", { $0.vitaminC }),
        (["vitamin d"], "Vitamin D", "mcg", { $0.vitaminD }),
        (["vitamin e"], "Vitamin E", "mg", { $0.vitaminE }),
        (["vitamin k"], "Vitamin K", "mcg", { $0.vitaminK }),
        (["b12"], "Vitamin B12", "mcg", { $0.vitaminB12 }),
        (["folate", "b9"], "Folate", "mcg", { $0.folate }),
        (["calcium"], "Calcium", "mg", { $0.calcium }),
        (["magnesium"], "Magnesium", "mg", { $0.magnesium }),
        (["potassium"], "Potassium", "mg", { $0.potassium }),
        (["zinc"], "Zinc", "mg", { $0.zinc }),
        (["selenium"], "Selenium", "mcg", { $0.selenium }),
        (["copper"], "Copper", "mg", { $0.copper }),
        (["omega"], "Omega-3", "g", { $0.omega3 }),
        (["sodium", "salt"], "Sodium", "mg", { $0.sodium }),
    ]

    /// A ranking when the question names a nutrient, else nil.
    static func answer(_ question: String, meals: [MealEntry], now: Date = .now) -> AskMessage? {
        let q = question.lowercased()
        guard let n = nutrients.first(where: { $0.words.contains { q.contains($0) } }) else { return nil }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        var best: [String: Double] = [:]
        for meal in meals where meal.date >= cutoff {
            let name = meal.foodName.components(separatedBy: ",").first?.capitalized ?? meal.foodName
            best[name] = max(best[name] ?? 0, n.value(meal))
        }
        let top = best.filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(5)
        guard !top.isEmpty else {
            return AskMessage(kind: .answer, text: "Nothing you've logged in the last 30 days has \(n.name.lowercased()) recorded yet.")
        }
        return AskMessage(kind: .ranking(title: "Most \(n.name.lowercased()) per serving, last 30 days",
                                         rows: top.map { .init(food: $0.key, amount: "\(NutrientRow.dec($0.value)) \(n.unit)") }),
                          text: "")
    }
}
