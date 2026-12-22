import Foundation
import Supabase

/// The app's only way to reach the AI: the `ai` Supabase Edge Function, which holds the Claude API key, checks the
/// account and its Pro subscription with Apple, enforces every rate limit, screens questions, and calls Claude
/// (Sonnet 5.5 for photos). Nothing here can raise a limit — the server decides; the app only shows what it's told.
enum VitalisAI {
    /// What went wrong, in words the person can act on (from the server's `message`).
    struct Failure: LocalizedError, Equatable {
        /// invalid | unauthorized | pro_required | too_large | off_topic | crisis | no_food | quota | slow_down | busy | error
        let code: String
        let message: String
        var remaining: Int? = nil
        var errorDescription: String? { message }
    }

    struct ScanResult: Decodable {
        let items: [PhotoMeal.Item]
        /// The whole photo's name and kind (sent by the server from its December 2026 update; nil before).
        var mealName: String? = nil
        var photoKind: String? = nil
        /// Photo scans left today on this plan.
        let remaining: Int
        let plan: String
    }

    struct AskResult: Decodable {
        let answer: String
        let remaining: Int
    }

    /// One logged meal as the server accepts it: no ids, photos or free text beyond the food's name.
    struct LoggedFood: Encodable {
        let name: String
        let grams: Double
        let kcal: Double
        let daysAgo: Int
        let nutrients: [String: Double]
    }

    /// `depth` is omitted when nil (photos from the library, phones without a depth camera); `stream` asks for the
    /// foods one by one as the model writes them (`scanStreamed`).
    struct ScanBody: Encodable {
        var action = "scan"; let image: String; var depth: DepthMeasure.Info? = nil; var stream: Bool? = nil
        var plateCm: Double? = PlateSize.current
        let entitlement: String?
        /// Only during a billing grace period; omitted from the request when nil.
        var renewal: String? = nil
    }

    /// One line of a streamed scan: the meal's name, one food, the finished reply, or what went wrong.
    struct StreamLine: Decodable {
        struct Meal: Decodable { let mealName: String; let photoKind: String }
        var meal: Meal? = nil
        var item: PhotoMeal.Item? = nil
        var done: ScanResult? = nil
        var error: String? = nil
        var message: String? = nil
    }
    /// One earlier message of an Ask chat (oldest first), so a follow-up like "and yesterday?" makes sense.
    struct Turn: Encodable, Equatable {
        let role: String   // "user" | "assistant"
        let text: String
    }

    /// Whether Ask sends the conversation so far, so a follow-up question makes sense. The `ai` function accepts it
    /// from its December 2026 update on.
    static let sendsConversation = true

    private struct AskBody: Encodable {
        let action = "ask"; let question: String; let log: [LoggedFood]; let entitlement: String?
        let renewal: String?
        /// Omitted from the request when nil.
        let history: [Turn]?
    }
    private struct ErrorBody: Decodable { let error: String; let message: String; let remaining: Int? }

    static let maxQuestionLength = 200

    static func scan(jpeg: Data) async throws -> ScanResult {
        try await scan(jpeg: jpeg, entitlement: await SubscriptionManager.shared.entitlementJWS())
    }

    /// With the subscription proof already in hand (fetched while the photo was being shrunk).
    static func scan(jpeg: Data, depth: DepthMeasure.Info? = nil, entitlement: String?) async throws -> ScanResult {
        try await call(ScanBody(image: jpeg.base64EncodedString(), depth: depth, entitlement: entitlement,
                                renewal: await SubscriptionManager.shared.graceRenewalJWS))
    }

    /// The `ai` function's address, and one connection kept open to it: `warmUp` opens it (and wakes the function)
    /// while the camera is up, so the photo doesn't wait for a new connection or a cold start.
    static let functionURL = AppConstants.supabaseURL.appendingPathComponent("functions/v1/ai")
    private static let connection: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 90
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()
    @MainActor private static var lastWarmUp = Date.distantPast

    /// Opens the connection and wakes the function, at most once a minute. Only with a session already there: opening
    /// the camera mustn't create a guest account. Also refreshes an expired sign-in now rather than after the shutter.
    @MainActor static func warmUp() {
        guard supabase.auth.currentSession != nil, Date().timeIntervalSince(lastWarmUp) > 60 else { return }
        lastWarmUp = Date()
        Task.detached(priority: .utility) {
            guard let token = try? await supabase.auth.session.accessToken else { return }
            var request = URLRequest(url: functionURL)
            request.httpMethod = "GET"   // the function answers 405 straight away: no model, no limits
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(AppConstants.supabaseAnonKey, forHTTPHeaderField: "apikey")
            _ = try? await connection.data(for: request)
        }
    }

    /// A photo scan that reports each food as the model writes it (`onMeal` once, `onItem` per food), then returns the
    /// finished, checked reply — the one to log. Errors arrive as `Failure`, as from `scan`.
    static func scanStreamed(jpeg: Data, depth: DepthMeasure.Info? = nil, entitlement: String?,
                             onMeal: @escaping @MainActor (String) -> Void,
                             onItem: @escaping @MainActor (PhotoMeal.Item) -> Void) async throws -> ScanResult {
        guard await AuthManager.shared.ensureSession(), let token = try? await supabase.auth.session.accessToken else {
            throw Failure(code: "unauthorized", message: "Sign in to use AI features.")
        }
        var request = URLRequest(url: functionURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConstants.supabaseAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/x-ndjson", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(
            ScanBody(image: jpeg.base64EncodedString(), depth: depth, stream: true, entitlement: entitlement,
                     renewal: await SubscriptionManager.shared.graceRenewalJWS))

        let offline = Failure(code: "error", message: "Couldn't reach Avalon. Check your connection and try again.")
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await connection.bytes(for: request) } catch { throw offline }
        guard let http = response as? HTTPURLResponse else { throw offline }
        if !(200..<300).contains(http.statusCode) {
            // Refused before the model ran (limits, sign-in, a bad photo): an ordinary JSON error.
            var data = Data()
            do { for try await byte in bytes { data.append(byte); if data.count > 64_000 { break } } } catch {}
            if let e = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                throw Failure(code: e.error, message: e.message, remaining: e.remaining)
            }
            throw Failure(code: "error", message: http.statusCode == 401 ? "Sign in to use AI features." : "That didn't work. Try again.")
        }
        do {
            for try await line in bytes.lines {
                guard let parsed = try? JSONDecoder().decode(StreamLine.self, from: Data(line.utf8)) else { continue }
                if let meal = parsed.meal { await onMeal(meal.mealName) }
                if let item = parsed.item { await onItem(item) }
                if let done = parsed.done { return done }
                if let code = parsed.error {
                    throw Failure(code: code, message: parsed.message ?? "That didn't work. Try again.")
                }
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw offline
        }
        throw Failure(code: "error", message: "That didn't work. Try again.")
    }

    static func ask(_ question: String, meals: [MealEntry], history: [Turn] = []) async throws -> AskResult {
        let trimmed = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxQuestionLength))
        let turns = sendsConversation && !history.isEmpty
            ? Array(history.suffix(6)).map { Turn(role: $0.role, text: String($0.text.prefix(1000))) } : nil
        let body = AskBody(question: trimmed, log: logged(meals), entitlement: await SubscriptionManager.shared.entitlementJWS(),
                           renewal: await SubscriptionManager.shared.graceRenewalJWS,
                           history: turns)
        return try await call(body)
    }

    /// The last 30 days, newest first, at most 40 foods, with the nutrients Ask can talk about.
    static func logged(_ meals: [MealEntry], now: Date = .now) -> [LoggedFood] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return meals.sorted { $0.date > $1.date }.prefix(40).compactMap { m in
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: m.date), to: today).day ?? 0
            guard (0...30).contains(days) else { return nil }
            let all: [String: Double] = [
                "protein": m.protein, "fat": m.totalFat, "carbs": m.carbohydrates, "fiber": m.fiber,
                "iron": m.iron, "zinc": m.zinc, "b12": m.vitaminB12, "vitA": m.vitaminA, "vitD": m.vitaminD,
                "folate": m.folate, "choline": m.choline, "omega3": m.omega3,
            ]
            return LoggedFood(name: String(m.foodName.prefix(60)), grams: m.servingSize, kcal: m.calories, daysAgo: days,
                              nutrients: all.filter { $0.value > 0 }.mapValues { ($0 * 10).rounded() / 10 })
        }
    }

    private static func call<Body: Encodable, Result: Decodable>(_ body: Body) async throws -> Result {
        guard await AuthManager.shared.ensureSession() else {
            throw Failure(code: "unauthorized", message: "Sign in to use AI features.")
        }
        do {
            return try await supabase.functions.invoke("ai", options: FunctionInvokeOptions(body: body))
        } catch FunctionsError.httpError(let code, let data) {
            if let e = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                throw Failure(code: e.error, message: e.message, remaining: e.remaining)
            }
            throw Failure(code: "error", message: code == 401 ? "Sign in to use AI features." : "That didn't work. Try again.")
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(code: "error", message: "Couldn't reach Avalon. Check your connection and try again.")
        }
    }
}
