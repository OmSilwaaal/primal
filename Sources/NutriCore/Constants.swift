import Foundation

// MARK: - API Configuration
// No third-party API keys live in the app. USDA food search goes through the `food-search` Edge Function and AI
// through `ai`; both keys are Supabase secrets (`supabase secrets set USDA_API_KEY=… ANTHROPIC_API_KEY=…`).
enum AppConstants {
    // MARK: - Supabase Configuration
    static let supabaseURL = URL(string: "https://ggxpqswpambvbnliopfv.supabase.co")!
    static let supabaseAnonKey = "sb_publishable_aDXvVcLHxuAt86bF5VhfcQ_IHPbKk3a"
    
    // AI (Claude Haiku 5.5) runs only on the server: the `ai` Edge Function holds the key. Never put a model key here.
}
