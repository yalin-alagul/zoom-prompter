import Foundation

/// Chat client supporting OpenAI-compatible endpoints and Anthropic's Messages
/// API (Claude). Local servers (LM Studio / Ollama / llama.cpp) work through the
/// OpenAI-compatible path with no key.
struct LLMClient {
    let baseURL: String
    let model: String
    let apiKey: String
    let provider: String

    private struct Message: Codable {
        let role: String
        let content: String
    }

    private struct OpenAIRequest: Codable {
        let model: String
        let messages: [Message]
        let temperature: Double
    }

    private struct OpenAIResponse: Codable {
        struct Choice: Codable {
            struct Message: Codable {
                let content: String?
            }
            let message: Message
        }
        let choices: [Choice]
    }

    private struct AnthropicRequest: Codable {
        let model: String
        let max_tokens: Int
        let system: String
        let messages: [Message]
    }

    private struct AnthropicResponse: Codable {
        struct Content: Codable {
            let type: String
            let text: String
        }
        let content: [Content]
    }

    private static let systemPrompt = """
    You are a concise, helpful coach for a person who is conducting a job interview. \
    Based on the candidate's most recent answer in the transcript below, suggest 2 or 3 short \
    follow-up questions or points to probe, or a quick note about what to verify. \
    Keep each suggestion under 18 words. Put each suggestion on its own line starting with a hyphen. \
    Do not add any other commentary, preamble, or explanation.
    """

    /// Returns a list of follow-up suggestions for the given transcript,
    /// grounded in the optional interview context.
    func suggestFollowUps(for transcript: String, context: String) async throws -> [String] {
        if provider == "anthropic" {
            return try await suggestAnthropic(for: transcript, context: context)
        }
        return try await suggestOpenAI(for: transcript, context: context)
    }

    private func suggestOpenAI(for transcript: String, context: String) async throws -> [String] {
        let endpoint = openAIEndpoint()
        guard let url = URL(string: endpoint) else {
            throw LLMError.invalidURL(endpoint)
        }

        let body = OpenAIRequest(
            model: model,
            messages: [
                Message(role: "system", content: Self.systemPrompt),
                Message(role: "user", content: userContent(transcript: transcript, context: context)),
            ],
            temperature: 0.4
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response: response, data: data)

        let decoded = try JSONDecoder().decode(OpenAIResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content else {
            return []
        }
        return Self.parseLines(content)
    }

    private func suggestAnthropic(for transcript: String, context: String) async throws -> [String] {
        let endpoint = anthropicEndpoint()
        guard let url = URL(string: endpoint) else {
            throw LLMError.invalidURL(endpoint)
        }

        let body = AnthropicRequest(
            model: model,
            max_tokens: 400,
            system: Self.systemPrompt,
            messages: [
                Message(role: "user", content: userContent(transcript: transcript, context: context)),
            ]
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response: response, data: data)

        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        guard let text = decoded.content.first(where: { $0.type == "text" })?.text else {
            return []
        }
        return Self.parseLines(text)
    }

    private func userContent(transcript: String, context: String) -> String {
        let transcriptText = "Transcript:\n" + String(transcript.suffix(6000))
        let contextText = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !contextText.isEmpty else { return transcriptText }
        return "Interview context:\n" + contextText + "\n\n" + transcriptText
    }

    private func openAIEndpoint() -> String {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { return base }
        if base.hasSuffix("/v1") { return base + "/chat/completions" }
        return base + "/v1/chat/completions"
    }

    private func anthropicEndpoint() -> String {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1/messages") { return base }
        if base.hasSuffix("/v1") { return base + "/messages" }
        return base + "/v1/messages"
    }

    private static func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else {
            return
        }
        let message = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
        throw LLMError.server(message)
    }

    private static func parseLines(_ content: String) -> [String] {
        content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { line in
                // Strip leading bullet markers like "-", "•", "1.", "2."
                var s = line
                while let first = s.first, first == "-" || first == "•" || first == "*" {
                    s.removeFirst()
                    s = s.trimmingCharacters(in: .whitespaces)
                }
                if let dotIndex = s.firstIndex(of: "."), s.prefix(upTo: dotIndex).allSatisfy(\.isNumber) {
                    s = String(s[s.index(after: dotIndex)...]).trimmingCharacters(in: .whitespaces)
                }
                return s
            }
            .filter { !$0.isEmpty }
    }
}

enum LLMError: LocalizedError {
    case invalidURL(String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid endpoint URL: \(url)"
        case .server(let message):
            return "Server error: \(message)"
        }
    }
}
