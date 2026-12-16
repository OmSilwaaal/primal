import SwiftUI

/// Shows the new-password screen over the app when a reset link has signed you in.
struct PasswordResetPresenter: ViewModifier {
    @ObservedObject private var auth = AuthManager.shared

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $auth.recoveringPassword) { SetNewPasswordView() }
            #if DEBUG
            .task {
                // Screenshots: `-uiTestNewPassword` opens this screen without a real reset link.
                if ProcessInfo.processInfo.arguments.contains("-uiTestNewPassword") { auth.recoveringPassword = true }
            }
            #endif
    }
}

/// After a password-reset link: the rune, a title, two password fields and Save. "Not now" keeps the old password.
struct SetNewPasswordView: View {
    @ObservedObject private var auth = AuthManager.shared
    @State private var password = ""
    @State private var confirm = ""
    @FocusState private var focus: Int?

    private var mismatch: Bool { !confirm.isEmpty && confirm != password }
    private var canSave: Bool {
        password.count >= AuthManager.minimumPasswordLength && confirm == password && !auth.isLoading
    }

    var body: some View {
        ZStack {
            AppBackdrop(intensity: 1)
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                AlgizMark().fill(Color.ncPrimary).frame(width: 30, height: 38)
                    .padding(.bottom, 10)
                    .accessibilityHidden(true)
                Text("Choose a new password")
                    .font(.ui(size: 26, weight: .semibold)).foregroundColor(.ncPrimary)
                    .multilineTextAlignment(.center)
                Text("You're signed in from your reset link. Pick a new password to finish.")
                    .font(.ui(size: 15)).foregroundColor(.ncPrimary.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 18)

                field("New password", text: $password, tag: 0)
                field("Type it again", text: $confirm, tag: 1)

                Button(action: save) {
                    Text(auth.isLoading ? "Saving…" : "Save password").frame(maxWidth: .infinity)
                }
                .buttonStyle(CapsuleAuthButtonStyle(filled: true))
                .opacity(canSave ? 1 : 0.45)
                .disabled(!canSave)
                .padding(.top, 4)

                Group {
                    if let error = auth.authError {
                        Text(error).foregroundColor(.ncEmber)
                    } else if mismatch {
                        Text("The two passwords don't match yet.").foregroundColor(.ncEmber)
                    } else {
                        Text("At least \(AuthManager.minimumPasswordLength) characters.")
                            .foregroundColor(.ncPrimary.opacity(0.55))
                    }
                }
                .font(.ui(size: 13))
                .multilineTextAlignment(.center)
                .frame(minHeight: 20)

                Button("Not now") {
                    auth.authError = nil
                    auth.recoveringPassword = false
                }
                .font(.ui(size: 14)).foregroundColor(.ncPrimary.opacity(0.7))
                .frame(minHeight: 44)
            }
            .padding(.horizontal, Bento.margin + 16)
        }
        .preferredColorScheme(.dark)
        .onAppear { auth.authError = nil; focus = 0 }
    }

    private func field(_ placeholder: String, text: Binding<String>, tag: Int) -> some View {
        SecureField("", text: text)
            .textContentType(.newPassword)
            .submitLabel(tag == 0 ? .next : .done)
            .onSubmit { if tag == 0 { focus = 1 } else { save() } }
            .focused($focus, equals: tag)
            .font(.ui(size: 16)).foregroundColor(.ncPrimary)
            .placeholder(when: text.wrappedValue.isEmpty) {
                Text(placeholder).font(.ui(size: 16)).foregroundColor(.ncPrimary.opacity(0.55))
            }
            .padding(.horizontal, 24)
            .frame(minHeight: 50)
            .background(Capsule().fill(Color.black.opacity(0.25)))
            .overlay(Capsule().strokeBorder(Color.ncPrimary.opacity(0.85), lineWidth: 1))
    }

    private func save() {
        guard canSave else { return }
        focus = nil
        Task {
            if await auth.setNewPassword(password) {
                Haptics.success()
                ToastCenter.shared.show("Password updated", branded: true)
            }
        }
    }
}
