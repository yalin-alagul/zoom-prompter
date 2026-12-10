import Foundation

/// Thin OpenAI-compatible chat client (works with OpenAI, local servers like
/// llama.cpp / Ollama / LM Studio, and any provider exposing /chat/completions).
struct LLMClient {
    let baseURL: String
    let model: String
    let apiKey: String

    private struct Message: Codable {
        let role: String
        let content: String
    }

    private struct Request: Codable {
        let model: String
        let messages: [Message]
        let temperature: Double
    }

    private struct Response: Codable {
        struct Choice: Codable {
            struct Message: Codable {
                let content: String?
            }
            let message: Message
        }
        let choices: [Choice]
    }

    private static let systemPrompt = """
    You are a concise, helpful coach for a person who is conducting a job interview. \
    Based on the candidate's most recent answer in the transcript below, suggest 2 or 3 short \
    follow-up questions or points to probe, or a quick note about what to verify. \
    Keep each suggestion under 18 words. Put each suggestion on its own line starting with a hyphen. \
    Do not add any other commentary, preamble, or explanation.
    """

    /// Returns a list of follow-up suggestions for the given transcript.
    func suggestFollowUps(for transcript: String) async throws -> [String] {
        let endpoint = normalizedEndpoint()
        guard let url = URL(string: endpoint) else {
            throw LLMError.invalidURL(endpoint)
        }

        let trimmed = String(transcript.suffix(6000))
        let body = Request(
            model: model,
            messages: [
                Message(role: "system", content: Self.systemPrompt),
                Message(role: "user", content: "Transcript:\n" + trimmed),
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
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw LLMError.server(message)
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let content = decoded.choices.first?.message.content else {
            return []
        }
        return Self.parseLines(content)
    }

    private func normalizedEndpoint() -> String {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") { return base }
        if base.hasSuffix("/v1") { return base + "/chat/completions" }
        return base + "/v1/chat/completions"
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
