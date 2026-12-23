import SwiftUI

/// Sign-in: the wordmark centred over the photo, three stacked capsule buttons, and a "Log in" link.
/// Email opens an inline form in the same place as the buttons.
struct OnboardingView: View {
    @StateObject private var authManager = AuthManager.shared
    @State private var emailMode = false
    @State private var isSignUp = true
    @State private var email = ""
    @State private var password = ""
    @State private var showsPassword = false
    @FocusState private var focus: Field?
    @State private var wordmarkShown = false
    @State private var showLanguages = false
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.system.rawValue

    private enum Field { case email, password, shownPassword }
    #if DEBUG
    private let debugEmail = ProcessInfo.processInfo.arguments.contains("-uiTestLoginEmail")
    #endif
    private var canSubmit: Bool { !email.isEmpty && !password.isEmpty && !authManager.isLoading }

    var body: some View {
        ZStack {
            AppBackdrop(intensity: 1)
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()

            VStack {
                HStack {
                    // Language first, so anyone can read the rest.
                    Button { showLanguages = true } label: {
                        Label((AppLanguage(rawValue: languageCode) ?? .system).nativeName, systemImage: "globe")
                            .font(.ui(size: 15)).foregroundColor(.ncPrimary.opacity(0.8))
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Language")
                    Spacer()
                    // Padding goes inside the label so the whole 44 pt area is tappable, not just the word.
                    Button { authManager.continueAsGuest() } label: {
                        Text("Skip")
                            .font(.ui(size: 15)).foregroundColor(.ncPrimary.opacity(0.8))
                            .padding(.horizontal, 20)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Use Avalon without an account")
                }
                Spacer()
            }
            .zIndex(1)

            GeometryReader { geo in
                // Scrolls only when the content is taller than the screen (large text sizes); otherwise it
                // fills the screen exactly, with the wordmark at 27% and the buttons pushed to the bottom.
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        Spacer().frame(height: geo.size.height * (emailMode ? 0.15 : 0.27))
                        wordmark
                        Spacer(minLength: 32)

                        VStack(spacing: 14) {
                            if emailMode { emailForm } else { providerButtons }
                        }
                        .disabled(authManager.isLoading)
                        .opacity(authManager.isLoading ? 0.6 : 1)

                        if !emailMode { message.padding(.top, 14) }

                        footer
                            .padding(.top, emailMode ? 12 : 28)

                        VStack(spacing: 2) {
                            Text("By continuing you agree to our")
                                .font(.ui(size: 12)).foregroundColor(.ncPrimary.opacity(0.55))
                            LegalLinks()
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                    }
                    .padding(.horizontal, 44)
                    .frame(width: geo.size.width)
                    .frame(minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .animation(Motion.small, value: emailMode)
        .onSubmit {
            if focus == .email { focus = .password } else { submit() }
        }
        .sheet(isPresented: $showLanguages) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Language").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                        Spacer()
                        Button { showLanguages = false } label: { Image(systemName: "xmark") }
                            .buttonStyle(.bentoRound)
                            .accessibilityLabel("Close")
                    }
                    LanguagePicker().bentoTile(padding: 16)
                }
                .padding(20)
            }
            .presentationDetents([.large])
            .glassSheetBackground()
            .presentationCornerRadius(Bento.radius)
        }
    }

    private var wordmark: some View {
        VStack(spacing: 22) {
            RuneReveal(width: 40, height: 52)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .padding(.bottom, 6)
            Text("AVALON")
                .font(.ui(size: 44, weight: .regular))
                .tracking(19)
                .padding(.leading, 19) // optically recentre the trailing tracking
                .foregroundColor(.ncPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text("Nutrition built on real food")
                .font(.ui(size: 11, weight: .medium)).tracking(3.6).textCase(.uppercase)
                .foregroundColor(.ncPrimary.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(3).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        // The words follow the rune as it finishes drawing.
        .opacity(wordmarkShown ? 1 : 0)
        .animation(Motion.page.delay(0.55), value: wordmarkShown)
        .onAppear {
            wordmarkShown = true
            #if DEBUG
            if debugEmail { email = "om@"; password = "123"; isSignUp = true; emailMode = true
                authManager.authError = AuthManager.problem(email: email, password: password, signingUp: true) }
            if ProcessInfo.processInfo.arguments.contains("-uiTestForgot") {
                email = "you@example.com"; isSignUp = false; emailMode = true
                authManager.authNotice = "If there's an account for you@example.com, a reset link is on its way. Open it on this iPhone."
            }
            #endif
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var providerButtons: some View {
        // Apple first: required alongside Google (App Store guideline 4.8), and the quickest for iPhone owners.
        // Built only with APPLE_SIGN_IN, which goes on with the capability in project.yml (needs a paid team).
        #if APPLE_SIGN_IN
        Button { Task { await authManager.signInWithApple() } } label: {
            AuthButtonLabel(title: "Continue with Apple") {
                Image(systemName: "applelogo").font(.ui(size: 19, weight: .medium))
            }
        }
        .buttonStyle(CapsuleAuthButtonStyle(filled: true))
        #endif

        if AuthManager.googleSignInAvailable {
            Button { Task { await authManager.signInWithGoogle() } } label: {
                AuthButtonLabel(title: "Continue with Google") {
                    GoogleGMark(color: .ncPrimary).frame(width: 18, height: 18)
                }
            }
            .buttonStyle(CapsuleAuthButtonStyle(filled: false))
        }

        Button { openEmail(signUp: true) } label: {
            AuthButtonLabel(title: "Continue with Email") {
                Image(systemName: "envelope").font(.ui(size: 16, weight: .regular))
            }
        }
        .buttonStyle(CapsuleAuthButtonStyle(filled: false))
    }

    /// What went wrong or what happens next; in the email form, how long a new password must be until then.
    @ViewBuilder
    private var message: some View {
        Group {
            if let error = authManager.authError {
                Text(error).foregroundColor(.ncEmber)
            } else if let notice = authManager.authNotice {
                Text(notice).foregroundColor(.ncPrimary.opacity(0.85))
            } else if emailMode && isSignUp {
                Text("At least \(AuthManager.minimumPasswordLength) characters.").foregroundColor(.ncPrimary.opacity(0.6))
            }
        }
        .font(.ui(size: 13))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("loginMessage")
    }

    @ViewBuilder
    private var emailForm: some View {
        authField("Email", text: $email, field: .email)
        authField("Password", text: $password, field: .password, secure: true)
        message

        Button(action: submit) {
            HStack(spacing: 10) {
                if authManager.isLoading { ProgressView().tint(.ncOnPrimary) }
                Text(isSignUp ? "Create account" : "Log in")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CapsuleAuthButtonStyle(filled: true))
        .opacity(canSubmit ? 1 : 0.45)
        .disabled(!canSubmit)

        if !isSignUp {
            Button("Forgot password?") {
                focus = nil
                Task { await authManager.sendPasswordReset(email: email) }
            }
            .font(.ui(size: 14)).foregroundColor(.ncPrimary.opacity(0.85))
            .frame(minHeight: 44)
        }

        Button(AuthManager.googleSignInAvailable ? "Other ways to continue" : "Back") {
            focus = nil
            authManager.authError = nil
            authManager.authNotice = nil
            emailMode = false
        }
        .font(.ui(size: 14)).foregroundColor(.ncPrimary.opacity(0.7))
        .frame(minHeight: 44)
    }

    private var footer: some View {
        // One line when it fits, stacked at large text sizes.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { footerItems }
            VStack(spacing: 0) { footerItems }
        }
        .font(.ui(size: 15))
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var footerItems: some View {
        Text(emailMode && !isSignUp ? "New here?" : "Already have an account?")
            .foregroundColor(.ncPrimary.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
        Button(emailMode && !isSignUp ? "Sign up" : "Log in") {
            openEmail(signUp: emailMode && !isSignUp)
        }
        .foregroundColor(.ncPrimary)
        .underline()
        .frame(minHeight: 44)
    }

    /// Lets iPhone suggest a strong password for a new account, or fill in the saved one.
    private var passwordKind: UITextContentType? {
        #if DEBUG
        // The simulator's suggestion panel swallows what a test types.
        if ProcessInfo.processInfo.arguments.contains("-uiTestLogin") { return nil }
        #endif
        return isSignUp ? .newPassword : .password
    }

    private func openEmail(signUp: Bool) {
        authManager.authError = nil
        authManager.authNotice = nil
        isSignUp = signUp
        showsPassword = false
        emailMode = true
        focus = .email
    }

    private func authField(_ placeholder: String, text: Binding<String>, field: Field, secure: Bool = false) -> some View {
        Group {
            if secure {
                // Both stay in place, so the keyboard doesn't drop and come back when the eye is tapped.
                ZStack {
                    SecureField("", text: text)
                        .focused($focus, equals: .password)
                        .opacity(showsPassword ? 0 : 1).accessibilityHidden(showsPassword)
                        .accessibilityLabel(placeholder)
                    TextField("", text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .shownPassword)
                        .opacity(showsPassword ? 1 : 0).accessibilityHidden(!showsPassword)
                        .allowsHitTesting(showsPassword)
                        .accessibilityLabel(placeholder)
                }
                .textContentType(passwordKind)
                .submitLabel(.go)
                .padding(.trailing, 34)
            } else {
                TextField("", text: text).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: field)
                    .accessibilityLabel(placeholder)
            }
        }
        .font(.ui(size: 16)).foregroundColor(.ncPrimary)
        .placeholder(when: text.wrappedValue.isEmpty) {
            Text(placeholder).font(.ui(size: 16)).foregroundColor(.ncPrimary.opacity(0.55))
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 50)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .overlay(Capsule().strokeBorder(Color.ncPrimary.opacity(0.85), lineWidth: 1))
        .overlay(alignment: .trailing) {
            if secure {
                Button {
                    let typing = focus == .password || focus == .shownPassword
                    showsPassword.toggle()
                    // Once it's on screen: a field that's still invisible can't take the keyboard.
                    if typing { DispatchQueue.main.async { focus = showsPassword ? .shownPassword : .password } }
                } label: {
                    Image(systemName: showsPassword ? "eye.slash" : "eye")
                        .font(.system(size: 15, weight: .light)).foregroundColor(.ncPrimary.opacity(0.75))
                        .frame(width: 50, height: 50).contentShape(Rectangle())
                }
                .padding(.trailing, 4)
                .accessibilityLabel(showsPassword ? "Hide password" : "Show password")
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        Task {
            if isSignUp {
                await authManager.signUp(email: email, password: password)
            } else {
                await authManager.signIn(email: email, password: password)
            }
            if authManager.isAuthenticated {
                password = ""
                showsPassword = false
                ToastCenter.shared.show(isSignUp ? "Welcome" : "Welcome back", branded: true)
            }
        }
    }
}

// MARK: - Capsule auth buttons

/// Icon in a fixed slot, then the title; the pair is centred in the capsule.
private struct AuthButtonLabel<Icon: View>: View {
    let title: String
    @ViewBuilder var icon: Icon
    var body: some View {
        HStack(spacing: 18) {
            icon.frame(width: 22, height: 22)
            // Wraps at large text sizes rather than truncating; the capsule grows with it.
            Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
}

/// Full-width 50 pt capsule. Filled: Paper with Ink text. Outline: 1 pt Paper border over the photo.
struct CapsuleAuthButtonStyle: ButtonStyle {
    var filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(size: 16, weight: .regular))
            .foregroundColor(filled ? .ncOnPrimary : .ncPrimary)
            .frame(minHeight: 50)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(filled ? Color.ncPrimary : Color.black.opacity(0.18)))
            .overlay(Capsule().strokeBorder(filled ? Color.clear : Color.ncPrimary.opacity(0.85), lineWidth: 1))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// Google "G" drawn as a single-colour ring with a gap at the upper right and the crossbar.
struct GoogleGMark: View {
    var color: Color = .ncPrimary
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let lw = s * 0.2
            ZStack {
                Circle()
                    .trim(from: 0.0, to: 0.88)
                    .stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                    .padding(lw / 2)
                Rectangle()
                    .fill(color)
                    .frame(width: s * 0.48, height: lw)
                    .offset(x: s * 0.24 - lw / 4)
            }
            .frame(width: s, height: s)
        }
        .accessibilityHidden(true)
    }
}

