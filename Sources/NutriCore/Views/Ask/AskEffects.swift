import SwiftUI
import UIKit

// MARK: - The page going out of focus

/// Blurs whatever is behind it by `amount` (0…1). The system's own blur, so its radius really grows frame by frame
/// and the graphics chip does the work.
///
/// Two things keep the end of it soft. The eye sees far more change between slightly blurred and sharp than between
/// blurred and very blurred, so the radius falls away gently as it nears nothing. And the system blurs a smaller copy
/// of the page, which is never quite sharp: over the last stretch the whole layer fades, so the page itself comes
/// through rather than the copy being whipped off.
struct GrowingBlur: View, Animatable {
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }
    var body: some View {
        let a = min(1, max(0, amount)), t = min(1, a / 0.55)
        BlurSurface(amount: a * a * (1.6 - 0.6 * a)).opacity(t * t * (3 - 2 * t))
    }
}

private struct BlurSurface: UIViewRepresentable {
    let amount: Double

    func makeUIView(context: Context) -> Surface { Surface(effect: nil) }
    func updateUIView(_ view: Surface, context: Context) { view.amount = amount }
    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.end() }

    final class Surface: UIVisualEffectView {
        private var animator: UIViewPropertyAnimator?
        var amount = 0.0 { didSet { animator?.fractionComplete = min(0.999, max(0, amount)) } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { begin() } else { end() }
        }

        private func begin() {
            end()
            effect = nil
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
                self?.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            }
            animator.pausesOnCompletion = true
            animator.pauseAnimation()
            animator.fractionComplete = min(0.999, max(0, amount))
            self.animator = animator
            // A paused animation is dropped while the app is in the background.
            NotificationCenter.default.addObserver(self, selector: #selector(resume),
                                                   name: UIApplication.willEnterForegroundNotification, object: nil)
        }

        @objc private func resume() { if window != nil { begin() } }

        func end() {
            NotificationCenter.default.removeObserver(self)
            // An animator can't be let go while it's paused.
            if let animator, animator.state == .active { animator.stopAnimation(true) }
            animator = nil
        }
    }
}

extension Animation {
    /// Coming back into focus: starts at once and glides to a stop, with no last step.
    static let unblur = Animation.timingCurve(0.3, 0.1, 0.25, 1, duration: 0.8)
}

// MARK: - Staying clear of the keyboard

/// Keeps a page's bottom edge above the keyboard, by the keyboard's own frame. The system does this by itself in most
/// places, but not dependably in a clear full-screen cover, where the box being typed in could end up underneath.
struct AboveKeyboard: ViewModifier {
    /// The keyboard's top edge on screen; infinite while there's none.
    @State private var top: CGFloat = .infinity
    /// The bottom of the screen, and how much of it the home indicator keeps. Neither moves with the keyboard, so
    /// nothing here is measured from something it moves.
    @State private var bottom: CGFloat = 0
    @State private var home: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, max(home, bottom - top))
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(.all, edges: .bottom)
            .onAppear {
                let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                bottom = window?.bounds.maxY ?? 0
                home = window?.safeAreaInsets.bottom ?? 0
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { move($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { move($0, hiding: true) }
    }

    private func move(_ note: Notification, hiding: Bool = false) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let to = hiding || frame.isEmpty ? .infinity : frame.minY
        guard to != top else { return }
        // The spring the keyboard itself moves on.
        withAnimation(.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)) { top = to }
    }
}

// MARK: - Words coming into focus

/// An answer that arrives a word at a time, left to right: each word fades up out of a blur. `gone` blurs the whole
/// of it away again.
struct AnswerText: View {
    let text: String
    let gone: Bool
    @State private var elapsed = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Short answers get larger type.
    private var size: CGFloat { text.count < 90 ? 28 : text.count < 260 ? 22 : 18 }

    var body: some View {
        let words = Self.words(in: text)
        let total = WordReveal.length(words.count)
        content(words)
            .font(.light(size))
            .lineSpacing(size * 0.22)
            .foregroundColor(Mono.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .blur(radius: gone && !reduceMotion ? 14 : 0)
            .opacity(gone ? 0 : 1)
            .onAppear {
                withAnimation(.linear(duration: reduceMotion ? 0.2 : total)) { elapsed = total }
            }
    }

    @ViewBuilder private func content(_ words: [String]) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            Self.marked(words[...], from: 0).textRenderer(WordReveal(elapsed: elapsed, count: words.count))
        } else {
            Text(text).opacity(elapsed > 0 ? 1 : 0)
        }
    }

    /// Split at spaces, each word keeping the space (and any line break) that follows it.
    static func words(in text: String) -> [String] {
        var out: [String] = [], word = ""
        for c in text {
            word.append(c)
            if c == " " || c == "\n" { out.append(word); word = "" }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    /// One text whose words know their place. Joined in halves, so a long answer isn't hundreds deep.
    @available(iOS 18.0, *)
    private static func marked(_ words: ArraySlice<String>, from first: Int) -> Text {
        if words.count <= 1 { return Text(verbatim: words.first ?? "").customAttribute(WordPlace(index: first)) }
        let half = words.count / 2
        return marked(words.prefix(half), from: first) + marked(words.dropFirst(half), from: first + half)
    }
}

@available(iOS 18.0, *)
private struct WordPlace: TextAttribute { let index: Int }

struct WordReveal {
    var elapsed: Double
    let count: Int
    /// How long one word takes, and how far behind the last one it starts: quick, and never over about 1.5 s in all.
    static let word = 0.32
    static func gap(_ count: Int) -> Double { min(0.035, 1.2 / Double(max(1, count))) }
    static func length(_ count: Int) -> Double { gap(count) * Double(max(0, count - 1)) + word }

    func progress(_ i: Int) -> Double {
        let t = min(1, max(0, (elapsed - Self.gap(count) * Double(i)) / Self.word))
        return 1 - pow(1 - t, 3)
    }
}

@available(iOS 18.0, *)
extension WordReveal: TextRenderer {
    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line {
                let p = progress(run[WordPlace.self]?.index ?? 0)
                if p >= 1 { ctx.draw(run); continue }
                guard p > 0 else { continue }
                var word = ctx
                word.opacity = p
                word.addFilter(.blur(radius: 9 * (1 - p)))
                word.translateBy(x: -7 * (1 - p), y: 0)
                word.draw(run)
            }
        }
    }
}

// MARK: - The voice button

/// The round button you talk to: the app's water lines inside a glass circle. They lie nearly still until it's
/// listening, then rise with the voice; while Avalon is answering they roll.
struct VoiceOrb: View {
    enum Phase { case idle, listening, thinking }
    let phase: Phase
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let size: CGFloat = 78

    private var height: Double {
        switch phase {
        case .idle: 0.1
        case .listening: 0.22 + 0.78 * level
        case .thinking: 0.4
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(phase == .listening ? 0.16 : 0.07))
            TimelineView(.animation(paused: reduceMotion || phase == .idle)) { context in
                OrbLines(height: height, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
                    .animation(.smooth(duration: 0.2), value: height)
            }
            .opacity(phase == .idle ? 0 : 1)   // at rest just the microphone
            Image(systemName: "mic").font(.system(size: 24, weight: .light)).foregroundColor(Mono.text)
                .opacity(phase == .idle ? 1 : 0)
                .scaleEffect(phase == .idle ? 1 : 0.7)
        }
        .frame(width: Self.size, height: Self.size)
        .clipShape(Circle())
        .vitalisGlass(Circle(), interactive: true)
        .background {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 1)
                .scaleEffect(phase == .listening && !reduceMotion ? 1.12 + 0.3 * level : 1)
                .opacity(phase == .listening ? 1 : 0)
                .animation(.smooth(duration: 0.2), value: level)
        }
        .animation(Motion.small, value: phase)
        .contentShape(Circle())
    }
}

private struct OrbLines: View, Animatable {
    var height: Double
    let time: Double
    var animatableData: Double {
        get { height }
        set { height = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            for i in 0..<3 {
                var path = Path()
                for step in 0...40 {
                    let t = Double(step) / 40
                    // Pinned at the circle's sides, fullest in the middle.
                    let swell = pow(sin(.pi * t), 1.5) * size.height * 0.3 * height * (1 - 0.26 * Double(i))
                    let point = CGPoint(x: size.width * t,
                                        y: size.height / 2 + swell * sin(t * 3.4 * .pi - time * (5 + Double(i)) + Double(i) * 1.3))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                ctx.stroke(path, with: .color(Color(hex: "#F2F1EC").opacity(1 - 0.3 * Double(i))),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
