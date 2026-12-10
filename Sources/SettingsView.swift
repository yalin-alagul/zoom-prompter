import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("Follow-up suggestions (optional)") {
                Picker("Provider", selection: $model.settings.provider) {
                    Text("Anthropic (Claude)").tag("anthropic")
                    Text("OpenAI-compatible").tag("openai")
                }
                .onChange(of: model.settings.provider) { _, newValue in
                    applyProviderDefaults(newValue)
                }

                TextField("API key", text: $model.settings.apiKey)
                    .textContentType(.password)
                TextField("Base URL", text: $model.settings.baseURL)
                    .textContentType(.URL)
                TextField("Model", text: $model.settings.model)
                Text(helpText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Toggle("Suggest follow-ups automatically", isOn: $model.settings.autoSuggest)
            }

            Section("Transcription") {
                Toggle("On-device recognition (private, no cloud)", isOn: $model.settings.onDevice)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 360)
    }

    private var helpText: String {
        switch model.settings.provider {
        case "anthropic":
            return "Uses Claude via Anthropic's API. Paste your API key (sk-ant-…) from console.anthropic.com."
        default:
            return "Any OpenAI-compatible endpoint works (OpenAI, LM Studio, Ollama, etc.). Your key is stored in the Keychain."
        }
    }

    private func applyProviderDefaults(_ provider: String) {
        if provider == "anthropic" {
            if model.settings.baseURL == "https://api.openai.com/v1" {
                model.settings.baseURL = "https://api.anthropic.com"
            }
            if model.settings.model == "gpt-4o-mini" {
                model.settings.model = "claude-sonnet-4-5"
            }
        } else {
            if model.settings.baseURL == "https://api.anthropic.com" {
                model.settings.baseURL = "https://api.openai.com/v1"
            }
            if model.settings.model == "claude-sonnet-4-5" {
                model.settings.model = "gpt-4o-mini"
            }
        }
    }
}
