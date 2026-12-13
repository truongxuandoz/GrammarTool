import Foundation

public struct GrammarSuggestion: Codable, Equatable, Identifiable {
    public var id: String { "\(original)->\(suggestion)" }
    public let original: String
    public let suggestion: String
    public let kind: String
    public let message: String
}

public struct BandSynonymEntry: Codable, Identifiable {
    public var id: String { word }
    public let word: String
    public let pos: String
    public let cefr: String
    public let meaning_vi: String
    public let usage_note_vi: String
    public let example: String
}

public struct BandSynonymResult: Codable {
    public let target_word: String
    public let summary_vi: String
    public let band_5_6: [BandSynonymEntry]
    public let band_65_75: [BandSynonymEntry]
    public let band_8_plus: [BandSynonymEntry]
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

/// Lightweight OpenAI-compatible HTTP client for checking grammar, rewriting, synonyms & explanations.
public final class AiGrammarClient {
    public static let shared = AiGrammarClient()
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 16
        self.session = URLSession(configuration: config)
    }

    public func checkGrammar(text: String) async throws -> [GrammarSuggestion] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.split(separator: " ").count >= 2 else { return [] }

        let targetLabel = SettingsStore.shared.targetLang == "en-GB"
            ? "British English (en-GB)"
            : "American English (en-US)"

        let system = """
        You are a fast, precise \(targetLabel) grammar checker like Grammarly. \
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
        case "professional", "formal":
            instruction = "Rewrite the following text into polished, concise professional business English."
        case "concise":
            instruction = "Rewrite the following text to be shorter, clearer, and more concise."
        case "friendly":
            instruction = "Rewrite the following text to sound warm, friendly, and polite."
        case "ielts":
            instruction = "Rewrite the following text into Band 8.0+ Academic / IELTS C1 English."
        case "vietlish":
            instruction = "Translate or convert this Vietnamese / Vietlish text into natural, idiomatic native English."
        default:
            instruction = "Rewrite the following English text so it sounds natural, fluent, and grammatically correct."
        }

        let system = "\(instruction) Return ONLY the rewritten text with no quotes or commentary."
        let raw = try await sendChat(system: system, user: text, temperature: 0.2, maxTokens: 512)
        return stripThinkTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func quickSynonyms(word: String, context: String) async throws -> [String] {
        let system = "Return ONLY a JSON array of 4 single-word English synonyms that best fit the context (no markdown, no explanation). Example: [\"great\",\"excellent\",\"solid\",\"impressive\"]"
        let user = "Word: \"\(word)\"\nContext: \"\(context)\""
        let raw = try await sendChat(system: system, user: user, temperature: 0.2, maxTokens: 120)
        let jsonStr = extractJsonArray(from: raw)
        guard let data = jsonStr.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    public func compareSynonymsByBand(word: String, context: String) async throws -> BandSynonymResult {
        let system = """
        You are an IELTS vocabulary coach for Vietnamese learners. \
        Compare synonyms for the word across 3 tiers: band_5_6 (B1 everyday), band_65_75 (B2 work/email), band_8_plus (C1-C2 academic). \
        Include EXACTLY 2 words per tier (6 total). Keep usage_note_vi under 16 words. No emojis. \
        Return ONLY valid JSON with exact keys: \
        {"target_word":"\(word)","summary_vi":"<1 Vietnamese sentence>","band_5_6":[{"word":"","pos":"adj","cefr":"B1","meaning_vi":"","usage_note_vi":"","example":""}],"band_65_75":[...],"band_8_plus":[...]}
        """
        let user = context.isEmpty ? "Word: \(word)" : "Word: \(word)\nContext: \(context)"
        let raw = try await sendChat(system: system, user: user, temperature: 0.25, maxTokens: 1600)
        let jsonStr = extractJsonObject(from: raw)
        guard let data = jsonStr.data(using: .utf8) else {
            throw NSError(domain: "GrammarTool", code: 500, userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
        }
        return try JSONDecoder().decode(BandSynonymResult.self, from: data)
    }

    public func explainVietnamese(original: String, suggestion: String, context: String) async throws -> String {
        let system = "Bạn là gia sư tiếng Anh. Giải thích ngắn gọn 1-2 câu tiếng Việt (không emoji) tại sao cần sửa lỗi này."
        let user = "Câu: \"\(context)\"\nSửa: \"\(original)\" -> \"\(suggestion)\""
        let raw = try await sendChat(system: system, user: user, temperature: 0.1, maxTokens: 256)
        return stripThinkTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func testConnection() async throws -> Bool {
        let res = try await sendChat(system: "Reply OK", user: "Ping", temperature: 0.0, maxTokens: 8)
        return !res.isEmpty
    }

    private func sendChat(system: String, user: String, temperature: Double, maxTokens: Int) async throws -> String {
        let store = SettingsStore.shared
        guard !store.apiKey.isEmpty else {
            throw NSError(domain: "GrammarTool", code: 401, userInfo: [
                NSLocalizedDescriptionKey: "Chưa có API Key"
            ])
        }

        let base = store.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw NSError(domain: "GrammarTool", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "URL không hợp lệ"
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
                NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"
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

    private func extractJsonObject(from raw: String) -> String {
        let clean = stripThinkTags(raw)
        if let start = clean.firstIndex(of: "{"),
           let end = clean.lastIndex(of: "}"),
           start <= end {
            return String(clean[start...end])
        }
        return "{}"
    }
}
