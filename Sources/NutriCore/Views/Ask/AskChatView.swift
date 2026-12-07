import SwiftUI

/// Home's ask bar: one tap opens the Ask chat. It's a button, not a text field, so there's no placeholder to
/// clear; the chat's own field starts empty with a hint that disappears as you type.
struct AskBar: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                AlgizMark().fill(Mono.text).frame(width: 13, height: 16)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                Text("Ask about food or your meals")
                    .font(.ui(size: 15)).foregroundColor(Mono.label)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up").font(.ui(size: 14, weight: .bold)).foregroundColor(Mono.onWhite)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Mono.text))
            }
            .padding(.leading, 10).padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Capsule())
            .vitalisGlass(Capsule(), interactive: true)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityLabel("Ask Vitalis")
        .accessibilityHint("Opens a chat about food and your meals")
    }
}

/// Ask: a chat about food and your own meals. Questions and answers stay for the session.
struct AskChatView: View {
    let meals: [MealEntry]
    @ObservedObject private var chat = AskChat.shared
    @ObservedObject private var subscription = SubscriptionManager.shared
    @State private var draft = ""
    @State private var showPaywall = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var canSend: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 && !chat.thinking
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if chat.messages.isEmpty { intro }
                        ForEach(chat.messages) { message in
                            bubble(message).id(message.id)
                                .transition(.opacity.combined(with: .offset(y: 8)))
                        }
                        if chat.thinking {
                            ThinkingDots().id("thinking").transition(.opacity)
                        }
                        Color.clear.frame(height: 4).id("end")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .animation(Motion.small, value: chat.messages)
                    .animation(Motion.small, value: chat.thinking)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.messages.count) { _, _ in
                    withAnimation(Motion.small) { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: chat.thinking) { _, _ in
                    withAnimation(Motion.small) { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
            inputBar
        }
        .background { AppBackdrop().ignoresSafeArea() }
        .presentationDetents([.large])
        .presentationCornerRadius(Bento.radius)
        .sheet(isPresented: $showPaywall) {
            PaywallView(onNotNow: { showPaywall = false }, showsAccountButton: false)
        }
        // The keyboard comes up once the sheet has slid in (both moving at once stutters).
        .task {
            try? await Task.sleep(for: .milliseconds(380))
            if !Task.isCancelled { focused = true }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(spacing: 12) {
            Text("Ask Vitalis").font(.bentoTitle).foregroundColor(Mono.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if !chat.messages.isEmpty {
                Button {
                    Haptics.tap()
                    withAnimation(Motion.small) { chat.clear() }
                } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.bentoRound)
                    .disabled(chat.thinking)
                    .accessibilityLabel("New chat")
            }
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Close")
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ask anything about food, nutrients or what you've eaten. Answers use your last 30 days of meals.")
                .font(.ui(size: 15)).foregroundColor(Mono.label)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(AskChat.suggestions, id: \.self) { s in
                    Button {
                        Haptics.tap()
                        send(s)
                    } label: {
                        Text(s).font(.ui(size: 15)).foregroundColor(Mono.text)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .vitalisGlass(Capsule(), interactive: true)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityHint("Asks this question")
                }
            }
            Text("General information, not medical advice.")
                .font(.ui(size: 12)).foregroundColor(Mono.label.opacity(0.8))
        }
        .padding(.top, 6)
    }

    @ViewBuilder private func bubble(_ m: AskMessage) -> some View {
        switch m.kind {
        case .question:
            HStack {
                Spacer(minLength: 48)
                Text(m.text).font(.ui(size: 15)).foregroundColor(Mono.onWhite)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Mono.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You: \(m.text)")
        case .answer, .problem:
            reply {
                Text(m.text).font(.ui(size: 15)).foregroundColor(m.kind == .problem ? .ncEmber : Mono.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Vitalis: \(m.text)")
        case .ranking(let title, let rows):
            reply {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                        .foregroundColor(Mono.label).padding(.bottom, 6)
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        HStack {
                            Text(row.food).font(.ui(size: 15, weight: i == 0 ? .semibold : .regular))
                                .foregroundColor(Mono.text).lineLimit(1)
                            Spacer()
                            Text(row.amount).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                        }
                        .frame(minHeight: 40)
                        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1) } }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        case .proRequired:
            reply {
                VStack(alignment: .leading, spacing: 12) {
                    Text(m.text).font(.ui(size: 15)).foregroundColor(Mono.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("See Vitalis Pro") { showPaywall = true }
                        .buttonStyle(.bentoPrimary)
                }
            }
        }
    }

    /// Vitalis's side of the chat: the rune, then the reply on glass.
    private func reply<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AlgizMark().fill(Mono.text.opacity(0.8)).frame(width: 11, height: 14)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .accessibilityHidden(true)
            content()
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .vitalisGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
            Spacer(minLength: 24)
        }
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                // `prompt` is a real placeholder: it shows only while the field is empty.
                TextField("", text: $draft, prompt: Text("Ask about food or your meals").foregroundColor(Mono.label.opacity(0.7)),
                          axis: .vertical)
                    .font(.ui(size: 16)).foregroundColor(Mono.text)
                    .tint(Mono.text)
                    .lineLimit(1...5)
                    .focused($focused)
                    .submitLabel(.send)
                    .accessibilityLabel("Your question")
                    .padding(.horizontal, 16).padding(.vertical, 13)
                    .frame(minHeight: 48)
                    .vitalisGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                    Image(systemName: "arrow.up").font(.ui(size: 17, weight: .bold))
                        .foregroundColor(canSend ? Mono.onWhite : Mono.label)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(canSend ? Mono.text : Color.white.opacity(0.14)))
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .disabled(!canSend)
                .animation(Motion.small, value: canSend)
                .accessibilityLabel("Send")
            }
            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    @ViewBuilder private var footer: some View {
        let left = VitalisAI.maxQuestionLength - draft.count
        if left <= 30 {
            Text("\(left) characters left").font(.ui(size: 12)).foregroundColor(Mono.label).padding(.leading, 6)
        } else if let n = chat.questionsLeft, subscription.isSubscribed {
            Text("\(n) questions left today").font(.ui(size: 12)).foregroundColor(Mono.label).padding(.leading, 6)
        }
    }

    private func send(_ text: String) {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3, !chat.thinking else { return }
        draft = ""
        Task { await chat.send(text, meals: meals, isPro: subscription.isSubscribed) }
    }
}

/// Three dots that pulse while Vitalis is answering. Still under Reduce Motion.
private struct ThinkingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AlgizMark().fill(Mono.text.opacity(0.8)).frame(width: 11, height: 14)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.1)))
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3) { i in
                        Circle().fill(Mono.text)
                            .frame(width: 7, height: 7)
                            .opacity(reduceMotion ? 0.7 : 0.35 + 0.65 * max(0, sin(t * 4 - Double(i) * 0.7)))
                    }
                }
                .padding(.horizontal, 16).frame(height: 44)
                .vitalisGlass(Capsule())
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Vitalis is answering")
    }
}
