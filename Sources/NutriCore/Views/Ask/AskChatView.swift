import SwiftUI

/// Ask Avalon: the page behind goes out of focus, and you type or talk. One answer at a time, its words coming into
/// focus from left to right; asking again blurs it away for the next. The conversation itself carries on for the
/// session (see `AskChat`), so follow-up questions make sense. Swipe down or to the right, or Close, to go back.
struct AskChatView: View {
    #if DEBUG
    static let closeRequest = Notification.Name("askClose")
    #endif
    let meals: [MealEntry]
    @Binding var isPresented: Bool
    @ObservedObject private var chat = AskChat.shared
    @ObservedObject private var subscription = SubscriptionManager.shared
    @StateObject private var dictation = SpeechDictation()

    /// 0 = the page as it was, 1 = Ask.
    @State private var focus = 0.0
    @State private var closing = false
    @State private var draft = ""
    /// The answer on screen, and whether it's on its way out.
    @State private var shown: AskMessage?
    @State private var leaving = false
    /// What was said is sent when listening ends; not when typing takes over or the screen closes.
    @State private var sendsWhenHeard = false
    @State private var showPaywall = false
    /// The answer is longer than the screen and scrolled away from its top: a swipe down scrolls it back first.
    @State private var scrolled = false
    @State private var dragStartedScrolled = false
    @GestureState private var dragging = false
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSend: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 && !chat.thinking && !dictation.isListening
    }
    private var lastQuestion: String? { chat.messages.last { $0.kind == .question }?.text }
    private var hasConversation: Bool { shown != nil || chat.thinking }

    var body: some View {
        ZStack {
            GrowingBlur(amount: focus).ignoresSafeArea()
            Color.black.opacity(0.3 * focus).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { typing = false }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                header
                answer
                controls
            }
            .modifier(AboveKeyboard())
            .opacity(focus * focus)
            .offset(y: reduceMotion ? 0 : 26 * (1 - focus))
        }
        .simultaneousGesture(swipeAway)
        .onChange(of: dragging) { _, on in
            // Taken away mid-swipe (a call, a system gesture): come back into focus.
            if !on { DispatchQueue.main.async { if !closing, focus < 1 { withAnimation(Motion.page) { focus = 1 } } } }
        }
        .preferredColorScheme(.dark)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .sheet(isPresented: $showPaywall) {
            PaywallView(onNotNow: { showPaywall = false }, showsAccountButton: false)
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.small : .smooth(duration: 0.6)) { focus = 1 }
            // Opened again: the last answer is still there.
            if shown == nil, let last = chat.messages.last, last.kind != .question { shown = last }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: Self.closeRequest)) { _ in close() }
        #endif
        .onDisappear { sendsWhenHeard = false; dictation.stop() }
        .onChange(of: chat.messages) { _, now in
            guard let last = now.last, last.kind != .question else { return }
            Task { await show(last) }
        }
        .onChange(of: dictation.transcript) { _, said in
            guard sendsWhenHeard, !said.isEmpty else { return }
            draft = String(said.prefix(VitalisAI.maxQuestionLength))
        }
        .onChange(of: dictation.isListening) { _, listening in
            guard !listening, sendsWhenHeard else { return }
            sendsWhenHeard = false
            if !draft.isEmpty { send(draft) }
        }
        .onChange(of: typing) { _, on in
            guard on, dictation.isListening else { return }
            sendsWhenHeard = false
            dictation.stop()
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(spacing: 12) {
            Spacer()
            if hasConversation {
                Button {
                    Haptics.tap()
                    Task {
                        await clearAnswer()
                        withAnimation(Motion.page) { chat.clear() }
                    }
                } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.bentoRound)
                    .disabled(chat.thinking)
                    .accessibilityLabel("New chat")
                    .transition(.opacity)
            }
            Button { close() } label: { Image(systemName: "xmark") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Close")
        }
        .animation(Motion.small, value: hasConversation)
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var answer: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                if let shown {
                    let words = Self.words(shown)
                    AnswerText(text: words, gone: leaving)
                        .id(shown.id)
                        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = words } }
                        .accessibilityElement()
                        .accessibilityLabel("Avalon: \(words)")
                    if shown.kind == .proRequired {
                        Button("See Avalon Pro") { showPaywall = true }
                            .buttonStyle(.bentoPrimary)
                            .opacity(leaving ? 0 : 1)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -2 } action: { scrolled = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        // Long answers fade out at both ends instead of being cut off.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !hasConversation {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Speak to Avalon").font(.light(36)).foregroundColor(Mono.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("General information, not medical advice.")
                        .font(.ui(size: 13)).foregroundColor(Mono.label)
                }
                .padding(.horizontal, 10)
                .transition(reduceMotion ? .opacity : .modifier(active: OutOfFocus(on: true), identity: OutOfFocus(on: false)))
            }
            if let problem = dictation.errorMessage {
                Text(problem).font(.ui(size: 14)).foregroundColor(Mono.label)
                    .padding(.horizontal, 10)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            chatbox
            if !typing {
                voiceRow.transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .animation(Motion.page, value: hasConversation)
        .animation(Motion.small, value: typing)
        .animation(Motion.small, value: dictation.errorMessage)
    }

    private var chatbox: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                // What was just asked stays in the box, as its hint, until something new is typed.
                TextField("", text: $draft, prompt: Text(prompt).foregroundColor(Mono.label), axis: .vertical)
                    .font(.ui(size: 17)).foregroundColor(Mono.text)
                    .tint(Mono.text)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.send)
                    .accessibilityLabel("Your question")
                    .frame(minHeight: 44)
                    .overlay(alignment: .leading) {
                        if draft.isEmpty, !dictation.isListening, hasConversation, let lastQuestion {
                            Text("“\(lastQuestion)”").font(.ui(size: 15)).foregroundColor(Mono.label)
                                .lineLimit(2).minimumScaleFactor(0.8)
                                .allowsHitTesting(false).accessibilityHidden(true)
                                .transition(.opacity)
                        }
                    }
                    .onChange(of: draft) { _, new in
                        // Return sends (a multi-line field would otherwise add a new line).
                        if new.contains("\n") {
                            draft = new.replacingOccurrences(of: "\n", with: " ")
                            if canSend { send(draft) }
                            return
                        }
                        if new.count > VitalisAI.maxQuestionLength { draft = String(new.prefix(VitalisAI.maxQuestionLength)) }
                    }
                Button { send(draft) } label: {
                    Image(systemName: "arrow.up").font(.ui(size: 16, weight: .semibold))
                        .foregroundColor(canSend ? Mono.onWhite : Mono.label)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(canSend ? Mono.text : Color.white.opacity(0.1)))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .disabled(!canSend)
                .animation(Motion.small, value: canSend)
                .accessibilityLabel("Send")
            }
            if VitalisAI.maxQuestionLength - draft.count <= 30 {
                Text("\(VitalisAI.maxQuestionLength - draft.count) characters left")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
            }
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 10)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var prompt: String {
        if dictation.isListening { return String(localized: "Listening…") }
        if hasConversation, lastQuestion != nil { return "" }   // the question itself is shown there
        return String(localized: "Ask about food or your meals")
    }

    private var voiceRow: some View {
        HStack(alignment: .center) {
            Text(dictation.isListening ? "Listening" : chat.thinking ? "Thinking" : "Tap to talk")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
            Button {
                if dictation.isListening { dictation.stop(); return }
                draft = ""
                sendsWhenHeard = true
                Task { await dictation.start() }
            } label: {
                VoiceOrb(phase: dictation.isListening ? .listening : chat.thinking ? .thinking : .idle, level: dictation.level)
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .disabled(chat.thinking)
            .accessibilityLabel(dictation.isListening ? "Stop listening" : "Talk to Avalon")
            Group {
                if let n = chat.questionsLeft, subscription.isSubscribed { Text("\(n) left today") } else { Color.clear.frame(height: 1) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.ui(size: 13)).foregroundColor(Mono.label)
        .padding(.horizontal, 10)
        .animation(Motion.small, value: dictation.isListening)
        .animation(Motion.small, value: chat.thinking)
    }

    /// Everything Avalon says is shown as words, a ranking as its lines.
    static func words(_ message: AskMessage) -> String {
        guard case .ranking(let title, let rows) = message.kind else { return message.text }
        return title + "\n\n" + rows.map { "\($0.food)  \($0.amount)" }.joined(separator: "\n")
    }

    // MARK: - Asking

    private func send(_ text: String) {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3, !chat.thinking else { return }
        Haptics.tap()
        draft = ""
        typing = false
        Task { await clearAnswer() }
        Task { await chat.send(text, meals: meals, isPro: subscription.isSubscribed) }
    }

    /// Blurs the answer on screen away. A second caller waits for the same one.
    private func clearAnswer() async {
        guard let old = shown else { return }
        withAnimation(.easeIn(duration: 0.3)) { leaving = true }
        try? await Task.sleep(for: .milliseconds(310))
        guard shown?.id == old.id else { return }
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { shown = nil; leaving = false }
    }

    private func show(_ message: AskMessage) async {
        await clearAnswer()
        guard chat.messages.last?.id == message.id else { return }
        shown = message
        Haptics.selection()
        UIAccessibility.post(notification: .announcement, argument: Self.words(message))
    }

    // MARK: - Leaving

    private func close() {
        guard !closing else { return }
        closing = true
        sendsWhenHeard = false
        dictation.stop()
        typing = false
        withAnimation(reduceMotion ? Motion.small : .unblur, completionCriteria: .removed) { focus = 0 } completion: {
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { isPresented = false }
        }
    }

    /// The page comes back into focus under the finger, and the rest of the way when it's let go.
    private var swipeAway: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .updating($dragging) { value, on, _ in
                on = true
            }
            .onChanged { value in
                guard !closing else { return }
                if value.translation == .zero || focus == 1 { dragStartedScrolled = scrolled }
                guard !dragStartedScrolled else { return }
                let away = Self.away(value.translation)
                if away > 0, typing { typing = false }
                focus = 1 - min(0.85, away / 420)
            }
            .onEnded { value in
                guard !closing, !dragStartedScrolled else { return }
                if Self.away(value.translation) > 120 || (Self.away(value.translation) > 30 && Self.away(value.predictedEndTranslation) > 320) {
                    Haptics.selection()
                    close()
                } else {
                    withAnimation(Motion.page) { focus = 1 }
                }
            }
    }

    /// How far a drag has gone down or to the right, past its first few points.
    private static func away(_ t: CGSize) -> CGFloat { max(0, max(t.height, t.width) - 16) }
}

/// Blurs out of existence, or in.
struct OutOfFocus: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.blur(radius: on ? 14 : 0).opacity(on ? 0 : 1) }
}

extension AnyTransition {
    static var outOfFocus: AnyTransition { .modifier(active: OutOfFocus(on: true), identity: OutOfFocus(on: false)) }
}
