import AuthenticationServices
import Foundation
import Supabase
import Combine
import UIKit

let supabase = SupabaseClient(
    supabaseURL: AppConstants.supabaseURL,
    supabaseKey: AppConstants.supabaseAnonKey
)

@MainActor
class AuthManager: ObservableObject {
    static let shared = AuthManager()
    
    @Published var isAuthenticated = false
    @Published var isLoading = false
    @Published var authError: String?
    /// Good news for the sign-in screen (e.g. "we've sent a reset link"), shown instead of an error.
    @Published var authNotice: String?
    /// True after a password-reset link signs you in: the app asks for a new password.
    @Published var recoveringPassword = false
    /// Skipped login: the app runs on local data only, with no account behind it.
    @Published private(set) var isGuest = UserDefaults.standard.bool(forKey: "isGuest")
    
    private var authStateListener: Task<Void, Never>?
    
    init() {
        startListeningToAuthState()
    }
    
    private func startListeningToAuthState() {
        Task {
            for await (_, session) in supabase.auth.authStateChanges {
                // An anonymous session (a guest using AI) isn't an account: they stay a guest.
                let account = session.map { !$0.user.isAnonymous } ?? false
                // Before any screen shows: this account's own data on this phone.
                if account, let id = session?.user.id { LocalStore.shared.adopt(id.uuidString) }
                self.isAuthenticated = account
                if account { self.setGuest(false) }
            }
        }
    }
    
    /// Google sign-in. Off while the Google Cloud OAuth client behind it is missing (Google answers "deleted_client"):
    /// turn back on once a new client's ID and secret are in Supabase › Authentication › Providers › Google.
    static let googleSignInAvailable = false

    /// The shortest password for a new account or a reset (existing shorter ones still sign in).
    static let minimumPasswordLength = 8

    /// A problem with what was typed, before anything is sent; nil when it looks fine.
    static func problem(email: String, password: String, signingUp: Bool) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces)
        if e.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) == nil {
            return "Enter a valid email address."
        }
        if signingUp && password.count < minimumPasswordLength {
            return "Use at least \(minimumPasswordLength) characters for your password."
        }
        return nil
    }

    /// What went wrong, in plain words (the server's own wording is terse).
    static func friendly(_ error: Error) -> String {
        let text = "\(error.localizedDescription) \(error)".lowercased()
        if text.contains("invalid login credentials") { return "That email and password don't match. Check them and try again." }
        if text.contains("already registered") || text.contains("already been registered") {
            return "There's already an account with that email. Tap Log in instead."
        }
        if text.contains("email not confirmed") { return "Confirm your email first: open the link we sent you." }
        if text.contains("different from the old") { return "Choose a password you haven't used here before." }
        if text.contains("password should be") || text.contains("weak password") {
            return "Choose a longer password (at least \(minimumPasswordLength) characters)."
        }
        if text.contains("email_address_not_authorized") || text.contains("not authorized") {
            return "Password emails can't be sent to that address yet. Try again later."
        }
        if text.contains("email_address_invalid") || (text.contains("email address") && text.contains("invalid")) {
            return "Enter a valid email address."
        }
        if text.contains("expired") || text.contains("invalid flow state") || text.contains("code verifier") {
            return "That link has expired or was already used. Ask for a new one."
        }
        if text.contains("email rate limit") { return "Too many emails sent. Wait an hour and try again." }
        if text.contains("rate limit") || text.contains("too many") { return "Too many tries. Wait a minute and try again." }
        if text.contains("offline") || text.contains("network") || text.contains("could not connect")
            || text.contains("timed out") || (error as NSError).domain == NSURLErrorDomain {
            return "No connection. Check your internet and try again."
        }
        return "Couldn't sign in. Try again."
    }

    func signUp(email: String, password: String) async {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        if let problem = Self.problem(email: email, password: password, signingUp: true) { authError = problem; return }
        isLoading = true
        authError = nil
        do {
            let response = try await supabase.auth.signUp(email: email, password: password, redirectTo: Self.callbackURL)
            // With email confirmation on there's no session until the link is opened.
            if response.session == nil {
                authNotice = "Almost there: open the link we sent to \(email) on this iPhone to finish."
            }
        } catch {
            authError = Self.friendly(error)
        }
        isLoading = false
    }
    
    func signIn(email: String, password: String) async {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        if let problem = Self.problem(email: email, password: password, signingUp: false) { authError = problem; return }
        isLoading = true
        authError = nil
        do {
            _ = try await supabase.auth.signIn(email: email, password: password)
        } catch {
            authError = Self.friendly(error)
        }
        isLoading = false
    }
    
    func signInWithApple() async {
        isLoading = true
        authError = nil
        do {
            let appleSignInManager = AppleSignInManager()
            let result = try await appleSignInManager.startSignIn()
            
            // Result is "idToken|nonce"
            let components = result.components(separatedBy: "|")
            guard components.count == 2 else {
                throw NSError(domain: "AppleSignIn", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid token result format."])
            }
            
            let idToken = components[0]
            let nonce = components[1]
            
            _ = try await supabase.auth.signInWithIdToken(
                credentials: .init(provider: .apple, idToken: idToken, nonce: nonce)
            )
            // Apple gives the name only the first time, and not in the token: keep it on the account, where the
            // profile reads it ("full_name"), so the person is never asked for it again.
            if let name = appleSignInManager.fullName {
                _ = try? await supabase.auth.update(user: UserAttributes(data: ["full_name": .string(name)]))
            }
            
        } catch let error as ASAuthorizationError where error.code == .canceled {
            authError = nil   // user closed the sheet
        } catch let error as ASAuthorizationError {
            authError = "Apple sign-in couldn't start. Make sure you're signed in to an Apple Account in Settings."
            print("Apple SignIn Error: \(error)")
        } catch {
            authError = error.localizedDescription
            print("Apple SignIn Error: \(error)")
        }
        isLoading = false
    }
    
    func signInWithGoogle() async {
        isLoading = true
        authError = nil
        do {
            // Presents an ASWebAuthenticationSession and exchanges the callback for a session,
            // so the auth state listener fires as soon as the user finishes in the sheet.
            try await supabase.auth.signInWithOAuth(
                provider: .google,
                redirectTo: URL(string: "com.omsilwal.NutriCorePrimal://login-callback")
            )
        } catch {
            // Cancelling the sheet is not an error worth surfacing.
            if (error as NSError).code != 1 {
                authError = error.localizedDescription
            }
            print("Google SignIn Error: \(error)")
        }
        isLoading = false
    }

    /// A Supabase session for calls that need one (AI). Signed-in accounts already have it; a guest gets an anonymous
    /// account the first time, so the server can still apply limits per person. False when neither works.
    /// Concurrent callers (several food searches at once) share one sign-in, so a guest never gets two accounts.
    func ensureSession() async -> Bool {
        if supabase.auth.currentSession != nil { return true }
        guard isGuest else { return false }
        if let pending = anonymousSignIn { return await pending.value }
        let task = Task { @MainActor () -> Bool in
            defer { self.anonymousSignIn = nil }
            do {
                _ = try await supabase.auth.signInAnonymously()
                return true
            } catch {
                print("Anonymous sign-in failed: \(error)")
                return false
            }
        }
        anonymousSignIn = task
        return await task.value
    }
    private var anonymousSignIn: Task<Bool, Never>?

    func continueAsGuest() {
        authError = nil
        LocalStore.shared.adopt(LocalStore.guest)
        setGuest(true)
    }

    /// Set when a guest taps "Not now" on the paywall; cleared whenever guest mode starts or ends.
    static let guestDismissedPaywallKey = "guestDismissedPaywall"

    private func setGuest(_ value: Bool) {
        if value != isGuest { UserDefaults.standard.removeObject(forKey: Self.guestDismissedPaywallKey) }
        isGuest = value
        UserDefaults.standard.set(value, forKey: "isGuest")
    }

    var currentEmail: String? { supabase.auth.currentUser?.email }

    /// Starts an email change; Supabase emails a confirmation link to the new address.
    /// Returns an error message, or nil on success.
    func updateEmail(_ email: String) async -> String? {
        let trimmed = email.trimmingCharacters(in: .whitespaces).lowercased()
        if let problem = Self.problem(email: trimmed, password: "", signingUp: false) { return problem }
        do {
            _ = try await supabase.auth.update(user: UserAttributes(email: trimmed))
            return nil
        } catch {
            return Self.friendly(error).replacingOccurrences(of: "Couldn't sign in.", with: "Couldn't change your email.")
        }
    }

    /// Permanently deletes the account on the server, then clears local state. App Store subscriptions are cancelled by the user in Apple ID settings.
    /// Returns an error message, or nil on success.
    func deleteAccount() async -> String? {
        // A guest has an anonymous account only once they've used AI or online search.
        if supabase.auth.currentSession != nil {
            do {
                try await supabase.functions.invoke("delete-account")
            } catch {
                return isGuest ? "Couldn't erase your data. Check your connection and try again."
                    : "Couldn't delete your account. Check your connection and try again."
            }
        }
        LocalStore.shared.eraseCurrent()
        try? await supabase.auth.signOut(scope: .local)
        setGuest(false)
        SubscriptionManager.shared.clearOnSignOut()
        SocialService.shared.reset()
        return nil
    }

    // MARK: - Forgot password

    /// Where the emailed reset link sends you back: the app's own sign-in link (already allowed by the server).
    static let callbackURL = URL(string: "com.omsilwal.NutriCorePrimal://login-callback")!
    private static let pendingResetKey = "pendingPasswordReset"

    /// Emails a reset link. Says the same thing whether or not the account exists, so the screen can't be
    /// used to find out who has one.
    func sendPasswordReset(email: String) async {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        authNotice = nil
        if email.isEmpty { authError = "Type your email above, then tap Forgot password."; return }
        if let problem = Self.problem(email: email, password: "", signingUp: false) { authError = problem; return }
        isLoading = true
        authError = nil
        defer { isLoading = false }
        do {
            try await supabase.auth.resetPasswordForEmail(email, redirectTo: Self.callbackURL)
            UserDefaults.standard.set(["email": email, "at": Date().timeIntervalSince1970], forKey: Self.pendingResetKey)
            authNotice = "If there's an account for \(email), a reset link is on its way. Open it on this iPhone."
        } catch {
            authError = Self.friendly(error)
        }
    }

    /// A link opened the app (sign-in return or password reset): sign in from it, and ask for a new password
    /// when it was a reset.
    func handle(url: URL) async {
        do {
            let session = try await supabase.auth.session(from: url)
            if Self.isRecovery(accessToken: session.accessToken) || consumePendingReset(for: session.user.email) {
                recoveringPassword = true
            }
        } catch {
            if url.absoluteString.contains("error") || url.absoluteString.contains("code=") {
                ToastCenter.shared.show(Self.friendly(error))
            }
        }
    }

    /// The server marks a session that came from a reset link with the "recovery" sign-in method.
    nonisolated static func isRecovery(accessToken: String) -> Bool {
        let parts = accessToken.split(separator: ".")
        guard parts.count == 3 else { return false }
        var body = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard let data = Data(base64Encoded: body),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let amr = claims["amr"] as? [[String: Any]] else { return false }
        return amr.contains { ($0["method"] as? String) == "recovery" }
    }

    /// Backup for isRecovery: a reset was asked for on this phone, for this email, within the hour.
    private func consumePendingReset(for email: String?) -> Bool {
        guard let pending = UserDefaults.standard.dictionary(forKey: Self.pendingResetKey) else { return false }
        UserDefaults.standard.removeObject(forKey: Self.pendingResetKey)
        let at = pending["at"] as? Double ?? 0
        return (pending["email"] as? String) == email?.lowercased() && Date().timeIntervalSince1970 - at < 3600
    }

    /// Saves the new password chosen after a reset link. Returns true when it worked.
    func setNewPassword(_ password: String) async -> Bool {
        guard password.count >= Self.minimumPasswordLength else {
            authError = "Use at least \(Self.minimumPasswordLength) characters for your password."
            return false
        }
        isLoading = true
        authError = nil
        defer { isLoading = false }
        do {
            try await supabase.auth.update(user: UserAttributes(password: password))
            recoveringPassword = false
            return true
        } catch {
            authError = Self.friendly(error)
            return false
        }
    }

    func signOut() async {
        // A guest has no session; just return to the login screen and keep their local data.
        if isGuest {
            setGuest(false)
            return
        }
        // Their meals stay on this phone in their own store (see LocalStore), out of the next account's sight.
        do {
            try await supabase.auth.signOut()
        } catch {
            // Offline, the server can't be told, but this phone can still forget the sign-in.
            try? await supabase.auth.signOut(scope: .local)
        }
        guard supabase.auth.currentSession == nil else {
            ToastCenter.shared.show("Couldn't sign out. Try again.")
            return
        }
        SubscriptionManager.shared.clearOnSignOut()
        SocialService.shared.reset()
        AskChat.shared.clear()
    }
}
