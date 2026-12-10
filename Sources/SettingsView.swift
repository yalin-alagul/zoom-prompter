import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Follow-up suggestions (optional)") {
                TextField("API key", text: $model.settings.apiKey)
                    .textContentType(.password)
                TextField("Base URL", text: $model.settings.baseURL)
                    .textContentType(.URL)
                TextField("Model", text: $model.settings.model)
                Text("Any OpenAI-compatible endpoint works (OpenAI, LM Studio, Ollama, etc.). Your key is stored in the Keychain, not in plain text.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Toggle("Suggest follow-ups automatically", isOn: $model.settings.autoSuggest)
            }

            Section("Transcription") {
                Toggle("On-device recognition (private, no cloud)", isOn: $model.settings.onDevice)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 320)
    }
}
