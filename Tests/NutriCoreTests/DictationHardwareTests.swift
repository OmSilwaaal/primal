import XCTest
import Speech
import AVFoundation
@testable import NutriCore

/// Talking to the food search, on a real iPhone (skipped in the simulator). Run with the phone unlocked.
@MainActor
final class DictationHardwareTests: XCTestCase {
    override func setUp() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Needs a real iPhone's microphone and speech recognizer.")
        #endif
    }

    /// Tapping the mic starts listening with no error, even on an iPhone with Siri and Dictation turned off
    /// (where on-device recognition is refused and Avalon switches to the online recognizer).
    func testMicStartsListening() async throws {
        UserDefaults.standard.removeObject(forKey: "speechOnDeviceUnavailable")
        let d = SpeechDictation()
        await d.start()
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(d.errorMessage)
        XCTAssertTrue(d.isListening)
        d.stop()
        XCTAssertFalse(d.isListening)
    }

    /// The recognizer Avalon falls back to turns speech into the right words.
    func testOnlineRecognizerHearsAFood() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-test.caf")
        try? FileManager.default.removeItem(at: url)
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: "Two eggs and a slice of bacon")
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        var file: AVAudioFile?
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var done = false
            synth.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 { if !done { done = true; c.resume() }; return }
                if file == nil {
                    file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                            commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try? file?.write(from: pcm)
            }
        }
        file = nil

        let recognizer = try XCTUnwrap(SFSpeechRecognizer(locale: Locale(identifier: "en-US")))
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = false
        let heard: String = await withCheckedContinuation { c in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let result, result.isFinal { resumed = true; c.resume(returning: result.bestTranscription.formattedString) }
                else if let error { resumed = true; c.resume(returning: "error: \(error.localizedDescription)") }
            }
        }
        XCTAssertTrue(heard.lowercased().contains("eggs"), heard)
        XCTAssertTrue(heard.lowercased().contains("bacon"), heard)
    }

    func testSiriOffErrorsAreRecognised() {
        XCTAssertTrue(SpeechDictation.isOnDeviceOff(NSError(domain: "kLSRErrorDomain", code: 201)))
        XCTAssertTrue(SpeechDictation.isOnDeviceOff(NSError(domain: "kAFAssistantErrorDomain", code: 1101)))
        XCTAssertFalse(SpeechDictation.isOnDeviceOff(NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
    }
}
