import Foundation
import Speech
import AVFoundation

/// Talk instead of type: live speech-to-text for the food search ("two eggs and bacon"). On the device when the
/// iPhone supports it, in the app's language. Stops by itself after a short pause, or after 15 seconds.
@MainActor
final class SpeechDictation: ObservableObject {
    @Published private(set) var transcript = ""
    @Published private(set) var isListening = false
    /// 0…1, how loud the voice is right now, for the listening animation.
    @Published private(set) var level: Double = 0
    @Published var errorMessage: String?

    private let engine = AVAudioEngine()
    /// The request the microphone feeds. Boxed so the audio thread can reach it while it's swapped mid-listen.
    private let feed = RequestFeed()
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { feed.request }
        set { feed.request = newValue }
    }
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?

    /// On-device recognition is off on this iPhone while Siri and Dictation are both turned off; once seen, Avalon
    /// goes straight to Apple's online recognizer.
    private static let onDeviceOffKey = "speechOnDeviceUnavailable"
    private var onDeviceOff: Bool {
        get { UserDefaults.standard.bool(forKey: Self.onDeviceOffKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.onDeviceOffKey) }
    }
    private var silenceTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?

    func toggle() {
        if isListening { stop() } else { Task { await start() } }
    }

    func start() async {
        errorMessage = nil
        guard await Self.authorize() else {
            errorMessage = String(localized: "Allow the microphone and speech recognition in Settings to talk to Avalon.")
            return
        }
        let recognizer = SFSpeechRecognizer(locale: AppLanguage.current.locale) ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = String(localized: "Speech recognition isn't available right now.")
            return
        }
        stop()
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            guard session.isInputAvailable else { throw DictationError.noMicrophone }

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw DictationError.noMicrophone }
            input.removeTap(onBus: 0)
            let feed = self.feed
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                feed.request?.append(buffer)
                let level = Self.loudness(buffer)
                Task { @MainActor in self?.level = level }
            }
            engine.prepare()
            try engine.start()

            transcript = ""
            isListening = true
            Haptics.tap()
            recognize(onDevice: recognizer.supportsOnDeviceRecognition && !onDeviceOff)
            restartSilenceTimer(first: true)
        } catch {
            errorMessage = String(localized: "Couldn't start the microphone.")
            stop()
        }
    }

    /// Starts (or restarts) recognition on what the microphone is already hearing. On the device when it can be;
    /// if this iPhone refuses that (Siri and Dictation off), it switches to Apple's online recognizer on the spot.
    private func recognize(onDevice: Bool) {
        guard let recognizer else { return }
        task?.cancel()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.isListening, self.request === request else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    self.restartSilenceTimer()
                    if result.isFinal { self.stop() }
                } else if let error {
                    if onDevice, self.transcript.isEmpty, Self.isOnDeviceOff(error) {
                        self.onDeviceOff = true
                        self.recognize(onDevice: false)
                        return
                    }
                    // Said why, rather than the mic just going quiet.
                    if self.transcript.isEmpty { self.errorMessage = Self.message(for: error) }
                    self.stop()
                }
            }
        }
    }

    /// "Siri and Dictation are disabled": on-device recognition is off, the online recognizer still works.
    nonisolated static func isOnDeviceOff(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == "kLSRErrorDomain" && e.code == 201)
            || (e.domain == "kAFAssistantErrorDomain" && (e.code == 1101 || e.code == 1700))
    }

    func stop() {
        silenceTask?.cancel()
        silenceTask = nil
        limitTask?.cancel()
        limitTask = nil
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        recognizer = nil
        if isListening { Haptics.selection() }
        isListening = false
        level = 0
        // Back to the app's normal audio (the brand sound plays under other audio and the silent switch).
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
    }

    /// Stops 1.6 s after the last word (4 s to start talking), and at 15 s whatever happens.
    private func restartSilenceTimer(first: Bool = false) {
        silenceTask?.cancel()
        let wait: Duration = first ? .seconds(4) : .milliseconds(1600)
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            if self.transcript.isEmpty { self.errorMessage = String(localized: "Didn't catch that. Tap the mic and try again.") }
            self.stop()
        }
        if first {
            limitTask?.cancel()
            limitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                if self?.isListening == true { self?.stop() }
            }
        }
    }

    private enum DictationError: Error { case noMicrophone }

    /// What to tell someone when recognition fails before any words came through.
    private static func message(for error: Error) -> String {
        let e = error as NSError
        // kAFAssistantErrorDomain: 1110 no speech heard; 1101 / 1700 dictation turned off or not set up.
        if e.domain == "kAFAssistantErrorDomain" && e.code == 1110 {
            return String(localized: "Didn't catch that. Tap the mic and try again.")
        }
        if isOnDeviceOff(error) {
            return String(localized: "Turn on Dictation in Settings › General › Keyboard to talk to Avalon.")
        }
        return String(localized: "Speech recognition isn't available right now.")
    }

    private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// Root-mean-square loudness of a buffer, mapped onto 0…1.
    nonisolated private static func loudness(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        let db = 20 * log10(max(rms, 1e-6))
        return Double(min(1, max(0, (db + 50) / 40)))
    }
}

/// The live recognition request, shared between the main actor (which swaps it) and the audio thread (which feeds it).
private final class RequestFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: SFSpeechAudioBufferRecognitionRequest?
    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return _request }
        set { lock.lock(); _request = newValue; lock.unlock() }
    }
}
