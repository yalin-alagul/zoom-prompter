import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("Interview context") {
                TextEditor(text: $settings.context)
                    .font(.system(size: 13))
                    .frame(height: 70)
                Text("Paste the role, job description, or candidate background. It's sent to the LLM with each suggestion request so follow-ups stay on target. Leave empty to skip.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Follow-up suggestions (optional)") {
                Picker("Provider", selection: $settings.provider) {
                    Text("Anthropic (Claude)").tag("anthropic")
                    Text("OpenAI-compatible").tag("openai")
                }
                .onChange(of: settings.provider) { _, newValue in
                    applyProviderDefaults(newValue)
                }

                TextField("API key", text: $settings.apiKey)
                    .textContentType(.password)
                TextField("Base URL", text: $settings.baseURL)
                    .textContentType(.URL)
                TextField("Model", text: $settings.model)
                Text(helpText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Toggle("Suggest follow-ups automatically", isOn: $settings.autoSuggest)
            }

            Section("Transcription") {
                Toggle("On-device recognition (private, no cloud)", isOn: $settings.onDevice)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 520)
    }

    private var helpText: String {
        switch settings.provider {
        case "anthropic":
            return "Uses Claude via Anthropic's API. Paste your API key (sk-ant-…) from console.anthropic.com."
        default:
            return "Any OpenAI-compatible endpoint works (OpenAI, LM Studio, Ollama, etc.). Your key is stored in the Keychain."
        }
    }

    private func applyProviderDefaults(_ provider: String) {
        if provider == "anthropic" {
            if settings.baseURL == "https://api.openai.com/v1" {
                settings.baseURL = "https://api.anthropic.com"
            }
            if settings.model == "gpt-4o-mini" {
                settings.model = "claude-sonnet-4-5"
            }
        } else {
            if settings.baseURL == "https://api.anthropic.com" {
                settings.baseURL = "https://api.openai.com/v1"
            }
            if settings.model == "claude-sonnet-4-5" {
                settings.model = "gpt-4o-mini"
            }
        }
    }
}
