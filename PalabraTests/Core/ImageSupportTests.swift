import XCTest
@testable import Palabra

final class ImageSupportTests: XCTestCase {
    private let photo = AIImage(data: Data([1, 2, 3]), mimeType: "image/jpeg")

    private func model(_ id: String, images: Bool?) -> AIModel {
        AIModel(id: id, displayName: id, description: nil, inputTokenLimit: nil, outputTokenLimit: nil, provider: .openRouter, acceptsImages: images)
    }

    func testATextOnlyModelIsNotAskedToReadPhotos() async {
        let mock = MockAIClient()
        let router = RoutingAIClient(gemini: mock, openRouter: mock, groq: mock)
        let result = await router.generateJSON(prompt: "p", images: [photo], systemInstruction: "s", schema: nil, apiKey: "k", model: model("a/text", images: false), temperature: 0)
        guard case .failure(.imagesUnsupported) = result else { return XCTFail("expected imagesUnsupported, got \(result)") }
        XCTAssertTrue(mock.imageCalls.isEmpty)
    }

    func testAModelOfUnknownAbilityIsAsked() async {
        let mock = MockAIClient()
        let router = RoutingAIClient(gemini: mock, openRouter: mock, groq: mock)
        _ = await router.generateJSON(prompt: "p", images: [photo, photo], systemInstruction: "s", schema: nil, apiKey: "k", model: model("a/maybe", images: nil), temperature: 0)
        XCTAssertEqual(mock.imageCalls.first?.images.count, 2)
    }

    func testProviderMessagesAboutImagesAreRecognised() {
        for message in [
            "No endpoints found that support image input",
            "messages.1.content must be a string",
            "Image input is not enabled for models/gemma-3-1b-it",
            "This model does not support images.",
        ] {
            XCTAssertTrue(AIError.saysImagesAreRefused(message), message)
        }
        for message in ["Unable to process input image. Please retry.", "The model was not found.", "Image too large"] {
            XCTAssertFalse(AIError.saysImagesAreRefused(message), message)
        }
    }

    func testARefusedPhotoIsNotAMissingModel() {
        let client = OpenAICompatibleClient(provider: .openRouter)
        let text = "No endpoints found that support image input"
        XCTAssertEqual(client.mapError(status: 404, message: text, retryAfter: nil, model: model("a/b", images: nil), sentImages: true), .imagesUnsupported)
        XCTAssertEqual(client.mapError(status: 404, message: text, retryAfter: nil, model: model("a/b", images: nil), sentImages: false), .modelUnavailable("a/b"))
    }

    func testItIsExplainedAndNeverRetried() {
        XCTAssertFalse(AIError.imagesUnsupported.isRetryable)
        XCTAssertEqual(AIError.imagesUnsupported.recovery, .chooseModel)
        XCTAssertEqual(ErrorStrategy.next(after: .imagesUnsupported, failedAttempts: 0, policy: .default, hasFallback: true, hasBackupModel: true), .giveUp)
        XCTAssertEqual(GeminiMathSolver.solveError(for: .imagesUnsupported), .imagesUnsupported)
    }
}
