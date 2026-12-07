import Foundation

/// The app's side of the server's rules for what people share (supabase/migrations/*_hardening.sql), so a name or
/// meal is cleaned and checked here first and the person sees a clear message instead of a failed save.
enum SocialRules {
    static let maxDisplayName = 40
    static let maxBio = 160
    static let maxFoodName = 120
    static let maxSource = 40

    /// Control characters, zero-width characters, direction overrides and byte-order marks: hidden text that can
    /// disguise a name (an "Alice" that reads backwards, two lookalike usernames).
    private static let hidden = try! NSRegularExpression(
        pattern: "[\\u0000-\\u001F\\u007F\\u200B-\\u200F\\u202A-\\u202E\\u2060-\\u2064\\uFEFF]")

    /// `text` without hidden characters, with runs of spaces collapsed and the ends trimmed.
    static func plain(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let stripped = hidden.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        return stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Only avatars from our own storage, in that person's own folder, are ever loaded: a profile can't make
    /// everyone who views it fetch some other server (which would see their address) or an enormous file.
    static func isOwnAvatar(_ url: URL, base: URL = AppConstants.supabaseURL) -> Bool {
        guard url.scheme == "https", url.host?.lowercased() == base.host?.lowercased(), url.port == nil,
              url.user == nil, url.fragment == nil else { return false }
        let parts = url.path.split(separator: "/")
        // storage / v1 / object / public / avatars / <uuid> / avatar.jpg
        guard parts.count == 7, parts[0...4].joined(separator: "/") == "storage/v1/object/public/avatars",
              UUID(uuidString: String(parts[5])) != nil, parts[6] == "avatar.jpg" else { return false }
        return url.query.map { $0.range(of: "^v=[0-9]{1,12}$", options: .regularExpression) != nil } ?? true
    }

    /// A meal as it may be shared: cleaned name and values inside the server's limits.
    static func shareable(_ meal: SharedMeal) -> SharedMeal {
        var m = meal
        let name = String(plain(m.foodName).prefix(maxFoodName))
        m.foodName = name.isEmpty ? "Food" : name
        m.source = String(plain(m.source).prefix(maxSource))
        m.calories = min(max(m.calories, 0), 20_000)
        m.protein = min(max(m.protein, 0), 5_000)
        m.carbohydrates = min(max(m.carbohydrates, 0), 5_000)
        m.totalFat = min(max(m.totalFat, 0), 5_000)
        m.servingSize = min(max(m.servingSize, 0), 10_000)
        return m
    }
}

/// Why someone is being reported (the server accepts exactly these).
enum ReportReason: String, CaseIterable, Identifiable {
    case spam, harassment, inappropriate, impersonation, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .spam: "Spam"
        case .harassment: "Harassment or bullying"
        case .inappropriate: "Inappropriate name, photo or bio"
        case .impersonation: "Pretending to be someone else"
        case .other: "Something else"
        }
    }
}
