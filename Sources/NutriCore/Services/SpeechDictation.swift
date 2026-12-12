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
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?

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
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            self.request = request

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw DictationError.noMicrophone }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                let level = Self.loudness(buffer)
                Task { @MainActor in self?.level = level }
            }
            engine.prepare()
            try engine.start()

            transcript = ""
            isListening = true
            Haptics.tap()
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.isListening else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        self.restartSilenceTimer()
                        if result.isFinal { self.stop() }
                    } else if error != nil {
                        self.stop()
                    }
                }
            }
            restartSilenceTimer(first: true)
        } catch {
            errorMessage = String(localized: "Couldn't start the microphone.")
            stop()
        }
    }

    func stop() {
        silenceTask?.cancel()
        silenceTask = nil
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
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
            guard !Task.isCancelled else { return }
            self?.stop()
        }
        if first {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                if self?.isListening == true { self?.stop() }
            }
        }
    }

    private enum DictationError: Error { case noMicrophone }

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
