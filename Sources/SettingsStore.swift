import Foundation
import Combine

/// Persisted user configuration. The API key lives in the Keychain; the rest in UserDefaults.
final class SettingsStore: ObservableObject {
    private enum Keys {
        static let baseURL = "baseURL"
        static let model = "model"
        static let provider = "provider"
        static let fastMode = "llmFastMode"
        static let interviewRole = "interviewRole"
        static let followUpLength = "followUpLength"
        static let savedFollowUps = "savedFollowUps"
        static let autoSuggest = "autoSuggest"
        static let transcriptionEngine = "transcriptionEngine"
        static let deepgramAPIKey = "deepgramAPIKey"
        static let transcriptionVocabulary = "transcriptionVocabulary"
        static let onDevice = "onDevice"
        static let referenceLookupEnabled = "referenceLookupEnabled"
        static let context = "context"
        static let apiKey = "llmApiKey"
    }

    @Published var baseURL: String {
        didSet {
            UserDefaults.standard.set(baseURL, forKey: Keys.baseURL)
            if baseURL != oldValue { fastMode = false }
        }
    }

    @Published var model: String {
        didSet {
            UserDefaults.standard.set(model, forKey: Keys.model)
            if model != oldValue { fastMode = false }
        }
    }

    @Published var provider: String {
        didSet {
            guard provider != oldValue else { return }
            fastMode = false
            UserDefaults.standard.set(provider, forKey: Keys.provider)
            apiKey = Keychain.get(keychainAccount) ?? ""
        }
    }

    @Published var fastMode: Bool {
        didSet { UserDefaults.standard.set(fastMode, forKey: Keys.fastMode) }
    }

    @Published var interviewRole: InterviewRole {
        didSet { UserDefaults.standard.set(interviewRole.rawValue, forKey: Keys.interviewRole) }
    }

    @Published var followUpLength: FollowUpLength {
        didSet { UserDefaults.standard.set(followUpLength.rawValue, forKey: Keys.followUpLength) }
    }

    @Published var savedFollowUps: [String] {
        didSet { UserDefaults.standard.set(savedFollowUps, forKey: Keys.savedFollowUps) }
    }

    @Published var autoSuggest: Bool {
        didSet { UserDefaults.standard.set(autoSuggest, forKey: Keys.autoSuggest) }
    }

    @Published var transcriptionEngine: TranscriptionEngine {
        didSet { UserDefaults.standard.set(transcriptionEngine.rawValue, forKey: Keys.transcriptionEngine) }
    }

    @Published var deepgramAPIKey: String {
        didSet {
            if deepgramAPIKey.isEmpty {
                Keychain.delete(Keys.deepgramAPIKey)
            } else {
                Keychain.set(deepgramAPIKey, for: Keys.deepgramAPIKey)
            }
        }
    }

    @Published var transcriptionVocabulary: String {
        didSet { UserDefaults.standard.set(transcriptionVocabulary, forKey: Keys.transcriptionVocabulary) }
    }

    @Published var onDevice: Bool {
        didSet { UserDefaults.standard.set(onDevice, forKey: Keys.onDevice) }
    }

    @Published var referenceLookupEnabled: Bool {
        didSet { UserDefaults.standard.set(referenceLookupEnabled, forKey: Keys.referenceLookupEnabled) }
    }

    @Published var context: String {
        didSet { UserDefaults.standard.set(context, forKey: Keys.context) }
    }

    @Published var apiKey: String {
        didSet {
            if apiKey.isEmpty {
                Keychain.delete(keychainAccount)
            } else {
                Keychain.set(apiKey, for: keychainAccount)
            }
        }
    }

    init() {
        let defaults = UserDefaults.standard
        let savedProvider = defaults.string(forKey: Keys.provider) ?? "openai"
        provider = savedProvider
        baseURL = defaults.string(forKey: Keys.baseURL) ?? LLMModelPreset.defaultEndpoint(for: savedProvider)
        model = defaults.string(forKey: Keys.model) ?? LLMModelPreset.recommended(for: savedProvider).rawValue
        fastMode = defaults.bool(forKey: Keys.fastMode)
        interviewRole = defaults.string(forKey: Keys.interviewRole)
            .flatMap(InterviewRole.init(rawValue:)) ?? .interviewee
        followUpLength = defaults.string(forKey: Keys.followUpLength)
            .flatMap(FollowUpLength.init(rawValue:)) ?? .concise
        savedFollowUps = defaults.stringArray(forKey: Keys.savedFollowUps) ?? []
        autoSuggest = defaults.object(forKey: Keys.autoSuggest) as? Bool ?? false
        transcriptionEngine = defaults.string(forKey: Keys.transcriptionEngine)
            .flatMap(TranscriptionEngine.init(rawValue:)) ?? .apple
        deepgramAPIKey = Keychain.get(Keys.deepgramAPIKey) ?? ""
        transcriptionVocabulary = defaults.string(forKey: Keys.transcriptionVocabulary) ?? ""
        onDevice = defaults.object(forKey: Keys.onDevice) as? Bool ?? true
        referenceLookupEnabled = defaults.object(forKey: Keys.referenceLookupEnabled) as? Bool ?? true
        context = defaults.string(forKey: Keys.context) ?? ""
        let account = Keys.apiKey + "." + savedProvider
        let savedKey = Keychain.get(account)
        let legacyKey = Keychain.get(Keys.apiKey)
        apiKey = savedKey ?? legacyKey ?? ""
        if let legacyKey, savedKey != nil || Keychain.set(legacyKey, for: account) {
            Keychain.delete(Keys.apiKey)
        }
    }

    private var keychainAccount: String { Keys.apiKey + "." + provider }

    var hasLLM: Bool {
        !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (provider == "openai" && isLocalEndpoint))
    }

    /// True when the base URL points at a local/self-hosted server (no key needed).
    var isLocalEndpoint: Bool {
        Self.isLocalHost(URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host ?? "")
    }

    static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host == "127.0.0.1" || host == "[::1]" || host.hasSuffix(".local")
    }
}

enum LLMModelPreset: String {
    case haiku = "claude-haiku-5-5"
    case sonnet = "claude-sonnet-5-5"
    case opus = "claude-opus-5-5"
    case mini = "gpt-5.4-mini"
    case sol = "gpt-6.2-sol"

    var title: String {
        switch self {
        case .haiku: return "Claude Haiku 5.5 — Quick follow-ups"
        case .sonnet: return "Claude Sonnet 5.5 — More nuanced follow-ups"
        case .opus: return "Claude Opus 5.5 — Supports paid Fast mode"
        case .mini: return "GPT-5.4 mini — Quick follow-ups"
        case .sol: return "GPT-6.2 Sol — Supports paid Fast mode"
        }
    }

    static func recommended(for provider: String) -> Self {
        provider == "anthropic" ? .haiku : .mini
    }

    static func options(for provider: String) -> [Self] {
        provider == "anthropic" ? [.haiku, .sonnet, .opus] : [.mini, .sol]
    }

    static func defaultEndpoint(for provider: String) -> String {
        provider == "anthropic" ? "https://api.anthropic.com" : "https://api.openai.com/v1"
    }

    static func forEndpoint(_ endpoint: URL, provider: String, model: String) -> Self? {
        let officialHost = provider == "anthropic" ? "api.anthropic.com" : "api.openai.com"
        guard endpoint.scheme == "https", endpoint.host?.lowercased() == officialHost,
              endpoint.port == nil || endpoint.port == 443 else { return nil }
        return options(for: provider).first { $0.rawValue == model }
    }

    var supportsFastMode: Bool { self == .opus || self == .sol }
}


enum TranscriptionEngine: String {
    case apple
    case deepgram
}


enum FollowUpLength: String {
    case concise
    case detailed
}


enum InterviewRole: String, CaseIterable {
    case interviewer
    case interviewee

    var title: String {
        self == .interviewee ? "Interviewee" : "Interviewer"
    }

    var actionTitle: String {
        self == .interviewee ? "Answer" : "Suggest"
    }

    var resultTitle: String {
        self == .interviewee ? "Draft answer" : "Follow-up questions"
    }
}
