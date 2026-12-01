import Foundation
@testable import Palabra

/// Controllable `AIClient` for tests that don't exercise real networking.
final class MockAIClient: AIClient, @unchecked Sendable {
    var listModelsResult: Result<[AIModel], AIError> = .success([])
    var generateWordResult: Result<WordContent, AIError> = .failure(.malformedResponse)
    /// When non-empty, `generateWord` consumes these in order (one per call)
    /// before falling back to `generateWordResult` once exhausted — for
    /// tests that need a call to behave differently each time (e.g. the
    /// queue processor retrying a word).
    var generateWordScript: [Result<WordContent, AIError>] = []
    private(set) var generateWordCallCount = 0
    var sendChatResult: Result<String, AIError> = .failure(.malformedResponse)
    var synthesizeSpeechResult: Result<Data, AIError> = .failure(.malformedResponse)
    var generateJSONResult: Result<String, AIError> = .success("{}")
    var organizeWordsResult: Result<OrganizerBatchResult, AIError> = .success(OrganizerBatchResult(entries: []))
    /// When non-empty, `organizeWords` consumes these in order before falling back to `organizeWordsResult`.
    var organizeScript: [Result<OrganizerBatchResult, AIError>] = []
    private(set) var organizeCalls: [(words: [OrganizerWordInput], existing: [String])] = []

    func listModels(apiKey: String) async -> Result<[AIModel], AIError> { listModelsResult }
    func generateWord(_ input: String, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<WordContent, AIError> {
        generateWordCallCount += 1
        if !generateWordScript.isEmpty { return generateWordScript.removeFirst() }
        return generateWordResult
    }
    func sendChat(apiKey: String, model: AIModel, word: WordContent, history: [ChatMessage], newMessage: String, language: SupportedLanguage) async -> Result<String, AIError> { sendChatResult }
    /// Every text sent to be spoken, in order.
    private(set) var speechCalls: [String] = []
    /// When non-empty, consumed in order before falling back to `synthesizeSpeechResult`.
    var synthesizeSpeechScript: [Result<Data, AIError>] = []
    func synthesizeSpeech(_ text: String, apiKey: String, model: AIModel) async -> Result<Data, AIError> {
        speechCalls.append(text)
        if !synthesizeSpeechScript.isEmpty { return synthesizeSpeechScript.removeFirst() }
        return synthesizeSpeechResult
    }
    /// Every `generateJSON` call, in order — lets tests assert what was actually sent.
    private(set) var generateJSONCalls: [(prompt: String, systemInstruction: String, schema: [String: Any]?)] = []
    /// When non-empty, `generateJSON` consumes these in order before falling back to `generateJSONResult`.
    var generateJSONScript: [Result<String, AIError>] = []
    func generateJSON(prompt: String, systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        generateJSONCalls.append((prompt, systemInstruction, schema))
        if !generateJSONScript.isEmpty { return generateJSONScript.removeFirst() }
        return generateJSONResult
    }
    /// Every photo call: lets tests assert what was sent with the picture.
    private(set) var imageCalls: [(prompt: String, image: AIImage, images: [AIImage], systemInstruction: String, schema: [String: Any]?)] = []
    var imageResult: Result<String, AIError> = .success(#"{"found":true,"text":"x"}"#)
    func generateJSON(prompt: String, images: [AIImage], systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        imageCalls.append((prompt, images.first ?? AIImage(data: Data(), mimeType: ""), images, systemInstruction, schema))
        return imageResult
    }
    func organizeWords(_ words: [OrganizerWordInput], existingCategories: [String], settings: OrganizerSettings, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<OrganizerBatchResult, AIError> {
        organizeCalls.append((words, existingCategories))
        if !organizeScript.isEmpty { return organizeScript.removeFirst() }
        return organizeWordsResult
    }
}
