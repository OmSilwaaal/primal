import SwiftUI
import AVFoundation

// MARK: - Brand moments built on the ᛉ mark (AlgizMark)

/// Loading indicator for waits that aren't inside a button: a faint ᛉ with light sweeping up through it.
/// Buttons keep the system spinner, which people recognise as "pressed, working".
struct VitalisSpinner: View {
    var size: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        ZStack {
            AlgizMark().fill(Color.ncPrimary.opacity(0.22))
            AlgizMark().fill(Color.ncPrimary)
                .mask {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, .white, .clear], startPoint: .bottom, endPoint: .top)
                            .frame(height: geo.size.height * 0.7)
                            .offset(y: phase ? -geo.size.height * 0.7 : geo.size.height)
                    }
                }
                .opacity(reduceMotion ? (phase ? 0.9 : 0.3) : 1)
        }
        .frame(width: size * 0.78, height: size)
        .onAppear {
            withAnimation(.easeInOut(duration: reduceMotion ? 1.2 : 1.1).repeatForever(autoreverses: reduceMotion)) { phase = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// Nothing-here state: a large faint ᛉ behind one line of guidance and an optional action.
struct BrandEmptyState: View {
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            Text(message).font(.ui(size: 15)).foregroundColor(.ncSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 140)
        .padding(.vertical, 12)
        .background {
            AlgizMark().fill(Color.ncPrimary.opacity(0.06)).frame(width: 96, height: 124)
                .accessibilityHidden(true)
        }
    }
}

/// The opening animation. The launch screen shows the ᛉ upside down on ink; this takes over on the first frame
/// in exactly that state, turns the rune slowly upright as the AVALON wordmark fades in beneath it, holds a beat,
/// then lifts both away as the ink dissolves into the app. Every step eases in and out (about 2 s in all), once per
/// launch. With Reduce Motion it's a short cross-fade with no turn or scaling.
/// What the launch animation is doing, for the daily brief that waits under it.
@MainActor @Observable final class LaunchCue {
    static let shared = LaunchCue()
    /// The launch animation has begun (it's on screen).
    var started = false
    /// It has begun to dissolve: what's under it can start.
    var leaving = false
    /// The daily brief is waiting under it with the same ᛉ and wordmark in the same place: the launch animation hands
    /// them over (the ink clears around them, then they're swapped for their copies) instead of lifting them away.
    var briefWaiting = false
    /// It has gone completely.
    var finished = false
}

struct LaunchHandoff: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var upright = false
    @State private var named = false
    @State private var leaving = false
    @State private var gone = false
    /// Only once per process: returning from the background doesn't replay it.
    private static var played = false

    var body: some View {
        if !gone && !Self.played {
            ZStack {
                Color(red: 10 / 255, green: 11 / 255, blue: 10 / 255)
                    .opacity(leaving ? 0 : 1)
                    .ignoresSafeArea()
                AlgizMark().fill(Color.ncPrimary)
                    .frame(width: 48, height: 62)
                    // Upside down = half a turn about the horizontal axis (the rune is left-right symmetric).
                    .rotation3DEffect(.degrees(upright || reduceMotion ? 0 : 180), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
                    .scaleEffect(leaving && !reduceMotion && !handsOver ? 1.35 : 1)
                    .blur(radius: leaving && !reduceMotion && !handsOver ? 5 : 0)
                    .opacity(leaving && !handsOver ? 0 : 1)
                // The name, under the rune (which stays exactly where the launch screen put it).
                Text(verbatim: "AVALON")
                    .font(.wordmark(17)).tracking(7)
                    .foregroundColor(Color.ncPrimary)
                    .opacity(named && (!leaving || handsOver) ? 0.92 : 0)
                    .offset(y: 62 + (named ? 0 : 8))
                    .blur(radius: leaving && !reduceMotion && !handsOver ? 4 : 0)
                    .accessibilityHidden(true)
            }
            .allowsHitTesting(!leaving)
            .accessibilityHidden(true)
            .task { await play() }
        }
    }

    /// The brief is underneath with the same rune and name: they stay put while the ink clears.
    private var handsOver: Bool { LaunchCue.shared.briefWaiting }

    private func play() async {
        LaunchCue.shared.started = true
        defer { LaunchCue.shared.leaving = true; LaunchCue.shared.finished = true }
        if reduceMotion {
            withAnimation(Motion.small) { named = true }
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(Motion.small) { leaving = true }
            try? await Task.sleep(for: .milliseconds(380))
        } else {
            // A slow, even turn: eased in and out over 1.1 s (a spring would do most of it in the first instant),
            // the name rising in as it lands upright.
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.timingCurve(0.45, 0, 0.2, 1, duration: 1.1)) { upright = true }
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation(.easeInOut(duration: 0.6)) { named = true }
            try? await Task.sleep(for: .milliseconds(900))
            Haptics.tap()
            // Lifts away and the ink dissolves into the app, gently. With the brief waiting, the brief starts as the
            // ink clears and the rune and name are simply handed over.
            let handing = handsOver
            if handing { LaunchCue.shared.leaving = true }
            withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: handing ? 0.45 : 0.6)) { leaving = true }
            try? await Task.sleep(for: .milliseconds(handing ? 470 : 620))
        }
        Self.played = true
        // Gone in one frame: with the brief waiting, its identical rune and name are right underneath.
        gone = true
        LaunchCue.shared.finished = true
    }
}

/// The rune drawing itself in from the stem up: used for the login wordmark on first appearance.
struct RuneReveal: View {
    var width: CGFloat = 40
    var height: CGFloat = 52
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        AlgizMark().fill(Color.ncPrimary)
            .mask(alignment: .bottom) {
                Rectangle().frame(height: shown || reduceMotion ? height : 0)
            }
            .frame(width: width, height: height)
            .onAppear { withAnimation(Motion.glide(0.7).delay(0.15)) { shown = true } }
            .accessibilityHidden(true)
    }
}

/// The optional ᛉ sound: a short low knock for positive moments. Off by default (Settings → Sounds); it uses the
/// ambient audio category, so it never plays over the silent switch or interrupts other audio.
enum BrandSound {
    static let enabledKey = "brandSoundEnabled"
    private static var player: AVAudioPlayer? = {
        guard let url = Bundle.main.url(forResource: "knock", withExtension: "wav") else { return nil }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        let p = try? AVAudioPlayer(contentsOf: url)
        p?.volume = 0.6
        p?.prepareToPlay()
        return p
    }()

    static func play() {
        guard UserDefaults.standard.bool(forKey: enabledKey) else { return }
        player?.currentTime = 0
        player?.play()
    }
}
