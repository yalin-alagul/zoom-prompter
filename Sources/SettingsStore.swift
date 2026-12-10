import Foundation
import Combine

/// Persisted user configuration. The API key lives in the Keychain; the rest in UserDefaults.
final class SettingsStore: ObservableObject {
    private enum Keys {
        static let baseURL = "baseURL"
        static let model = "model"
        static let provider = "provider"
        static let autoSuggest = "autoSuggest"
        static let onDevice = "onDevice"
        static let context = "context"
        static let apiKey = "llmApiKey"
    }

    @Published var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: Keys.baseURL) }
    }

    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: Keys.model) }
    }

    @Published var provider: String {
        didSet { UserDefaults.standard.set(provider, forKey: Keys.provider) }
    }

    @Published var autoSuggest: Bool {
        didSet { UserDefaults.standard.set(autoSuggest, forKey: Keys.autoSuggest) }
    }

    @Published var onDevice: Bool {
        didSet { UserDefaults.standard.set(onDevice, forKey: Keys.onDevice) }
    }

    @Published var context: String {
        didSet { UserDefaults.standard.set(context, forKey: Keys.context) }
    }

    @Published var apiKey: String {
        didSet {
            if apiKey.isEmpty {
                Keychain.delete(Keys.apiKey)
            } else {
                Keychain.set(apiKey, for: Keys.apiKey)
            }
        }
    }

    init() {
        let defaults = UserDefaults.standard
        baseURL = defaults.string(forKey: Keys.baseURL) ?? "https://api.openai.com/v1"
        model = defaults.string(forKey: Keys.model) ?? "gpt-4o-mini"
        provider = defaults.string(forKey: Keys.provider) ?? "openai"
        autoSuggest = defaults.object(forKey: Keys.autoSuggest) as? Bool ?? true
        onDevice = defaults.object(forKey: Keys.onDevice) as? Bool ?? true
        context = defaults.string(forKey: Keys.context) ?? ""
        apiKey = Keychain.get(Keys.apiKey) ?? ""
    }

    var hasLLM: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLocalEndpoint
    }

    /// True when the base URL points at a local/self-hosted server (no key needed).
    var isLocalEndpoint: Bool {
        let host = URL(string: baseURL)?.host?.lowercased() ?? ""
        return host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local")
    }
}
