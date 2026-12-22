import Foundation
import Supabase

// MARK: - USDA FoodData Central API Service
@MainActor
final class USDAService: ObservableObject {
    static let shared = USDAService()
    private init() {}

    /// Plain foods (USDA's reference records and Avalon's own), best first.
    @Published var results: [FoodSearchResult] = []
    /// Packaged products, one per name, best first. Shown after plain foods unless the search names a brand.
    @Published var brands: [FoodSearchResult] = []
    @Published var brandsFirst = false
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var searchTask: Task<Void, Never>?

    func search(_ query: String) {
        searchTask?.cancel()
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            results = []
            brands = []
            errorMessage = nil
            isLoading = false
            return
        }
        // Avalon's own foods are on the device: show them at once, before USDA answers.
        let local = AvalonFoods.search(query)
        if !local.isEmpty { results = local; brands = [] }

        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)  // 300ms debounce
            guard !Task.isCancelled else { return }

            await performSearch(query)
        }
    }

    private func performSearch(_ query: String) async {
        isLoading = true
        errorMessage = nil
        defer { if !Task.isCancelled { isLoading = false } }

        do {
            // Two searches at once: plain foods on their own (so packaged products can't crowd them out) and brands.
            // Brands failing alone doesn't hide the plain foods.
            let usdaQuery = FoodSearchRanking.usdaQuery(for: query)
            async let genericCall = Self.fetch(query: usdaQuery, dataTypes: ["Foundation", "SR Legacy", "Survey (FNDDS)"],
                                               pageSize: 40)
            async let brandedCall = Self.fetch(query: query, dataTypes: ["Branded"], pageSize: 30)
            let generic = try await genericCall
            let branded = (try? await brandedCall) ?? []
            guard !Task.isCancelled else { return }
            let ranked = FoodSearchRanking.rank(query: query, generic: generic, branded: branded,
                                                extras: AvalonFoods.search(query))
            results = ranked.foods
            brands = ranked.brands
            brandsFirst = ranked.brandsFirst
        } catch is CancellationError {
            // Superseded by a newer query
        } catch let error as URLError where error.code == .cancelled {
            // Superseded by a newer query
        } catch {
            guard !Task.isCancelled else { return }
            // Offline or refused: Avalon's own foods still work.
            results = AvalonFoods.search(query)
            brands = []
            if results.isEmpty { errorMessage = error is URLError ? "No connection. Check your internet and try again." : "Search isn't working right now. Try again." }
        }
    }

    /// USDA FoodData Central search, through the `food-search` Edge Function: the server holds the USDA key, checks
    /// the account (guests get an anonymous one) and rate-limits. The app never sees the key.
    nonisolated static func fetch(query: String, dataTypes: [String], pageSize: Int) async throws -> [FoodSearchResult] {
        guard await AuthManager.shared.ensureSession() else { throw SearchError(message: "Sign in to search foods.") }
        let body = SearchBody(query: String(query.prefix(200)), dataTypes: dataTypes, pageSize: pageSize)
        do {
            let response: USDASearchResponse = try await supabase.functions.invoke(
                "food-search", options: FunctionInvokeOptions(body: body))
            return response.foods
        } catch FunctionsError.httpError(_, let data) {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.message ?? "Search failed. Try again."
            throw SearchError(message: message)
        }
    }

    /// A food's household units from USDA ("medium" banana = 118 g, "large" egg = 50 g), through the same function.
    /// Empty when USDA lists none (most raw cuts), or when it can't be reached: grams and ounces always work.
    nonisolated static func portions(fdcId: Int) async -> [ServingUnit] {
        guard fdcId > 0, await AuthManager.shared.ensureSession() else { return [] }
        struct Reply: Decodable { let portions: [ServingUnit] }
        let reply: Reply? = try? await supabase.functions.invoke(
            "food-search", options: FunctionInvokeOptions(body: ["fdcId": fdcId]))
        return reply?.portions ?? []
    }

    private struct SearchBody: Encodable { let query: String; let dataTypes: [String]; let pageSize: Int }
    private struct ErrorBody: Decodable { let message: String }
    struct SearchError: LocalizedError { let message: String; var errorDescription: String? { message } }

    func clearResults() {
        searchTask?.cancel()
        results = []
        brands = []
        brandsFirst = false
        errorMessage = nil
        isLoading = false
    }
}
