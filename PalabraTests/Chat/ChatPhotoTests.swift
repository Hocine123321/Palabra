import SwiftData
import UIKit
import XCTest
@testable import Palabra

/// A photo of a book page goes to Gemini with the message: these check what is actually sent, not just that a call happened.
@MainActor
final class ChatPhotoTests: XCTestCase {
    private var container: ModelContainer!
    private var keychain: KeychainStore!

    override func setUp() {
        super.setUp()
        container = try! ModelContainer(for: Schema([Word.self, WordQueueItem.self]), configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        keychain = KeychainStore()
        keychain.delete()
    }

    override func tearDown() {
        keychain.delete()
        super.tearDown()
    }

    private func makeEnvironment() async -> (AppEnvironment, MockAIClient) {
        let client = MockAIClient()
        let env = AppEnvironment(
            ai: client,
            repository: SwiftDataWordRepository(context: ModelContext(container)),
            catalogue: ModelCatalogue(cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            ttsCatalogue: ModelCatalogue(cacheFileName: "TTSModelCatalogue.json", filter: TTSModelFilter.apply, cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            keychain: keychain,
            settings: SettingsStore(defaults: UserDefaults(suiteName: "chatphoto-\(UUID().uuidString)") ?? .standard),
            wordQueue: SwiftDataWordQueueRepository(context: ModelContext(container)),
            chatRepository: SwiftDataChatRepository.inMemory()
        )
        env.saveAPIKey("test-api-key")
        client.listModelsResult = .success([AIModel(id: "models/gemini-2.5-flash", displayName: "Flash", description: nil, inputTokenLimit: nil, outputTokenLimit: nil)])
        await env.catalogue.refresh(apiKey: "test-api-key", using: client)
        env.selectedModelID = "models/gemini-2.5-flash"
        return (env, client)
    }

    private func jpeg(side: CGFloat = 600) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func makeSession(_ env: AppEnvironment) throws -> ChatSession {
        let conversation = env.chat.create(title: ChatConversation.defaultTitle, wordID: nil, turns: [], now: Date())
        return try XCTUnwrap(env.makeChatSession(conversationID: conversation.id))
    }

    func testPhotoIsSentWithTheMessageAndKeptAsAThumbnail() async throws {
        let (env, client) = await makeEnvironment()
        client.imageResult = .success("I found *hola* and *adiós*.")
        let session = try makeSession(env)
        XCTAssertTrue(session.canAttachPhotos)
        await session.attachPhoto(jpeg())
        XCTAssertEqual(session.attachments.count, 1)
        await session.send()
        XCTAssertTrue(session.attachments.isEmpty)
        XCTAssertEqual(client.imageCalls.count, 1)
        let call = try XCTUnwrap(client.imageCalls.first)
        XCTAssertEqual(call.image.mimeType, "image/jpeg")
        XCTAssertGreaterThan(call.image.data.count, 500)
        XCTAssertTrue(call.prompt.contains("[photo attached]"), call.prompt)
        XCTAssertTrue(call.systemInstruction.contains("photo"), "the model is told how to treat the photo")
        XCTAssertTrue(client.generateJSONCalls.isEmpty, "a message with a photo does not also go out as plain text")
        let user = try XCTUnwrap(session.turns.first)
        XCTAssertEqual(user.text, "")
        let thumbnail = try XCTUnwrap(user.thumbnail)
        XCTAssertLessThan(thumbnail.count, 80_000)
        XCTAssertEqual(session.title, "Photo")
        XCTAssertEqual(session.turns.last?.text, "I found *hola* and *adiós*.")
    }

    func testFollowUpStillSeesThePhoto() async throws {
        let (env, client) = await makeEnvironment()
        client.imageResult = .success("Found three words.")
        let session = try makeSession(env)
        await session.attachPhoto(jpeg())
        await session.send()
        session.draft = "add the first two"
        await session.send()
        XCTAssertEqual(client.imageCalls.count, 2)
        XCTAssertTrue(client.imageCalls[1].prompt.contains("add the first two"))
        XCTAssertEqual(client.imageCalls[1].image, client.imageCalls[0].image)
    }

    func testTextOnlyMessagesStayPlain() async throws {
        let (env, client) = await makeEnvironment()
        client.generateJSONResult = .success("Hola!")
        let session = try makeSession(env)
        session.draft = "hello"
        await session.send()
        XCTAssertTrue(client.imageCalls.isEmpty)
        XCTAssertEqual(client.generateJSONCalls.count, 1)
        XCTAssertFalse(client.generateJSONCalls[0].systemInstruction.contains("latest photo"))
    }

    func testUnreadablePhotoIsReportedAndNothingIsAttached() async throws {
        let (env, _) = await makeEnvironment()
        let session = try makeSession(env)
        await session.attachPhoto(Data([0, 1, 2, 3]))
        XCTAssertTrue(session.attachments.isEmpty)
        XCTAssertEqual(session.attachmentProblem, "That photo could not be read.")
        session.removeAttachment()
        XCTAssertNil(session.attachmentProblem)
    }

    func testPhotoOnlyNeedsNoText() async throws {
        let (env, client) = await makeEnvironment()
        client.imageResult = .success("Nothing readable here.")
        let session = try makeSession(env)
        XCTAssertTrue(session.draft.isEmpty)
        await session.send()
        XCTAssertTrue(session.turns.isEmpty, "no text and no photo sends nothing")
        await session.attachPhoto(jpeg())
        await session.send()
        XCTAssertEqual(session.turns.count, 2)
    }

    func testSeveralPhotosGoTogetherInOrder() async throws {
        let (env, client) = await makeEnvironment()
        client.imageResult = .success("Two pages.")
        let session = try makeSession(env)
        await session.attachPhoto(jpeg(side: 500))
        await session.attachPhoto(jpeg(side: 700))
        XCTAssertEqual(session.attachments.count, 2)
        let sent = session.attachments.map(\.image)
        await session.send("read both")
        let call = try XCTUnwrap(client.imageCalls.first)
        XCTAssertEqual(call.images, sent)
        XCTAssertTrue(call.prompt.contains("[2 photos attached] read both"), call.prompt)
        XCTAssertTrue(call.systemInstruction.contains("latest photos (2, in order)"), call.systemInstruction)
        XCTAssertEqual(session.turns.first?.thumbnails.count, 2)
    }

    func testNoMoreThanEightPhotosAndOneCanBeRemoved() async throws {
        let (env, _) = await makeEnvironment()
        let session = try makeSession(env)
        for _ in 0..<ChatLimits.maxPhotos { await session.attachPhoto(jpeg(side: 100)) }
        await session.attachPhoto(jpeg(side: 100))
        XCTAssertEqual(session.attachments.count, 8)
        XCTAssertEqual(session.attachmentProblem, "You can attach up to 8 photos.")
        let removed = try XCTUnwrap(session.attachments.first).id
        session.removeAttachment(removed)
        XCTAssertEqual(session.attachments.count, 7)
        XCTAssertFalse(session.attachments.contains { $0.id == removed })
        XCTAssertNil(session.attachmentProblem)
    }

    private func textOnlyCheck(reading: Result<String, RecognitionError>) async -> (ChatSession, [String], [Int]) {
        final class Log { var plain: [String] = []; var withImages: [Int] = []; var readsImages = true }
        let log = Log()
        let repository = SwiftDataChatRepository.inMemory()
        let conversation = repository.create(title: ChatConversation.defaultTitle, wordID: nil, turns: [], now: Date())
        let session = ChatSession(
            conversation: conversation, repository: repository, registry: CapabilityRegistry([]),
            language: { .english },
            generateWithImage: { _, _, images in log.withImages.append(images.count); return .success("seen") },
            readPhotoOnDevice: { _ in reading },
            modelReadsImages: { log.readsImages },
            generate: { prompt, _ in log.plain.append(prompt); return .success("ok") }
        )
        await session.attachPhoto(jpeg())
        await session.send("what is this?")
        // The person switches to a model that takes no pictures.
        log.readsImages = false
        await session.send("and now?")
        return (session, log.plain, log.withImages)
    }

    func testSwitchingToATextOnlyModelReadsTheStoredPhotoHere() async {
        let (session, plain, withImages) = await textOnlyCheck(reading: .success("la mesa"))
        XCTAssertEqual(withImages, [1], "only the first message carried the photo")
        XCTAssertEqual(plain.count, 1)
        XCTAssertTrue(plain.first?.contains("la mesa") == true)
        XCTAssertEqual(session.turns.first?.photoText, "la mesa")
    }

    func testSwitchingToATextOnlyModelWithAWordlessPhotoStillAnswers() async {
        let (session, plain, withImages) = await textOnlyCheck(reading: .failure(.nothingFound))
        XCTAssertEqual(withImages, [1])
        XCTAssertEqual(plain.count, 1)
        XCTAssertEqual(session.turns.last?.text, "ok")
    }

    func testARefusedPhotoIsReadHereAndAskedAgain() async {
        final class Log { var plain: [String] = [] }
        let log = Log()
        let repository = SwiftDataChatRepository.inMemory()
        let conversation = repository.create(title: ChatConversation.defaultTitle, wordID: nil, turns: [], now: Date())
        var settings = AssistantSettings()
        settings.photoReading = .model
        let session = ChatSession(
            conversation: conversation, repository: repository, registry: CapabilityRegistry([]),
            language: { .english }, settings: { settings },
            generateWithImage: { _, _, _ in .failure(.imagesUnsupported) },
            readPhotoOnDevice: { _ in .success("el perro") },
            generate: { prompt, _ in log.plain.append(prompt); return .success("Es un perro.") }
        )
        await session.attachPhoto(jpeg())
        await session.send("what is this?")
        XCTAssertEqual(log.plain.count, 1)
        XCTAssertTrue(log.plain.first?.contains("el perro") == true)
        XCTAssertEqual(session.turns.last?.text, "Es un perro.")
    }

    func testSeveralPhotosReadOnThePhoneAreNumbered() {
        XCTAssertEqual(ChatSession.combinedText([.success("uno"), .success("dos")]), "[Photo 1]\nuno\n\n[Photo 2]\ndos")
        XCTAssertEqual(ChatSession.combinedText([.success("solo")]), "solo")
        XCTAssertNil(ChatSession.combinedText([.failure(.nothingFound)]))
    }

    func testThumbnailSurvivesSavingAndOldTurnsStillDecode() throws {
        let turn = ChatTurn(role: .user, text: "x", thumbnail: Data([9, 9]))
        let back = try JSONDecoder().decode(ChatTurn.self, from: JSONEncoder().encode(turn))
        XCTAssertEqual(back.thumbnail, Data([9, 9]))
        let old = Data(#"{"role":"user","text":"hi"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(ChatTurn.self, from: old).thumbnail)
    }
}
