import Foundation
import Speech
import CoreMedia

/// Wraps SFSpeechRecognizer to turn live audio sample buffers into text.
final class SpeechTranscriber {
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    /// Called on the main thread with the latest partial utterance text.
    var onPartial: ((String) -> Void)?
    /// Called on the main thread with a finalized utterance.
    var onFinal: ((String) -> Void)?
    /// Called on the main thread with a non-fatal error description.
    var onError: ((String) -> Void)?

    /// The preferred audio format for this recognizer (used to configure capture).
    var nativeSampleRate: Int {
        guard let rate = request?.nativeAudioFormat.sampleRate else { return 16_000 }
        return Int(rate.rounded())
    }

    var nativeChannelCount: Int {
        Int(request?.nativeAudioFormat.channelCount ?? 1)
    }

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func start(localeIdentifier: String = "en-US", onDevice: Bool = true) {
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier))
            ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            onError?("Speech recognition is not available on this Mac.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = onDevice && recognizer.supportsOnDeviceRecognition

        self.recognizer = recognizer
        self.request = request

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let error {
                DispatchQueue.main.async {
                    self?.onError?(error.localizedDescription)
                }
                return
            }
            guard let result else { return }
            let text = result.bestTranscription.formattedString
            if result.isFinal {
                let final = text
                DispatchQueue.main.async { self?.onFinal?(final) }
            } else {
                let partial = text
                DispatchQueue.main.async { self?.onPartial?(partial) }
            }
        }
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        request?.appendAudioSampleBuffer(sampleBuffer)
    }

    func stop() {
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        recognizer = nil
    }
}
