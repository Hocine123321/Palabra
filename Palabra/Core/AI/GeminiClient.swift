import Foundation

/// Talks to the Google Generative Language REST API (`v1beta`). The API key
/// goes only in the `x-goog-api-key` header, never the URL.
final class GeminiClient: AIClient, RetryHintProviding, @unchecked Sendable {
    private let session: URLSession
    private let baseURL: URL
    private let hintLock = NSLock()
    private var lastHint: TimeInterval?

    /// Returns (and clears) the wait Google asked for on the latest rate-limit response.
    func takeRetryHint() -> TimeInterval? {
        hintLock.lock(); defer { hintLock.unlock() }
        let hint = lastHint
        lastHint = nil
        return hint
    }

    init(session: URLSession = .shared, baseURL: URL = URL(string: "https://generativelanguage.googleapis.com/v1beta")!) {
        self.session = session
        self.baseURL = baseURL
    }

    func listModels(apiKey: String) async -> Result<[AIModel], AIError> {
        var all: [AIModel] = []
        var pageToken: String?
        var seenTokens = Set<String>()
        repeat {
            var comps = URLComponents(url: baseURL.appendingPathComponent("models"), resolvingAgainstBaseURL: false)!
            var items = [URLQueryItem(name: "pageSize", value: "1000")]
            if let pageToken { items.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            comps.queryItems = items
            var request = URLRequest(url: comps.url!)
            request.timeoutInterval = 30
            request.setValue(apiKey.trimmed, forHTTPHeaderField: "x-goog-api-key")

            switch await perform(request) {
            case .failure(let error):
                return .failure(error)
            case .success(let data):
                guard let page = try? JSONDecoder().decode(ModelsPage.self, from: data) else {
                    return .failure(.malformedResponse)
                }
                let usable = (page.models ?? []).filter { ($0.supportedGenerationMethods ?? []).contains("generateContent") }
                all.append(contentsOf: usable.map {
                    AIModel(id: $0.name, displayName: $0.displayName ?? $0.name, description: $0.description,
                            inputTokenLimit: $0.inputTokenLimit, outputTokenLimit: $0.outputTokenLimit)
                })
                pageToken = page.nextPageToken
                // A repeated token (or an absurd page count) would loop forever.
                if let token = pageToken, !seenTokens.insert(token).inserted || seenTokens.count > 50 { pageToken = nil }
            }
        } while pageToken != nil
        return .success(all)
    }

    func generateWord(_ input: String, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<WordContent, AIError> {
        let maxTokens = min(8192, model.outputTokenLimit ?? 8192)
        let firstBody = VocabularyResponseSchema.wordRequestBody(word: input, systemInstruction: VocabularyPrompts.wordSystemInstruction(for: language), maxOutputTokens: maxTokens, useSchema: true)

        switch await callGenerate(model: model, apiKey: apiKey, body: firstBody, timeout: 60) {
        case .success(let text):
            return decodeAndValidate(text, language: language)
        case .failure(let error) where shouldRetryWithoutSchema(error):
            let fallbackBody = VocabularyResponseSchema.wordRequestBody(word: input, systemInstruction: VocabularyPrompts.wordSystemInstructionWithSchemaDescribed(for: language), maxOutputTokens: maxTokens, useSchema: false)
            switch await callGenerate(model: model, apiKey: apiKey, body: fallbackBody, timeout: 60) {
            case .success(let text): return decodeAndValidate(text, language: language)
            case .failure(let error2): return .failure(error2)
            }
        case .failure(let error):
            return .failure(error)
        }
    }

    func sendChat(apiKey: String, model: AIModel, word: WordContent, history: [ChatMessage], newMessage: String, language: SupportedLanguage) async -> Result<String, AIError> {
        let maxTokens = min(4096, model.outputTokenLimit ?? 4096)
        var contents: [[String: Any]] = ChatHistoryBuilder.build(from: history).map {
            ["role": $0.role == .user ? "user" : "model", "parts": [["text": $0.text]]]
        }
        contents.append(["role": "user", "parts": [["text": newMessage]]])
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": VocabularyPrompts.chatSystemInstruction(for: word, language: language)]]],
            "contents": contents,
            "generationConfig": ["temperature": 0.6, "maxOutputTokens": maxTokens]
        ]
        switch await callGenerate(model: model, apiKey: apiKey, body: body, timeout: 45) {
        case .success(let text):
            let trimmed = text.trimmed
            return trimmed.isEmpty ? .failure(.malformedResponse) : .success(trimmed)
        case .failure(let error):
            return .failure(error)
        }
    }

    func synthesizeSpeech(_ text: String, apiKey: String, model: AIModel) async -> Result<Data, AIError> {
        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [["text": text]]
            ]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": ["voiceName": "Kore"]
                    ]
                ]
            ]
        ]
        let url = baseURL.appendingPathComponent("\(model.id):generateContent")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey.trimmed, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let bodyData = Self.encode(body) else { return .failure(.unknown(nil, "The request could not be built.")) }
        request.httpBody = bodyData

        switch await perform(request) {
        case .failure(let error): return .failure(error)
        case .success(let data): return extractAudio(from: data)
        }
    }

    func generateJSON(prompt: String, systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        await generateStructured(prompt: prompt, images: [], systemInstruction: systemInstruction, schema: schema, apiKey: apiKey, model: model, temperature: temperature)
    }

    func generateJSON(prompt: String, images: [AIImage], systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        let result = await generateStructured(prompt: prompt, images: images, systemInstruction: systemInstruction, schema: schema, apiKey: apiKey, model: model, temperature: temperature)
        if !images.isEmpty, case .failure(.unknown(400, let message)) = result, AIError.saysImagesAreRefused(message) {
            return .failure(.imagesUnsupported)
        }
        return result
    }

    /// The output cap of a structured call: 8192 unless the caller asked for more through `ArtifactOutputBudget.requestedTokens`,
    /// and never above what the model can write.
    static func structuredMaxTokens(model: AIModel, requested: Int?) -> Int {
        let wanted = max(8192, requested ?? 8192)
        return min(wanted, model.outputTokenLimit ?? wanted)
    }

    /// How long a structured call may wait for its (non-streamed) reply: 90 s as before, and longer for a big output budget,
    /// because the reply arrives only when the model has finished writing (about 100 tokens a second is a safe floor).
    static func structuredTimeout(maxTokens: Int) -> TimeInterval {
        // Callers that ask for nothing special (up to the old 8192 cap) keep exactly the old 90 seconds.
        guard maxTokens > 8192 else { return 90 }
        return min(300, max(90, Double(maxTokens) / 100 + 30))
    }

    private func generateStructured(prompt: String, images: [AIImage], systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        let maxTokens = Self.structuredMaxTokens(model: model, requested: ArtifactOutputBudget.requestedTokens)
        let timeout = Self.structuredTimeout(maxTokens: maxTokens)
        // The pictures go first, then the instruction about them.
        var parts: [[String: Any]] = images.map { ["inlineData": ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()]] }
        parts.append(["text": prompt])
        func body(useSchema: Bool) -> [String: Any] {
            var config: [String: Any] = ["temperature": temperature, "maxOutputTokens": maxTokens]
            if useSchema, let schema {
                config["responseMimeType"] = "application/json"
                config["responseSchema"] = schema
            }
            return [
                "systemInstruction": ["parts": [["text": systemInstruction]]],
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": config
            ]
        }
        switch await callGenerate(model: model, apiKey: apiKey, body: body(useSchema: true), timeout: timeout) {
        case .success(let text):
            return .success(stripCodeFences(text))
        case .failure(let error) where schema != nil && shouldRetryWithoutSchema(error):
            switch await callGenerate(model: model, apiKey: apiKey, body: body(useSchema: false), timeout: timeout) {
            case .success(let text): return .success(stripCodeFences(text))
            case .failure(let error2): return .failure(error2)
            }
        case .failure(let error):
            return .failure(error)
        }
    }

    func organizeWords(_ words: [OrganizerWordInput], existingCategories: [String], settings: OrganizerSettings, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<OrganizerBatchResult, AIError> {
        let input = (try? JSONEncoder().encode(words)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let result = await generateJSON(
            prompt: input,
            systemInstruction: LibraryOrganizerPrompts.systemInstruction(existingCategories: existingCategories, settings: settings, language: language),
            schema: LibraryOrganizerPrompts.batchSchema,
            apiKey: apiKey, model: model, temperature: 0.2
        )
        switch result {
        case .failure(let error):
            return .failure(error)
        case .success(let text):
            guard let data = text.data(using: .utf8), let decoded = try? JSONDecoder().decode(OrganizerBatchResult.self, from: data) else {
                return .failure(.malformedResponse)
            }
            return .success(decoded)
        }
    }

    // MARK: - Shared plumbing

    private func callGenerate(model: AIModel, apiKey: String, body: [String: Any], timeout: TimeInterval) async -> Result<String, AIError> {
        let url = baseURL.appendingPathComponent("\(model.id):generateContent")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(apiKey.trimmed, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let bodyData = Self.encode(body) else { return .failure(.unknown(nil, "The request could not be built.")) }
        request.httpBody = bodyData
        switch await perform(request) {
        case .failure(let error): return .failure(error)
        case .success(let data): return extractText(from: data)
        }
    }

    /// `JSONSerialization.data` raises an uncatchable Objective-C exception for an invalid object (for example a NaN
    /// temperature), so check first, and never send a request with a silently missing body.
    private static func encode(_ body: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(body) else { return nil }
        return try? JSONSerialization.data(withJSONObject: body)
    }

    /// The largest reply that is parsed (the biggest legitimate one is a few MB of speech audio).
    static let maxResponseBytes = 24 * 1024 * 1024

    private func perform(_ request: URLRequest) async -> Result<Data, AIError> {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.unknown(nil, "No HTTP response"))
            }
            if (200..<300).contains(http.statusCode) {
                // Nothing this app asks for comes close to this size; refuse to decode something absurd.
                return data.count > Self.maxResponseBytes ? .failure(.malformedResponse) : .success(data)
            }
            return .failure(mapError(status: http.statusCode, data: data))
        } catch let urlError as URLError {
            return .failure(mapURLError(urlError))
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.unknown(nil, error.localizedDescription))
        }
    }

    private func mapURLError(_ error: URLError) -> AIError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .callIsActive:
            return .offline
        case .timedOut:
            return .timeout
        case .cancelled:
            return .cancelled
        default:
            return .unknown(nil, error.localizedDescription)
        }
    }

    private func mapError(status: Int, data: Data) -> AIError {
        let message = (try? JSONDecoder().decode(GeminiErrorResponse.self, from: data))?.error?.message ?? ""
        switch status {
        case 400:
            let lower = message.lowercased()
            if lower.contains("api key not valid") || lower.contains("api_key_invalid") {
                return .invalidAPIKey
            }
            return .unknown(status, message.isEmpty ? "Bad request" : message)
        case 403:
            return .permissionDenied
        case 404:
            let lower = message.lowercased()
            if lower.contains("model") { return .modelUnavailable(Self.modelName(in: message)) }
            return .unknown(status, message)
        case 429:
            if let delay = (try? JSONDecoder().decode(GeminiErrorResponse.self, from: data))?.error?.details?
                .compactMap({ Self.parseRetryDelay($0.retryDelay) }).first {
                hintLock.lock(); lastHint = delay; hintLock.unlock()
            }
            return Self.isQuotaExhausted(message) ? .quotaExhausted : .rateLimited
        case 500...599:
            return .serverError(status)
        default:
            return .unknown(status, message)
        }
    }

    /// "34s" or "1.5s" (protobuf duration) to seconds. Rejects anything else.
    static func parseRetryDelay(_ text: String?) -> TimeInterval? {
        guard let text, text.hasSuffix("s"), let value = Double(text.dropLast()), value >= 0, value.isFinite else { return nil }
        return value
    }

    /// Google reports both a per-minute rate limit and a spent daily/billing quota
    /// as HTTP 429. Only the message tells them apart, and the difference decides
    /// whether waiting can help at all.
    static func isQuotaExhausted(_ message: String) -> Bool {
        let lower = message.lowercased()
        if lower.contains("per minute") || lower.contains("perminute") || lower.contains("per second") { return false }
        return lower.contains("per day") || lower.contains("perday") || lower.contains("daily")
            || lower.contains("billing") || lower.contains("quota exceeded") || lower.contains("exceeded your current quota")
    }

    static func modelName(in message: String) -> String {
        guard let range = message.range(of: "models/[A-Za-z0-9._-]+", options: .regularExpression) else { return "" }
        return String(message[range])
    }

    private func shouldRetryWithoutSchema(_ error: AIError) -> Bool {
        guard case .unknown(400, let message) = error else { return false }
        let lower = message.lowercased()
        return lower.contains("response_schema") || lower.contains("responseschema")
            || lower.contains("response_mime_type") || lower.contains("system_instruction")
    }

    private func extractText(from data: Data) -> Result<String, AIError> {
        guard let decoded = try? JSONDecoder().decode(GeminiGenerateResponse.self, from: data) else {
            return .failure(.malformedResponse)
        }
        if let blockReason = decoded.promptFeedback?.blockReason {
            return .failure(.blocked(blockReason))
        }
        guard let candidate = decoded.candidates?.first else {
            return .failure(.malformedResponse)
        }
        let text = (candidate.content?.parts ?? [])
            .filter { $0.thought != true }
            .compactMap { $0.text }
            .joined()
        if text.isEmpty {
            return .failure(candidate.finishReason == "MAX_TOKENS" ? .truncated : .malformedResponse)
        }
        if candidate.finishReason == "SAFETY" { return .failure(.blocked(candidate.finishReason)) }
        if candidate.finishReason == "MAX_TOKENS" { return .failure(.truncated) }
        return .success(text)
    }

    private func extractAudio(from data: Data) -> Result<Data, AIError> {
        guard let decoded = try? JSONDecoder().decode(GeminiGenerateResponse.self, from: data) else {
            return .failure(.malformedResponse)
        }
        if let blockReason = decoded.promptFeedback?.blockReason {
            return .failure(.blocked(blockReason))
        }
        guard let candidate = decoded.candidates?.first else {
            return .failure(.malformedResponse)
        }
        if candidate.finishReason == "SAFETY" {
            return .failure(.blocked(candidate.finishReason))
        }
        guard let inline = (candidate.content?.parts ?? []).compactMap({ $0.inlineData }).first,
              let raw = Data(base64Encoded: inline.data) else {
            return .failure(candidate.finishReason == "MAX_TOKENS" ? .truncated : .malformedResponse)
        }
        return .success(WAVAudio.normalize(raw, mimeType: inline.mimeType))
    }

    private func decodeAndValidate(_ text: String, language: SupportedLanguage) -> Result<WordContent, AIError> {
        let cleaned = stripCodeFences(text)
        guard let data = cleaned.data(using: .utf8),
              var content = try? JSONDecoder().decode(WordContent.self, from: data) else {
            return .failure(.malformedResponse)
        }
        content.contentLanguage = language
        return ContentValidator.validate(content)
    }

    private func stripCodeFences(_ text: String) -> String { CodeFence.extractJSON(text) }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Wire types (Google's JSON shape, not the app's domain types)

private struct ModelsPage: Decodable {
    struct Entry: Decodable {
        var name: String
        var displayName: String?
        var description: String?
        var inputTokenLimit: Int?
        var outputTokenLimit: Int?
        var supportedGenerationMethods: [String]?
    }
    var models: [Entry]?
    var nextPageToken: String?
}

private struct GeminiGenerateResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                var text: String?
                var thought: Bool?
                var inlineData: InlineData?
            }
            struct InlineData: Decodable {
                var mimeType: String?
                var data: String
            }
            var parts: [Part]?
        }
        var content: Content?
        var finishReason: String?
    }
    struct PromptFeedback: Decodable {
        var blockReason: String?
    }
    var candidates: [Candidate]?
    var promptFeedback: PromptFeedback?
}

private struct GeminiErrorResponse: Decodable {
    struct Detail: Decodable {
        var retryDelay: String?
    }
    struct ErrorBody: Decodable {
        var code: Int?
        var message: String?
        var status: String?
        var details: [Detail]?
    }
    var error: ErrorBody?
}
