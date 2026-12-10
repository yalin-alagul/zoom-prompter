import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var referenceLibrary: ReferenceLibrary
    @State private var showingReferenceImporter = false
    @State private var referenceImportError: String?

    var body: some View {
        Form {
            Section("Interview context") {
                TextEditor(text: $settings.context)
                    .font(.system(size: 13))
                    .frame(height: 150)
                    .accessibilityLabel("Interview context")
                Text("Saved on this Mac. The full context is included in each answer or follow-up request.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Reference library") {
                Toggle("Look up references for answers and follow-ups", isOn: $settings.referenceLookupEnabled)
                Button("Import Files or Folder…") { showingReferenceImporter = true }
                    .disabled(referenceLibrary.isUpdating)
                if referenceLibrary.isUpdating {
                    ProgressView("Indexing references…").controlSize(.small)
                }
                ForEach(referenceLibrary.documents) { document in
                    HStack {
                        Text(document.name)
                            .lineLimit(1)
                            .help(document.name)
                        Spacer()
                        Button {
                            referenceImportError = nil
                            Task { await referenceLibrary.remove(document) }
                        } label: {
                            Label("Remove \(document.name)", systemImage: "trash")
                                .labelStyle(.iconOnly)
                        }
                        .disabled(referenceLibrary.isUpdating)
                    }
                }
                if let error = referenceImportError ?? referenceLibrary.status {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                Text("Import PDFs, text, CSV, TSV, or source files. The index stays on this Mac. Answer and Suggest send up to five matching excerpts to the configured provider.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Interview assistance (optional)") {
                Picker("Provider", selection: $settings.provider) {
                    Text("Anthropic (Claude)").tag("anthropic")
                    Text("OpenAI-compatible").tag("openai")
                }
                .onChange(of: settings.provider) { previous, current in
                    if settings.baseURL == LLMModelPreset.defaultEndpoint(for: previous) {
                        settings.baseURL = LLMModelPreset.defaultEndpoint(for: current)
                        settings.model = LLMModelPreset.recommended(for: current).rawValue
                    }
                }

                SecureField("API key", text: $settings.apiKey)
                    .textContentType(.password)
                TextField("Base URL", text: $settings.baseURL)
                    .textContentType(.URL)
                TextField("Model", text: $settings.model)
                LabeledContent("Model presets") {
                    Menu("Choose Model") {
                        ForEach(LLMModelPreset.options(for: settings.provider), id: \.self) { preset in
                            Button(preset.title) { settings.model = preset.rawValue }
                        }
                    }
                }
                Toggle("API Fast mode", isOn: $settings.fastMode)
                    .disabled(!supportsFastMode)
                Text(fastModeHelp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(helpText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Picker("Response length", selection: $settings.followUpLength) {
                    Text("Concise").tag(FollowUpLength.concise)
                    Text("Detailed").tag(FollowUpLength.detailed)
                }
                Toggle("Generate responses automatically", isOn: $settings.autoSuggest)
                Text("Each request includes up to \(SuggestionInput.transcriptLimit.formatted()) recent transcript characters, including live text. The prompter shows the actual counts for the last request.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Transcription") {
                Picker("Speech recognition", selection: $settings.transcriptionEngine) {
                    Text("Apple Speech").tag(TranscriptionEngine.apple)
                    Text("Deepgram Nova-3").tag(TranscriptionEngine.deepgram)
                }
                if settings.transcriptionEngine == .apple {
                    Toggle("Require on-device recognition", isOn: $settings.onDevice)
                } else {
                    SecureField("Deepgram API key", text: $settings.deepgramAPIKey)
                        .textContentType(.password)
                    LabeledContent("Vocabulary hints") {
                        TextEditor(text: $settings.transcriptionVocabulary)
                            .font(.body)
                            .frame(height: 64)
                            .accessibilityLabel("Vocabulary hints, one per line")
                    }
                    Text("Optional names or technical terms, one per line. Nova-3 sends system audio and these hints to Deepgram. API usage may be billed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Transcription settings take effect the next time you start listening.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 620)
        .task { await referenceLibrary.load() }
        .fileImporter(isPresented: $showingReferenceImporter,
                      allowedContentTypes: [.folder, .pdf, .text, .sourceCode, .data],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                referenceImportError = nil
                Task { await referenceLibrary.importFiles(urls) }
            case .failure(let error):
                referenceImportError = error.localizedDescription
            }
        }
    }

    private var helpText: String {
        switch settings.provider {
        case "anthropic":
            return "Uses Claude via Anthropic's API. Paste your API key (sk-ant-…) from console.anthropic.com."
        default:
            return "Any OpenAI-compatible endpoint works (OpenAI, LM Studio, Ollama, etc.). Your key is stored in the Keychain."
        }
    }

    private var supportsFastMode: Bool {
        guard let endpoint = URL(string: settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return LLMModelPreset.forEndpoint(
            endpoint, provider: settings.provider,
            model: settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        )?.supportsFastMode == true
    }

    private var fastModeHelp: String {
        let model = settings.provider == "anthropic" ? "Claude Opus 5.5" : "GPT-6.2 Sol"
        return supportsFastMode
            ? "Fast mode costs extra and depends on provider availability."
            : "Paid Fast mode requires \(model) on the provider’s own API."
    }
}
