import Foundation
import os
import Speech
import CoreMedia

@MainActor
protocol LiveTranscribing: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    var onFinal: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    nonisolated func append(_ sampleBuffer: CMSampleBuffer)
    func reset()
    func stop()
}

/// Recognition runs on the main thread. The audio callback only accesses the
/// current request while holding the lock.
@MainActor
final class SpeechTranscriber: LiveTranscribing {
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var onDevice = true
    private let request = OSAllocatedUnfairLock<SFSpeechAudioBufferRecognitionRequest?>(uncheckedState: nil)

    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?

    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func start(localeIdentifier: String, onDevice: Bool) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              recognizer.isAvailable else {
            throw RecognitionError.unavailable
        }
        guard !onDevice || recognizer.supportsOnDeviceRecognition else {
            throw RecognitionError.onDeviceUnavailable
        }
        self.recognizer = recognizer
        self.onDevice = onDevice
        reset()
    }

    func reset() {
        guard let recognizer else { return }
        stopTask()
        let currentGeneration = generation
        let nextRequest = SFSpeechAudioBufferRecognitionRequest()
        nextRequest.shouldReportPartialResults = true
        nextRequest.addsPunctuation = true
        nextRequest.requiresOnDeviceRecognition = onDevice

        task = recognizer.recognitionTask(with: nextRequest) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failure = error?.localizedDescription
            DispatchQueue.main.async {
                guard let self, self.generation == currentGeneration else { return }
                if isFinal, let text {
                    self.onFinal?(text)
                    self.reset()
                } else {
                    if let text { self.onPartial?(text) }
                    if let failure { self.onError?(failure) }
                }
            }
        }
        request.withLockUnchecked { $0 = nextRequest }
    }

    nonisolated func append(_ sampleBuffer: CMSampleBuffer) {
        request.withLockUnchecked { $0?.appendAudioSampleBuffer(sampleBuffer) }
    }

    func stop() {
        stopTask()
        recognizer = nil
    }

    private func stopTask() {
        generation += 1
        let oldRequest = request.withLockUnchecked { request in
            let oldRequest = request
            request = nil
            return oldRequest
        }
        oldRequest?.endAudio()
        task?.cancel()
        task = nil
    }

    private enum RecognitionError: LocalizedError {
        case unavailable
        case onDeviceUnavailable

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "English speech recognition is currently unavailable."
            case .onDeviceUnavailable:
                return "On-device English recognition is unavailable. Check Speech settings or choose cloud recognition in Zoom Prompter."
            }
        }
    }
}
