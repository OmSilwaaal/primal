import Foundation
import Supabase

// MARK: - USDA FoodData Central API Service
@MainActor
final class USDAService: ObservableObject {
    static let shared = USDAService()
    private init() {}

    @Published var results: [FoodSearchResult] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var searchTask: Task<Void, Never>?

    func search(_ query: String) {
        searchTask?.cancel()
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            results = []
            errorMessage = nil
            return
        }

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
            let foods = try await Self.fetch(query: query,
                                             dataTypes: ["Foundation", "SR Legacy", "Survey (FNDDS)", "Branded"],
                                             pageSize: 25)
            guard !Task.isCancelled else { return }
            results = foods
        } catch is CancellationError {
            // Superseded by a newer query
        } catch let error as URLError where error.code == .cancelled {
            // Superseded by a newer query
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            errorMessage = error.localizedDescription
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
        errorMessage = nil
        isLoading = false
    }
}
