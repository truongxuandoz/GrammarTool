import Foundation

public struct GrammarSuggestion: Codable, Equatable {
    public let original: String
    public let suggestion: String
    public let kind: String
    public let message: String
}

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    let model: String
    let stream: Bool
    let temperature: Double
    let max_tokens: Int
    let messages: [Message]
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }
    let choices: [Choice]
}

/// Lightweight OpenAI-compatible HTTP client for checking grammar & rewriting sentences on iOS/iPadOS.
public final class AiGrammarClient {
    public static let shared = AiGrammarClient()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        self.session = URLSession(configuration: config)
    }

    public func checkGrammar(text: String) async throws -> [GrammarSuggestion] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.split(separator: " ").count >= 2 else { return [] }

        let targetLabel = SettingsStore.shared.targetLang == "en-GB"
            ? "British English (en-GB)"
            : "American English (en-US)"

        let system = """
        You are a fast, precise \(targetLabel) grammar checker like Grammarly Keyboard. \
        Find genuine grammar, spelling, tense, article, preposition, or agreement errors. \
        Return ONLY a valid JSON array (no markdown fences, no extra text). If no errors, return []. \
        Each item MUST have keys: {"original":"<exact substring>","suggestion":"<corrected replacement>","kind":"<Grammar|Spelling|Tense|Style>","message":"<short explanation>"}. \
        Keep original as the shortest exact span needed to fix the error.
        """

        let raw = try await sendChat(system: system, user: trimmed, temperature: 0.0, maxTokens: 512)
        let jsonStr = extractJsonArray(from: raw)
        guard let data = jsonStr.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([GrammarSuggestion].self, from: data)) ?? []
    }

    public func rewrite(text: String, tone: String) async throws -> String {
        let instruction: String
        switch tone {
        case "professional":
            instruction = "Rewrite the following text into polished, concise professional business English."
        case "concise":
            instruction = "Rewrite the following text to be shorter, clearer, and more concise."
        case "vietlish":
            instruction = "Translate or convert this Vietnamese / Vietlish text into natural, idiomatic native English."
        default:
            instruction = "Rewrite the following English text so it sounds natural, fluent, and grammatically correct."
        }

        let system = "\(instruction) Return ONLY the rewritten text with no quotes or commentary."
        let raw = try await sendChat(system: system, user: text, temperature: 0.2, maxTokens: 512)
        return stripThinkTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sendChat(system: String, user: String, temperature: Double, maxTokens: Int) async throws -> String {
        let store = SettingsStore.shared
        guard !store.apiKey.isEmpty else {
            throw NSError(domain: "GrammarTool", code: 401, userInfo: [
                NSLocalizedDescriptionKey: "Missing API Key. Open GrammarTool app to configure."
            ])
        }

        let base = store.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw NSError(domain: "GrammarTool", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Invalid AI Gateway URL."
            ])
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(store.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body = ChatRequest(
            model: store.model,
            stream: false,
            temperature: temperature,
            max_tokens: maxTokens,
            messages: [
                .init(role: "system", content: system),
                .init(role: "user", content: user)
            ]
        )
        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "GrammarTool", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "AI Gateway HTTP \(http.statusCode)"
            ])
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        return decoded.choices.first?.message.content ?? ""
    }

    private func stripThinkTags(_ raw: String) -> String {
        if let range = raw.range(of: "</think>", options: .backwards) {
            return String(raw[range.upperBound...])
        }
        return raw
    }

    private func extractJsonArray(from raw: String) -> String {
        let clean = stripThinkTags(raw)
        if let start = clean.firstIndex(of: "["),
           let end = clean.lastIndex(of: "]"),
           start <= end {
            return String(clean[start...end])
        }
        return "[]"
    }
}
