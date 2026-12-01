import XCTest
import SwiftData
@testable import Palabra

@MainActor
final class WordQueueProcessorTests: XCTestCase {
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

    // MARK: helpers

    private func content(word: String) -> WordContent {
        WordContent(
            word: word,
            examples: [
                .init(context: "a", spanish: "uno", english: "one"),
                .init(context: "b", spanish: "dos", english: "two"),
                .init(context: "c", spanish: "tres", english: "three")
            ],
            meaning: .init(translations: ["translation"], explanation: "explanation"),
            usage: .init(explanation: "usage", register: "neutral", nuance: nil),
            forms: .init(partOfSpeech: "verb", groups: [.init(label: "Present", items: [.init(form: word, note: nil)])]),
            similarWords: [.init(word: "similar", difference: "differs")]
        )
    }

    private func makeEnvironment(connectivity: ConnectivityWaiting = InstantConnectivity(), repository: WordRepository? = nil) -> (AppEnvironment, MockAIClient) {
        let client = MockAIClient()
        let env = AppEnvironment(
            ai: client,
            repository: repository ?? SwiftDataWordRepository(context: ModelContext(container)),
            catalogue: ModelCatalogue(cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            ttsCatalogue: ModelCatalogue(cacheFileName: "TTSModelCatalogue.json", filter: TTSModelFilter.apply, cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            keychain: keychain,
            settings: SettingsStore(defaults: UserDefaults(suiteName: "wqp-\(UUID().uuidString)") ?? .standard),
            wordQueue: SwiftDataWordQueueRepository(context: ModelContext(container)),
            connectivity: connectivity
        )
        env.saveAPIKey("test-api-key")
        return (env, client)
    }

    private func selectModel(_ env: AppEnvironment, _ client: MockAIClient) async {
        client.listModelsResult = .success([AIModel(id: "models/gemini-2.5-flash", displayName: "Flash", description: nil, inputTokenLimit: nil, outputTokenLimit: nil)])
        await env.catalogue.refresh(apiKey: "test-api-key", using: client)
        env.selectedModelID = "models/gemini-2.5-flash"
    }

    /// `drain()` only starts its Task; `isDraining` stays false until that Task
    /// actually gets scheduled. Checking "is it false yet" first would race
    /// "hasn't started" against "already finished" — so this waits to see it
    /// become true first, then waits for it to go false again.
    private func waitUntilDone(_ processor: WordQueueProcessor) async {
        for _ in 0..<400 {
            if processor.isDraining { break }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        for _ in 0..<400 {
            if !processor.isDraining { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    // MARK: tests

    /// No draining involved — just checks every precondition `process()`
    /// relies on, so a failure here points straight at the broken piece
    /// instead of at a timed-out drain.
    func testEnvironmentAndQueueStateRightAfterEnqueue() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)

        XCTAssertTrue(env.hasAPIKey, "no API key")
        XCTAssertNotNil(env.apiKey, "no API key value")
        XCTAssertNotNil(env.selectedModel, "no selected model — selectedModelID=\(String(describing: env.selectedModelID)), catalogue count=\(env.catalogue.models.count)")
        XCTAssertTrue(env.connectivity.isConnected, "connectivity.isConnected is false")

        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        XCTAssertEqual(item.status, .pending, "wrong initial status")
        XCTAssertEqual(env.wordQueue.allItems().count, 1, "allItems() wrong count")
        XCTAssertEqual(env.wordQueue.allItems().first?.id, item.id, "allItems() id mismatch")
        XCTAssertEqual(env.wordQueue.nextPending()?.id, item.id, "nextPending() did not find the enqueued item")

        // Call the AI client directly — bypassing WordQueueProcessor entirely —
        // to rule out MockAIClient/backgroundAI as the problem.
        client.generateWordResult = .success(content(word: "hablar"))
        let direct = await env.backgroundAI.generateWord("hablar", apiKey: env.apiKey!, model: env.selectedModel!, language: .english)
        if case .success(let c) = direct {
            XCTAssertEqual(c.word, "hablar")
        } else {
            XCTFail("direct backgroundAI.generateWord call failed: \(direct)")
        }
        XCTAssertEqual(client.generateWordCallCount, 1, "direct call didn't register")
    }

    func testSuccessSavesWordAndRemovesFromQueue() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        client.generateWordResult = .success(content(word: "hablar"))
        env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
        XCTAssertEqual(env.repository.allWords().map(\.spanish), ["hablar"])
    }

    func testAQueuedWordIsKeptWhenTheStoreRefusesTheWrite() async {
        let unsavable = UnsavableWordRepository(SwiftDataWordRepository(context: ModelContext(container)))
        let (env, client) = makeEnvironment(repository: unsavable)
        await selectModel(env, client)
        client.generateWordResult = .success(content(word: "hablar"))
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(maxAttempts: 2, sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        let kept = env.wordQueue.allItems().first { $0.id == item.id }
        XCTAssertEqual(kept?.status, .failed, "the request is not dropped: the word is not on disk")
        XCTAssertEqual(kept?.lastErrorMessage, WordQueueProcessor.saveFailedMessage)
    }

    func testAQueuedWordSavesOnceTheStoreWorksAgain() async {
        let unsavable = UnsavableWordRepository(SwiftDataWordRepository(context: ModelContext(container)))
        let (env, client) = makeEnvironment(repository: unsavable)
        await selectModel(env, client)
        client.generateWordResult = .success(content(word: "hablar"))
        env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        let first = Box(true)
        // The first write is refused, the retry goes through.
        let processor = WordQueueProcessor(maxAttempts: 3, sleep: { _ in
            await MainActor.run { if first.value { first.value = false; unsavable.canSave = true } }
        })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
        XCTAssertEqual(env.repository.allWords().map(\.spanish), ["hablar"])
    }

    func testRegenerateQueueItemReplacesExistingWord() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        let existing = env.repository.insert(spanish: "hablar", key: "hablar", searchKey: "hablar", content: content(word: "hablar"), rawJSON: Data())
        client.generateWordResult = .success(content(word: "hablar (regenerated)"))
        env.wordQueue.enqueue(inputWord: "hablar", mode: .regenerate(existingID: existing.id, existingCreatedAt: existing.createdAt), language: .english)

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(env.repository.allWords().count, 1)
        XCTAssertEqual(env.repository.allWords().first?.id, existing.id)
        XCTAssertEqual(env.repository.allWords().first?.content.word, "hablar (regenerated)")
    }

    func testNonRetryableFailureMarksFailedWithoutLooping() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        client.generateWordResult = .failure(.invalidAPIKey)
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(client.generateWordCallCount, 1, "a non-retryable error shouldn't be tried again")
        let reloaded = env.wordQueue.allItems().first { $0.id == item.id }
        XCTAssertEqual(reloaded?.status, .failed)
        XCTAssertNotNil(reloaded?.lastErrorMessage)
    }

    func testRetryableFailureThenSuccessEventuallySaves() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        client.generateWordScript = [.failure(.serverError(500)), .success(content(word: "hablar"))]
        env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(client.generateWordCallCount, 2)
        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
        XCTAssertEqual(env.repository.allWords().map(\.spanish), ["hablar"])
    }

    func testRetryableFailureExhaustingAttemptsMarksFailed() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        client.generateWordResult = .failure(.serverError(500))
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(maxAttempts: 2, sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(client.generateWordCallCount, 2)
        let reloaded = env.wordQueue.allItems().first { $0.id == item.id }
        XCTAssertEqual(reloaded?.status, .failed)
    }

    /// Offline is checked before ever calling the AI, and the outer loop polls
    /// (via the injectable `sleep`) rather than spinning — this test's `sleep`
    /// cancels the processor the first time it's asked to wait, so the test
    /// can't hang even though, by design, draining while offline never finishes
    /// on its own.
    func testOfflineLeavesItemPendingAndNeverCallsTheAI() async {
        let (env, client) = makeEnvironment(connectivity: InstantConnectivity(isConnected: false))
        await selectModel(env, client)
        client.generateWordResult = .success(content(word: "hablar"))
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)

        var processorRef: WordQueueProcessor!
        processorRef = WordQueueProcessor(sleep: { _ in await processorRef.cancel() })
        processorRef.drain(environment: env)
        await waitUntilDone(processorRef)

        XCTAssertEqual(client.generateWordCallCount, 0)
        let reloaded = env.wordQueue.allItems().first { $0.id == item.id }
        XCTAssertEqual(reloaded?.status, .pending)
    }

    func testSavingAKeyPutsWordsThatWaitedForOneBackInTheQueue() {
        let (env, _) = makeEnvironment()
        env.removeAPIKey()
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        env.wordQueue.markFailed(id: item.id, lastError: AIError.missingAPIKey.userMessage)
        let other = env.wordQueue.enqueue(inputWord: "comer", mode: .new, language: .english)
        env.wordQueue.markFailed(id: other.id, lastError: AIError.blocked("x").userMessage)

        env.saveAPIKey("a-new-key")

        let items = env.wordQueue.allItems()
        XCTAssertEqual(items.first { $0.inputWord == "hablar" }?.status, .pending, "waited only for a key")
        XCTAssertEqual(items.first { $0.inputWord == "comer" }?.status, .failed, "failed for another reason: left for the person")
    }

    func testAFailingWordDoesNotHoldUpTheOthers() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        client.generateWordScript = [.failure(.serverError(500)), .success(content(word: "comer")), .success(content(word: "hablar"))]
        env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        env.wordQueue.enqueue(inputWord: "comer", mode: .new, language: .english)
        let order = Box<[String]>([])

        // The pause only passes once the second word is in the library, if the queue went on to it.
        let processor = WordQueueProcessor(retryDelay: 3, sleep: { _ in
            await MainActor.run { if order.value.isEmpty { order.value = env.repository.allWords().map(\.spanish) } }
        })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(order.value, ["comer"])
        XCTAssertEqual(Set(env.repository.allWords().map(\.spanish)), ["comer", "hablar"])
        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
    }

    func testAQueuedWordAlreadyInTheLibraryIsDroppedNotOverwritten() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        env.repository.insert(spanish: "hablar", key: "hablar", searchKey: "hablar", content: content(word: "hablar"), rawJSON: Data("old".utf8))
        client.generateWordResult = .success(content(word: "hablar"))
        env.wordQueue.enqueue(inputWord: "Hablar", mode: .new, language: .english)

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(client.generateWordCallCount, 0, "no request is spent on a saved word")
        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
        XCTAssertEqual(env.repository.allWords().first?.rawJSON, Data("old".utf8))
    }

    func testQueueingTheSameWordTwiceKeepsOneRequest() {
        let (env, _) = makeEnvironment(connectivity: InstantConnectivity(isConnected: false))
        env.queueWord("hablar")
        env.queueWord("Hablar")
        env.queueProcessor.cancel()
        XCTAssertEqual(env.wordQueue.allItems().map(\.inputWord), ["hablar"])
    }

    func testQueueingAFailedWordTriesItAgain() {
        let (env, _) = makeEnvironment(connectivity: InstantConnectivity(isConnected: false))
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        env.wordQueue.markFailed(id: item.id, lastError: "x")
        env.queueWord("hablar")
        env.queueProcessor.cancel()
        XCTAssertEqual(env.wordQueue.allItems().map(\.status), [.pending])
    }

    func testDrainResetsItemOrphanedAsProcessingByAPreviousLaunch() async {
        let (env, client) = makeEnvironment()
        await selectModel(env, client)
        let item = env.wordQueue.enqueue(inputWord: "hablar", mode: .new, language: .english)
        // Simulate the app having been killed mid-request last time: the
        // repository still shows `.processing` with nothing actually running.
        env.wordQueue.markProcessing(id: item.id)
        client.generateWordResult = .success(content(word: "hablar"))

        let processor = WordQueueProcessor(sleep: { _ in })
        processor.drain(environment: env)
        await waitUntilDone(processor)

        XCTAssertEqual(client.generateWordCallCount, 1, "an orphaned .processing item should be picked back up")
        XCTAssertTrue(env.wordQueue.allItems().isEmpty)
    }
}
