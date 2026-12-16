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
                self.isAuthenticated = account
                if account { self.setGuest(false) }
            }
        }
    }
    
    /// Google sign-in. Off while the Google Cloud OAuth client behind it is missing (Google answers "deleted_client"):
    /// turn back on once a new client's ID and secret are in Supabase › Authentication › Providers › Google.
    static let googleSignInAvailable = false

    /// The shortest password the server accepts (Supabase › Authentication › Policies).
    static let minimumPasswordLength = 6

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
        if text.contains("password should be") || text.contains("weak password") {
            return "Choose a longer password (at least \(minimumPasswordLength) characters)."
        }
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
            let response = try await supabase.auth.signUp(email: email, password: password)
            print("Signed up user: \(response.user.id)")
            
            // Supabase automatically signs in after sign up if email confirmation is disabled.
            // If it requires email confirmation, the session might remain nil until confirmed.
        } catch {
            authError = Self.friendly(error)
            print("SignUp Error: \(error)")
        }
        isLoading = false
    }
    
    func signIn(email: String, password: String) async {
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        if let problem = Self.problem(email: email, password: password, signingUp: false) { authError = problem; return }
        isLoading = true
        authError = nil
        do {
            let session = try await supabase.auth.signIn(email: email, password: password)
            print("Signed in user: \(session.user.id)")
        } catch {
            authError = Self.friendly(error)
            print("SignIn Error: \(error)")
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
            
            print("Successfully signed in with Apple via native sheet.")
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
        guard trimmed.contains("@"), trimmed.contains(".") else { return "Enter a valid email address." }
        do {
            _ = try await supabase.auth.update(user: UserAttributes(email: trimmed))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Permanently deletes the account on the server, then clears local state. App Store subscriptions are cancelled by the user in Apple ID settings.
    /// Returns an error message, or nil on success.
    func deleteAccount() async -> String? {
        do {
            try await supabase.functions.invoke("delete-account")
        } catch {
            return "Couldn't delete your account. Check your connection and try again."
        }
        try? await supabase.auth.signOut()
        UserDefaults.standard.removeObject(forKey: "hasCompletedOnboarding")
        UserDefaults.standard.removeObject(forKey: "accountDisplayName")
        SubscriptionManager.shared.clearOnSignOut()
        SocialService.shared.reset()
        return nil
    }

    func signOut() async {
        // A guest has no session; just return to the login screen and keep their local data.
        if isGuest {
            setGuest(false)
            return
        }
        do {
            try await supabase.auth.signOut()
            
            // Wipe user defaults so the next user starts fresh
            UserDefaults.standard.removeObject(forKey: "hasCompletedOnboarding")
            SubscriptionManager.shared.clearOnSignOut()
            SocialService.shared.reset()
            UserDefaults.standard.removeObject(forKey: "accountDisplayName")
            
        } catch {
            print("SignOut Error: \(error)")
        }
    }
}
