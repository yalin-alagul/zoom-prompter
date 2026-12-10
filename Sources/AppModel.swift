import Foundation
import Combine

/// Central coordinator: owns capture + transcription + suggestion generation
/// and exposes state to the SwiftUI views.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var isCapturing = false
    @Published private(set) var isChangingCapture = false
    @Published var transcript = ""
    @Published private(set) var compactedSummary = ""
    @Published var partial = ""
    @Published var suggestions: [String] = []
    @Published var status = "Idle"
    @Published private(set) var lastSuggestionInput: SuggestionInput.Summary?
    @Published private(set) var lastRequestWasCompaction = false
    @Published private(set) var isCompacting = false
    @Published var isSuggesting = false
    @Published private(set) var isAutoSuggesting = false

    let settings = SettingsStore()
    let referenceLibrary = ReferenceLibrary()

    private var capturer: AudioCapturer?
    private var transcriber: (any LiveTranscribing)?
    private var panelController: PrompterPanelController?
    private var suggestWorkItem: DispatchWorkItem?
    private var suggestionTask: Task<Void, Never>?
    private var startupFailure: String?

    func toggle() {
        isCapturing ? stop() : start()
    }

    func start() {
        guard !isCapturing, !isChangingCapture else { return }
        isChangingCapture = true
        startupFailure = nil
        status = "Requesting permissions…"
        Task { await begin() }
    }

    func stop() {
        guard isCapturing else { return }
        isCapturing = false
        isChangingCapture = true
        suggestWorkItem?.cancel()
        let transcriber = transcriber
        let capturer = capturer
        self.transcriber = nil
        self.capturer = nil
        if !partial.isEmpty {
            transcript = [transcript, partial].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        partial = ""
        transcriber?.stop()
        Task {
            await capturer?.stop()
            isChangingCapture = false
        }
        status = "Stopped"
    }

    func showPanel() {
        if panelController == nil {
            panelController = PrompterPanelController(model: self)
        }
        panelController?.show()
    }

    var interviewRole: InterviewRole { settings.interviewRole }

    func setInterviewRole(_ role: InterviewRole) {
        guard role != interviewRole else { return }
        settings.interviewRole = role
        suggestWorkItem?.cancel()
        if isSuggesting {
            suggestionTask?.cancel()
            suggestionTask = nil
            isSuggesting = false
            isAutoSuggesting = false
        }
        suggestions = []
        if !lastRequestWasCompaction { lastSuggestionInput = nil }
        if !isCompacting { status = "\(role.title) mode" }
    }

    func suggestNow() {
        guard !isSuggesting || isAutoSuggesting else { return }
        suggestWorkItem?.cancel()
        generateSuggestions(automatically: false)
    }

    private func begin() async {
        defer { isChangingCapture = false }
        let engine = settings.transcriptionEngine
        let onDevice = settings.onDevice
        let transcriber: any LiveTranscribing

        switch engine {
        case .apple:
            let apple = SpeechTranscriber()
            guard await apple.requestAuthorization() else {
                status = "Speech recognition permission denied."
                return
            }
            transcriber = apple
        case .deepgram:
            let key = settings.deepgramAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                status = "Add a Deepgram API key in Settings to use Nova-3."
                return
            }
            transcriber = DeepgramTranscriber(apiKey: key, vocabulary: settings.transcriptionVocabulary)
        }

        let capturer = AudioCapturer(sampleRate: DeepgramTranscriber.sampleRate, channelCount: 1)
        let screenOK = capturer.requestScreenRecordingPermission()
        guard screenOK else {
            status = "Screen Recording permission is required to capture Zoom audio."
            return
        }

        transcriber.onPartial = { [weak self] text in
            guard let self, self.partial != text else { return }
            self.partial = text
            if self.isCapturing { self.scheduleSuggestion() }
        }
        transcriber.onFinal = { [weak self] text in
            self?.consume(final: text)
        }
        transcriber.onError = { [weak self] message in
            self?.captureFailed(message)
        }

        capturer.onSampleBuffer = { [weak transcriber] buffer in
            transcriber?.append(buffer)
        }
        capturer.onError = { [weak self] message in
            self?.captureFailed(message)
        }

        do {
            if let apple = transcriber as? SpeechTranscriber {
                try apple.start(localeIdentifier: "en-US", onDevice: onDevice)
            } else {
                transcriber.reset()
            }
            try await capturer.start()
        } catch {
            status = "Failed to start capture: \(error.localizedDescription)"
            transcriber.stop()
            await capturer.stop()
            return
        }

        if let startupFailure {
            transcriber.stop()
            await capturer.stop()
            partial = ""
            status = "Capture error: \(startupFailure)"
            return
        }
        self.transcriber = transcriber
        self.capturer = capturer
        isCapturing = true
        status = "Listening…"
        showPanel()
    }

    private func captureFailed(_ message: String) {
        guard isCapturing else {
            if isChangingCapture { startupFailure = message }
            return
        }
        stop()
        status = "Capture error: \(message)"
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
        if isCapturing { scheduleSuggestion() }
    }

    private func scheduleSuggestion() {
        guard settings.autoSuggest, settings.hasLLM else { return }
        suggestWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isCapturing, self.settings.autoSuggest else { return }
            self.generateSuggestions(automatically: true)
        }
        suggestWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private var conversationSoFar: String {
        [compactedSummary.isEmpty ? "" : "Earlier conversation summary:\n" + compactedSummary, transcript]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private var suggestionClient: LLMClient {
        LLMClient(baseURL: settings.baseURL, model: settings.model,
                  apiKey: settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                  provider: settings.provider, fastMode: settings.fastMode,
                  followUpLength: settings.followUpLength, interviewRole: interviewRole)
    }

    func compactConversation() {
        guard !isCompacting, !isSuggesting, !transcript.isEmpty else { return }
        guard settings.hasLLM else {
            status = "Configure a suggestion provider in Settings to compact the conversation."
            return
        }
        let priorTranscript = transcript
        let input = conversationSoFar
        let client = suggestionClient
        suggestWorkItem?.cancel()
        isCompacting = true
        status = "Compacting conversation…"
        suggestionTask = Task {
            defer {
                if !Task.isCancelled {
                    isCompacting = false
                    suggestionTask = nil
                }
            }
            do {
                let summary = try await client.compactTranscript(input) { counts in
                    guard !Task.isCancelled else { return }
                    self.lastRequestWasCompaction = true
                    self.lastSuggestionInput = counts
                }
                guard !Task.isCancelled else { return }
                guard !summary.isEmpty else {
                    status = "No summary returned. Your transcript is still here."
                    return
                }
                guard transcript.hasPrefix(priorTranscript) else { return }
                transcript = String(transcript.dropFirst(priorTranscript.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                compactedSummary = summary
                status = "Conversation compacted"
                if isCapturing && (!transcript.isEmpty || !partial.isEmpty) {
                    scheduleSuggestion()
                }
            } catch {
                guard !Task.isCancelled else { return }
                status = "Compact error: \(error.localizedDescription)"
            }
        }
    }

    private func generateSuggestions(automatically: Bool) {
        guard !isCompacting, !isSuggesting || (!automatically && isAutoSuggesting) else { return }
        let text = [conversationSoFar, partial]
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.hasLLM else {
            status = "Configure a suggestion provider in Settings."
            return
        }
        guard !text.isEmpty else {
            status = "No transcript yet — start listening first."
            return
        }
        suggestionTask?.cancel()
        isAutoSuggesting = automatically
        isSuggesting = true
        let role = interviewRole
        let requesting = role == .interviewee ? "Drafting answer…" : "Requesting follow-ups…"
        status = requesting
        let client = suggestionClient
        let context = settings.context
        let lookupEnabled = settings.referenceLookupEnabled
        suggestionTask = Task {
            defer {
                if !Task.isCancelled {
                    isSuggesting = false
                    isAutoSuggesting = false
                    suggestionTask = nil
                }
            }
            do {
                let references = lookupEnabled ? try await referenceLibrary.search(text) : []
                try Task.checkCancellation()
                let result = try await client.suggestFollowUps(
                    for: text, context: context, references: references
                ) { summary in
                    guard !Task.isCancelled else { return }
                    self.lastRequestWasCompaction = false
                    self.lastSuggestionInput = summary
                } onUpdate: { lines in
                    guard !Task.isCancelled else { return }
                    if self.suggestions != lines { self.suggestions = lines }
                    if self.status == requesting {
                        self.status = role == .interviewee ? "Receiving answer…" : "Receiving follow-ups…"
                    }
                }
                guard !Task.isCancelled else { return }
                self.suggestions = result
                if role == .interviewee {
                    self.status = result.isEmpty ? "No answer returned" : "Draft answer ready"
                } else {
                    self.status = result.isEmpty ? "No suggestions returned" : "Suggestions updated"
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.status = "\(role.actionTitle) error: \(error.localizedDescription)"
            }
        }
    }

    func saveSuggestions() {
        guard !isSuggesting, !suggestions.isEmpty else { return }
        var seen = Set<String>()
        settings.savedFollowUps = (suggestions + settings.savedFollowUps).filter { seen.insert($0).inserted }
        status = interviewRole == .interviewee ? "Answer saved" : "Follow-ups saved"
    }

    func clearConversation() {
        suggestWorkItem?.cancel()
        suggestionTask?.cancel()
        suggestionTask = nil
        isSuggesting = false
        isAutoSuggesting = false
        isCompacting = false
        transcriber?.reset()
        status = isCapturing ? "Chat cleared. Listening…" : "Chat cleared"
        transcript = ""
        compactedSummary = ""
        partial = ""
        suggestions = []
        lastSuggestionInput = nil
    }
}
