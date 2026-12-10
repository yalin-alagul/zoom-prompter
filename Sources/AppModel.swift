import Foundation
import Combine

/// Central coordinator: owns capture + transcription + suggestion generation
/// and exposes state to the SwiftUI views.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var isCapturing = false
    @Published var transcript = ""
    @Published var partial = ""
    @Published var suggestions: [String] = []
    @Published var status = "Idle"
    @Published var isSuggesting = false

    var settings = SettingsStore()

    private var capturer: AudioCapturer?
    private var transcriber: SpeechTranscriber?
    private var panelController: PrompterPanelController?
    private var suggestWorkItem: DispatchWorkItem?

    func toggle() {
        isCapturing ? stop() : start()
    }

    func start() {
        guard !isCapturing else { return }
        status = "Requesting permissions…"
        Task { await begin() }
    }

    func stop() {
        guard isCapturing else { return }
        isCapturing = false
        suggestWorkItem?.cancel()
        let transcriber = transcriber
        let capturer = capturer
        self.transcriber = nil
        self.capturer = nil
        Task {
            await capturer?.stop()
        }
        transcriber?.stop()
        status = "Stopped"
    }

    func showPanel() {
        if panelController == nil {
            panelController = PrompterPanelController(model: self)
        }
        panelController?.show()
    }

    func hidePanel() {
        panelController?.hide()
    }

    func suggestNow() {
        generateSuggestions()
    }

    private func begin() async {
        let transcriber = SpeechTranscriber()
        let speechOK = await transcriber.requestAuthorization()
        guard speechOK else {
            status = "Speech recognition permission denied."
            return
        }

        let capturer = AudioCapturer(sampleRate: transcriber.nativeSampleRate,
                                     channelCount: transcriber.nativeChannelCount)
        let screenOK = capturer.requestScreenRecordingPermission()
        guard screenOK else {
            status = "Screen Recording permission is required to capture Zoom audio."
            return
        }

        transcriber.onPartial = { [weak self] text in
            self?.partial = text
        }
        transcriber.onFinal = { [weak self] text in
            self?.consume(final: text)
        }
        transcriber.onError = { [weak self] message in
            self?.status = message
        }

        capturer.onSampleBuffer = { [weak transcriber] buffer in
            transcriber?.append(buffer)
        }
        capturer.onError = { [weak self] message in
            self?.status = "Capture error: \(message)"
        }

        transcriber.start(localeIdentifier: "en-US", onDevice: settings.onDevice)

        do {
            try await capturer.start()
        } catch {
            status = "Failed to start capture: \(error.localizedDescription)"
            transcriber.stop()
            return
        }

        self.transcriber = transcriber
        self.capturer = capturer
        isCapturing = true
        status = "Listening…"
        showPanel()
    }

    private func consume(final text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        partial = ""
        if transcript.isEmpty {
            transcript = trimmed
        } else {
            transcript += "\n\n" + trimmed
        }
        scheduleSuggestion()
    }

    private func scheduleSuggestion() {
        guard settings.autoSuggest, settings.hasLLM else { return }
        suggestWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.generateSuggestions()
        }
        suggestWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func generateSuggestions() {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.hasLLM, !text.isEmpty else {
            if !settings.hasLLM {
                status = "Add an LLM API key in Settings to get suggestions."
            }
            return
        }
        isSuggesting = true
        let client = LLMClient(baseURL: settings.baseURL, model: settings.model,
                               apiKey: settings.apiKey, provider: settings.provider)
        Task {
            do {
                let result = try await client.suggestFollowUps(for: text, context: settings.context)
                self.suggestions = result
                self.status = "Suggestions updated"
            } catch {
                self.status = "Suggest error: \(error.localizedDescription)"
            }
            self.isSuggesting = false
        }
    }

    func clearTranscript() {
        transcript = ""
        partial = ""
        suggestions = []
    }
}
