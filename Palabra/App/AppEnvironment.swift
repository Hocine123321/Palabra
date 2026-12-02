import Foundation
import SwiftData
import Observation

/// The app's single dependency container and reactive settings surface.
/// Views read `AIClient`/`WordRepository`/`ModelCatalogue` from here rather
/// than constructing services themselves; `KeychainStore`/`SettingsStore`
/// stay private and are exposed only through this object's tracked
/// properties, so SwiftUI observes one thing instead of polling storage.
@MainActor
@Observable
final class AppEnvironment {
    /// What every screen calls. With resilience on (the live app) this is a
    /// `ResilientAIClient` wrapping `rawAI`; otherwise it is `rawAI` itself.
    let ai: AIClient
    /// The plain client underneath, without retries.
    let rawAI: AIClient
    /// Same as `ai` but never asks the person anything: for silent background work.
    let backgroundAI: AIClient
    /// Speech when another provider is active: Gemini with retries, never asking, with Gemini's own backup key.
    @ObservationIgnored let speechAI: AIClient
    /// Shared state for retries, key switching and "what should I do?" questions.
    let resilience = ResilienceCenter()
    /// Shake count and confetti for the hidden surprises (`EasterEggs`).
    let eggs = EggCenter()
    /// Which models are working, learned from every request and from the Test buttons.
    let modelHealth: ModelHealthStore
    /// Bumped whenever `modelHealth` changes, so model lists redraw their marks.
    private(set) var modelHealthRevision = 0
    let repository: WordRepository
    /// Flashcard decks and review history (Study tool).
    let cards: CardRepository
    /// Saved artifacts (versioned) and their per-artifact state.
    let artifacts: ArtifactRepository
    /// Words flagged as needing review (Need Review page, word-detail highlight).
    let review: ReviewRepository
    /// Saved assistant conversations.
    let chat: ChatRepository
    /// The Solve tab: Wolfram|Alpha, photo reading, saved answers and the person's App ID.
    let solve: SolveTool
    /// Mirroring (browser copy of the library). Inert until the phone is paired and the person turns it on.
    let mirror: MirrorService
    /// Finished exams (Study → Exam).
    let exams: ExamRepository
    /// The History and Geography books (bundled lessons) and the person's reading position.
    let books: BookShelf
    /// Hears Spanish for speaking questions.
    @ObservationIgnored let speech: SpeechListening
    /// Everything an artifact may ask the app to do (and the AI's manual for it).
    let capabilities: CapabilityRegistry
    /// Where `ai.generate` reaches the AI; filled in at the end of `init`.
    @ObservationIgnored let aiGateway: AIGateway
    /// Side effects capabilities trigger (draining the word queue); filled in at the end of `init`.
    @ObservationIgnored let capabilityHooks: CapabilityHooks
    /// The model list of the active provider.
    var catalogue: ModelCatalogue { providerCatalogues[activeProvider] ?? geminiCatalogue }
    let ttsCatalogue: ModelCatalogue
    let pronunciation = PronunciationService()
    /// Added while offline, waiting to be generated once the connection
    /// returns — see `WordQueueProcessor`.
    let wordQueue: WordQueueRepository
    @ObservationIgnored let queueProcessor = WordQueueProcessor()
    /// Imports `.palabra` files, from the Settings picker or opened from Files / the share sheet.
    let libraryImport = LibraryImportCoordinator()
    /// Instant online/offline snapshot, shared with the resilient client so
    /// both see the same answer. Real device state outside of tests.
    let connectivity: ConnectivityWaiting
    var router = Router()
    @ObservationIgnored private var chatSessions: [UUID: ChatSession] = [:]

    private let geminiCatalogue: ModelCatalogue
    @ObservationIgnored private let providerCatalogues: [AIProvider: ModelCatalogue]
    @ObservationIgnored private let providerKeychains: [AIProvider: KeychainStore]
    @ObservationIgnored private let providerBackupKeychains: [AIProvider: KeychainStore]
    @ObservationIgnored private let providerState: ProviderState
    private let settings: SettingsStore

    /// Providers that have a main key / a backup key saved.
    private(set) var keyedProviders: Set<AIProvider>
    private(set) var backupKeyedProviders: Set<AIProvider>
    /// Whether the active provider has a key.
    var hasAPIKey: Bool { keyedProviders.contains(activeProvider) }
    var hasFallbackKey: Bool { backupKeyedProviders.contains(activeProvider) }
    /// Pronunciation is Gemini's alone: it needs a Gemini key whichever provider answers the rest.
    var hasSpeechKey: Bool { keyedProviders.contains(.gemini) }
    var speechKey: String? { providerKeychains[.gemini]?.read() }
    /// Who answers the AI requests. Each provider keeps its own key, backup key, model list and chosen model, so switching
    /// back and forth loses nothing.
    var activeProvider: AIProvider {
        didSet {
            guard activeProvider != oldValue else { return }
            settings.aiProvider = activeProvider
            providerState.active = activeProvider
            (rawAI as? RoutingAIClient)?.activeProvider = activeProvider
            selectedModelID = settings.selectedModelID(for: activeProvider)
            // What was learned about the other provider's keys says nothing about this one.
            resilience.updateHealth { $0.reset(.primary); $0.reset(.fallback) }
        }
    }
    var retryPolicy: RetryPolicy { didSet { settings.retryPolicy = retryPolicy; policyBox.value = retryPolicy } }
    @ObservationIgnored private let policyBox: PolicyBox
    var selectedModelID: String? { didSet { settings.setSelectedModelID(selectedModelID, for: activeProvider) } }
    var selectedTTSModelID: String? { didSet { settings.selectedTTSModelID = selectedTTSModelID } }
    var libraryLayout: SettingsStore.LibraryLayout { didSet { settings.libraryLayout = libraryLayout } }
    var appearanceMode: SettingsStore.AppearanceMode { didSet { settings.appearanceMode = appearanceMode } }
    var appLanguage: SupportedLanguage { didSet { settings.appLanguage = appLanguage } }
    var aiLanguage: SupportedLanguage { didSet { settings.aiLanguage = aiLanguage } }
    var organizerSettings: OrganizerSettings { didSet { settings.organizerSettings = organizerSettings } }
    var newCardsPerDay: Int { didSet { settings.newCardsPerDay = newCardsPerDay } }
    var assistantSettings: AssistantSettings { didSet { settings.assistantSettings = assistantSettings } }
    var artifactSettings: ArtifactSettings { didSet { settings.artifactSettings = artifactSettings } }
    /// Session-only progress/result of a library re-organization.
    @ObservationIgnored let organizer = LibraryOrganizer()
    var hasCompletedOnboarding: Bool { didSet { settings.hasCompletedOnboarding = hasCompletedOnboarding } }

    init(
        ai: AIClient,
        repository: WordRepository,
        catalogue: ModelCatalogue,
        ttsCatalogue: ModelCatalogue,
        keychain: KeychainStore,
        settings: SettingsStore,
        wordQueue: WordQueueRepository,
        fallbackKeychain: KeychainStore = .fallback(),
        providerKeychains extraKeychains: [AIProvider: KeychainStore] = [:],
        providerBackupKeychains extraBackupKeychains: [AIProvider: KeychainStore] = [:],
        providerCatalogues extraCatalogues: [AIProvider: ModelCatalogue] = [:],
        modelHealth: ModelHealthStore? = nil,
        resilient: Bool = false,
        connectivity: ConnectivityWaiting? = nil,
        sleep: (@Sendable (TimeInterval) async -> Void)? = nil,
        cardRepository: CardRepository? = nil,
        artifactRepository: ArtifactRepository? = nil,
        reviewRepository: ReviewRepository? = nil,
        chatRepository: ChatRepository? = nil,
        solveTool: SolveTool? = nil,
        examRepository: ExamRepository? = nil,
        speech: SpeechListening? = nil,
        bookShelf: BookShelf? = nil,
        mirrorService: MirrorService? = nil
    ) {
        self.rawAI = ai
        var keychains: [AIProvider: KeychainStore] = [:]
        var backupKeychains: [AIProvider: KeychainStore] = [:]
        var catalogues: [AIProvider: ModelCatalogue] = [:]
        for provider in AIProvider.allCases {
            keychains[provider] = KeychainStore.key(for: provider)
            backupKeychains[provider] = KeychainStore.backupKey(for: provider)
            if provider != .gemini {
                catalogues[provider] = ModelCatalogue(cacheFileName: provider.catalogueFileName, filter: ProviderModelFilter.apply, provider: provider)
            }
        }
        keychains[.gemini] = keychain
        backupKeychains[.gemini] = fallbackKeychain
        catalogues[.gemini] = catalogue
        keychains.merge(extraKeychains) { _, new in new }
        backupKeychains.merge(extraBackupKeychains) { _, new in new }
        catalogues.merge(extraCatalogues) { _, new in new }
        self.providerKeychains = keychains
        self.providerBackupKeychains = backupKeychains
        let catalogueMap = catalogues
        self.providerCatalogues = catalogueMap
        let startProvider = settings.aiProvider
        let state = ProviderState(active: startProvider, backupKeychains: backupKeychains)
        self.providerState = state
        self.activeProvider = startProvider
        (ai as? RoutingAIClient)?.activeProvider = startProvider
        let policyBox = PolicyBox(settings.retryPolicy)
        self.policyBox = policyBox
        let center = resilience
        let health = modelHealth ?? ModelHealthStore()
        self.modelHealth = health
        let resolvedConnectivity = connectivity ?? NetworkMonitor()
        self.connectivity = resolvedConnectivity
        if resilient {
            let wrapped = ResilientAIClient(
                base: ai,
                center: center,
                fallbackKey: { state.backupKey() },
                policy: { policyBox.value },
                connectivity: resolvedConnectivity,
                sleep: sleep ?? { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                modelHealth: health,
                backupModels: { failed in
                    // The catalogue lives on the main actor; ask it for models that are not known to be failing.
                    await MainActor.run {
                        BackupModelPicker.candidates(failed: failed, models: (catalogueMap[state.active] ?? catalogue).models, health: health, preferredID: policyBox.value.backupModelID)
                    }
                }
            )
            self.ai = wrapped
            self.backgroundAI = wrapped.quiet()
            // Its own center: what happens to the Gemini keys says nothing about the active provider's.
            let geminiBackup = backupKeychains[.gemini]
            self.speechAI = ResilientAIClient(
                base: ai,
                center: ResilienceCenter(),
                fallbackKey: { geminiBackup?.read() },
                policy: { policyBox.value },
                connectivity: resolvedConnectivity,
                sleep: sleep ?? { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                interactive: false,
                modelHealth: health
            )
        } else {
            self.ai = ai
            self.backgroundAI = ai
            self.speechAI = ai
        }
        backupKeyedProviders = Set(AIProvider.allCases.filter { backupKeychains[$0]?.read() != nil })
        keyedProviders = Set(AIProvider.allCases.filter { keychains[$0]?.read() != nil })
        retryPolicy = settings.retryPolicy
        self.repository = repository
        let resolvedCards = cardRepository ?? SwiftDataCardRepository.inMemory()
        self.cards = resolvedCards
        let resolvedArtifacts = artifactRepository ?? SwiftDataArtifactRepository.inMemory()
        self.artifacts = resolvedArtifacts
        let resolvedReview = reviewRepository ?? SwiftDataReviewRepository.inMemory()
        self.review = resolvedReview
        self.chat = chatRepository ?? SwiftDataChatRepository.inMemory()
        self.solve = solveTool ?? SolveTool.inMemory()
        self.exams = examRepository ?? SwiftDataExamRepository.inMemory()
        self.books = bookShelf ?? BookShelf.inMemory()
        self.mirror = mirrorService ?? MirrorService.inMemory()
        self.speech = speech ?? SpeechListener()
        let gateway = AIGateway()
        self.aiGateway = gateway
        let hooks = CapabilityHooks()
        self.capabilityHooks = hooks
        self.capabilities = CapabilityProviders.registry(
            words: repository,
            artifacts: resolvedArtifacts,
            review: resolvedReview,
            cards: resolvedCards,
            wordQueue: wordQueue,
            hooks: hooks,
            aiGateway: gateway
        )
        self.geminiCatalogue = catalogue
        self.ttsCatalogue = ttsCatalogue
        self.wordQueue = wordQueue
        self.settings = settings
        selectedModelID = settings.selectedModelID(for: startProvider)
        selectedTTSModelID = settings.selectedTTSModelID
        libraryLayout = settings.libraryLayout
        appearanceMode = settings.appearanceMode
        appLanguage = settings.appLanguage
        aiLanguage = settings.aiLanguage
        organizerSettings = settings.organizerSettings
        newCardsPerDay = settings.newCardsPerDay
        assistantSettings = settings.assistantSettings
        artifactSettings = settings.artifactSettings
        hasCompletedOnboarding = settings.hasCompletedOnboarding
        for list in catalogueMap.values { list.loadCacheIfPresent() }
        ttsCatalogue.loadCacheIfPresent()
        wireAIGateway()
        wireCapabilityHooks()
        wireSolve()
        health.onChange { [weak self] in
            Task { @MainActor in self?.modelHealthRevision += 1 }
        }
    }

    // MARK: model health

    /// What the app knows about a model right now. Reading it makes the caller redraw when that changes.
    func modelStatus(_ id: String) -> ModelStatus {
        _ = modelHealthRevision
        return modelHealth.status(for: id)
    }

    /// Asks one model a tiny question and records whether it answered. One try on the main key.
    @discardableResult
    func testModel(_ model: AIModel) async -> Result<Void, AIError> {
        guard let key = apiKey else { return .failure(.missingAPIKey) }
        return await ModelProbe.test(model, apiKey: key, using: rawAI, health: modelHealth)
    }

    /// Gives the Solve tab's Gemini solver the current AI client, key, model and language. Read when a problem needs
    /// Gemini, so a key or model chosen later is picked up.
    private func wireSolve() {
        solve.attachAI { [weak self] in
            guard let self, let apiKey = self.apiKey, let model = self.solveModel else { return nil }
            return GeminiLink.Credentials(ai: self.ai, apiKey: apiKey, model: model, language: self.aiLanguage)
        }
    }

    /// Lets `words.add` start the queue and use the current AI-output language.
    private func wireCapabilityHooks() {
        capabilityHooks.language = { [weak self] in self?.aiLanguage ?? .english }
        capabilityHooks.wordsQueued = { [weak self] in
            guard let self else { return }
            self.queueProcessor.drain(environment: self)
        }
    }

    /// `ai.generate` runs through `ai` (so retries and the resilience overlay apply) with the person's key and model.
    private func wireAIGateway() {
        aiGateway.run = { [weak self] prompt, schema, temperature in
            let setup: Result<(client: AIClient, key: String, model: AIModel), AIError> = await MainActor.run {
                guard let self, let key = self.apiKey else { return .failure(.missingAPIKey) }
                guard let model = self.selectedModel else { return .failure(.noModelSelected) }
                return .success((self.ai, key, model))
            }
            switch setup {
            case .failure(let error):
                return .failure(error)
            case .success(let ready):
                return await ready.client.generateJSON(
                    prompt: prompt,
                    systemInstruction: AIGateway.systemInstruction,
                    schema: schema?.foundationObject as? [String: Any],
                    apiKey: ready.key,
                    model: ready.model,
                    temperature: temperature
                )
            }
        }
    }

    var apiKey: String? { providerKeychains[activeProvider]?.read() }

    /// A provider's main key, whether or not it is the active one.
    func apiKey(for provider: AIProvider) -> String? { providerKeychains[provider]?.read() }

    /// Called when Google says the selected model no longer exists. Refreshes the list and
    /// switches to the best remaining model so the next request works, and says so.
    /// Returns the new model's name, or nil when nothing better is available.
    @discardableResult
    func repairMissingModel(isTTS: Bool = false) async -> String? {
        guard let key = apiKey else { return nil }
        let target = isTTS ? ttsCatalogue : catalogue
        await target.refresh(apiKey: key, using: rawAI)
        guard let pick = DefaultModelPicker.pick(from: target.models) else { return nil }
        if isTTS { selectedTTSModelID = pick.id } else { selectedModelID = pick.id }
        resilience.post(.modelSwitched(pick.displayName), warning: false)
        return pick.displayName
    }

    var selectedModel: AIModel? {
        guard let id = selectedModelID else { return nil }
        return catalogue.models.first { $0.id == id }
    }

    /// The model the Solve tab uses: its own choice when set and still listed, otherwise the main model.
    var solveModel: AIModel? {
        if let id = solve.settings.modelID, let own = catalogue.models.first(where: { $0.id == id }) { return own }
        return selectedModel
    }

    var selectedTTSModel: AIModel? {
        guard let id = selectedTTSModelID else { return nil }
        return ttsCatalogue.models.first { $0.id == id }
    }

    @discardableResult
    func saveAPIKey(_ value: String) -> Bool {
        guard let store = providerKeychains[activeProvider] else { return false }
        let ok = store.save(value)
        refreshKeyState()
        resilience.updateHealth { $0.reset(.primary) }
        if ok { retryQueuedWordsWaitingForAKey() }
        return ok
    }

    private func refreshKeyState() {
        keyedProviders = Set(AIProvider.allCases.filter { providerKeychains[$0]?.read() != nil })
        backupKeyedProviders = Set(AIProvider.allCases.filter { providerBackupKeychains[$0]?.read() != nil })
    }

    /// Adds a word through the queue: the request is on disk at once and generated when the network and the model allow.
    /// A word already waiting is not queued twice (a failed one is tried again).
    func queueWord(_ word: String) {
        let identity = WordKey.identity(word)
        guard !identity.isEmpty else { return }
        if let waiting = wordQueue.allItems().first(where: { $0.mode == .new && WordKey.identity($0.inputWord) == identity }) {
            if waiting.status == .failed { wordQueue.markPending(id: waiting.id, attempts: 0, lastError: nil) }
        } else {
            wordQueue.enqueue(inputWord: word, mode: .new, language: aiLanguage)
        }
        queueProcessor.drain(environment: self)
    }

    /// Words queued while there was no key were marked failed ("add a key"); now there is one, so they should not
    /// sit there until the person finds the Retry button.
    private func retryQueuedWordsWaitingForAKey() {
        let waiting = AIError.missingAPIKey.userMessage
        var requeued = false
        for item in wordQueue.allItems() where item.status == .failed && item.lastErrorMessage == waiting {
            wordQueue.markPending(id: item.id, attempts: 0, lastError: nil)
            requeued = true
        }
        if requeued { queueProcessor.drain(environment: self) }
    }

    func removeAPIKey() {
        providerKeychains[activeProvider]?.delete()
        refreshKeyState()
        resilience.updateHealth { $0.reset(.primary) }
    }

    var fallbackAPIKey: String? { providerBackupKeychains[activeProvider]?.read() }

    /// Stores the backup key. Refuses to store the same key as the primary, since
    /// it would add nothing. Returns false if it could not be saved.
    @discardableResult
    func saveFallbackKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        guard let store = providerBackupKeychains[activeProvider] else { return false }
        let ok = store.save(trimmed)
        refreshKeyState()
        resilience.updateHealth { $0.reset(.fallback) }
        return ok
    }

    func removeFallbackKey() {
        providerBackupKeychains[activeProvider]?.delete()
        refreshKeyState()
        resilience.updateHealth { $0.reset(.fallback) }
    }

    /// Makes sure a pronunciation (TTS) model is selected when one is
    /// available: if none is chosen yet, fetches the TTS catalogue (only when
    /// it's empty) and picks the default. Lets pronunciation work right after
    /// the API key is saved — and for people who already had a key before
    /// pronunciation existed — without a trip to Settings. Never overrides an
    /// existing choice; failures are silent here (Settings shows catalogue
    /// errors, and `PronunciationService.generate` reports "no model").
    func ensureTTSModelSelected() async {
        guard speechKey != nil else { return }
        // Also fetched when a model is already chosen: with an empty list the choice cannot be resolved.
        if ttsCatalogue.models.isEmpty {
            await refresh(ttsCatalogue)
        }
        if selectedTTSModelID == nil {
            selectedTTSModelID = DefaultModelPicker.pick(from: ttsCatalogue.models)?.id
        }
    }

    /// Best-effort, silent kick-off of pronunciation generation — used right
    /// after a word is saved or regenerated. With no Gemini key this does
    /// nothing: the person just saved a word, and surfacing a
    /// pronunciation-specific error at that moment would be a non sequitur.
    /// If a key exists but no pronunciation model is selected yet, one is
    /// chosen automatically first (see `ensureTTSModelSelected`); if none is
    /// available the attempt quietly ends there. The pronunciation button's
    /// own manual (re)try surfaces those same failures explicitly instead,
    /// via `PronunciationService.generate`.
    func requestPronunciationIfConfigured(for word: Word) {
        guard hasSpeechKey else { return }
        Task {
            await ensureTTSModelSelected()
            guard selectedTTSModel != nil else { return }
            await pronunciation.generate(for: word, using: self, quiet: true)
        }
    }

    @ObservationIgnored private var isBackfillingPronunciation = false

    /// Gives words that have no audio yet (saved offline, under a provider without speech, or when a request failed)
    /// their pronunciation, newest first, a few at a time. Silent. Stops as soon as more requests cannot help.
    func backfillPronunciation(limit: Int = 20) async {
        guard hasSpeechKey, !isBackfillingPronunciation else { return }
        var ids: [UUID] = []
        for summary in repository.wordSummaries() where !repository.hasPronunciation(id: summary.id) {
            ids.append(summary.id)
            if ids.count >= limit { break }
        }
        guard !ids.isEmpty else { return }
        isBackfillingPronunciation = true
        defer { isBackfillingPronunciation = false }
        await ensureTTSModelSelected()
        guard selectedTTSModel != nil else { return }
        var failuresInARow = 0
        for id in ids {
            if Task.isCancelled || failuresInARow >= 3 { return }
            // A word that already failed this session waits for the person's own retry or the next launch.
            guard pronunciation.status(for: id) == .idle, let word = repository.word(id: id) else { continue }
            await pronunciation.generate(for: word, using: self, quiet: true)
            guard case .failed(let error) = pronunciation.status(for: id) else {
                failuresInARow = 0
                continue
            }
            switch error {
            case .offline, .rateLimited, .quotaExhausted, .invalidAPIKey, .permissionDenied, .missingAPIKey,
                 .noModelSelected, .modelUnavailable, .cancelled:
                return
            default:
                failuresInARow += 1
            }
        }
    }

    /// Best-effort, silent: gives a freshly saved word its section and tags,
    /// reusing existing section names. Does nothing without a key/model or when
    /// the user turned auto-organizing off; a failure just leaves the word
    /// unorganized (the next "Re-organize library" picks it up).
    func requestOrganizationIfConfigured(for word: Word) {
        guard organizerSettings.autoOrganizeNewWords, hasAPIKey, let apiKey = self.apiKey, let model = selectedModel else { return }
        let id = word.id
        let input = OrganizerWordInput(word: word.spanish, translation: word.translation, partOfSpeech: word.partOfSpeech)
        let prefs = organizerSettings
        let language = aiLanguage
        let existing = Array(Set(repository.wordSummaries().compactMap(\.category))).sorted()
        Task { [backgroundAI, repository] in
            // A failure here is logged by the resilient client itself ("Recent Problems").
            guard case .success(let result) = await backgroundAI.organizeWords([input], existingCategories: existing, settings: prefs, apiKey: apiKey, model: model, language: language),
                  let entry = result.entries.first else { return }
            var placement = LibraryTaxonomy.clean(WordPlacement(category: entry.category, tags: entry.tags))
            placement.category = LibraryTaxonomy.canonicalCategory(placement.category, known: existing)
            placement.tags = Array(placement.tags.prefix(prefs.maxTagsPerWord))
            repository.updatePlacement(id: id, category: placement.category, tags: placement.tags)
        }
    }

    /// Makes the Study tool's Vocabulary deck match the library (one card per word,
    /// headword -> translation). Idempotent and cheap; call on launch and whenever the
    /// Study tab appears. This is the only place that knows both `Word` and Study.
    /// One-time move of pronunciation clips out of word rows (older versions stored them there) into files, a few at a
    /// time with a pause between batches so the screen stays responsive. Does nothing once every clip has moved.
    func migrateLegacyPronunciation() async {
        while repository.migrateLegacyPronunciation(limit: 8) > 0 {
            await Task.yield()
        }
    }

    /// Exports and imports the whole library (words, clips, study progress, chats) as one file.
    func makeBackupService() -> LibraryBackupService {
        LibraryBackupService(words: repository, cards: cards, chats: chat, exams: exams, afterWords: { [weak self] in self?.syncVocabularyCards() })
    }

    func syncVocabularyCards() {
        let entries = repository.wordSummaries().compactMap { word -> VocabularyCardEntry? in
            let front = word.spanish.trimmingCharacters(in: .whitespacesAndNewlines)
            let back = word.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !front.isEmpty, !back.isEmpty else { return nil }
            return VocabularyCardEntry(wordID: word.id, front: front, back: back)
        }
        cards.syncVocabulary(entries)
    }

    /// A live session for a saved conversation: it talks to the AI with the person's key and model and acts
    /// through the capability registry.
    func makeChatSession(conversationID: UUID) -> ChatSession? {
        guard let conversation = chat.conversation(id: conversationID) else { return nil }
        return ChatSession(
            conversation: conversation,
            repository: chat,
            registry: capabilities,
            language: { [weak self] in self?.aiLanguage ?? .english },
            settings: { [weak self] in self?.effectiveAssistantSettings ?? .default },
            generateWithImage: { [weak self] prompt, system, images in
                guard let self else { return .failure(.unknown(nil, "The app was closed.")) }
                return await self.chatGenerate(prompt: prompt, system: system, images: images)
            },
            lightFallback: true,
            readPhotoOnDevice: { data in await VisionTextRecognizer.prose.recognize(imageData: data) },
            modelReadsImages: { [weak self] in self?.selectedModel?.acceptsImages != false },
            isWaitingOnPerson: { [weak self] in self?.resilience.pendingDecision != nil },
            generate: { [weak self] prompt, system in
                guard let self else { return .failure(.unknown(nil, "The app was closed.")) }
                return await self.chatGenerate(prompt: prompt, system: system)
            }
        )
    }

    /// The open session of a conversation. Leaving a chat does not end it: a reply still on its way lands in the saved
    /// conversation, and coming back finds the same session (still "thinking", or finished) instead of a second one that
    /// knows nothing about the first and overwrites its work.
    func chatSession(for conversationID: UUID) -> ChatSession? {
        guard let conversation = chat.conversation(id: conversationID) else {
            chatSessions[conversationID] = nil
            return nil
        }
        if let existing = chatSessions[conversationID] {
            existing.reload(from: conversation)
            return existing
        }
        guard let created = makeChatSession(conversationID: conversationID) else { return nil }
        // Idle sessions of other chats are only a cache; keep a handful.
        if chatSessions.count >= 8 { chatSessions = chatSessions.filter { $0.value.isBusy } }
        chatSessions[conversationID] = created
        return created
    }

    /// The assistant settings as they apply right now: a model that cannot look at pictures never gets one, so the photo is
    /// always read on the phone, whatever the setting says.
    var effectiveAssistantSettings: AssistantSettings {
        var effective = assistantSettings
        if selectedModel?.acceptsImages == false { effective.photoReading = .onDevice }
        return effective
    }

    /// Removes every saved conversation (Settings → Assistant).
    func deleteAllChats() {
        chatSessions = chatSessions.filter { $0.value.isBusy }
        // A reply still on its way is abandoned: its conversation is about to be deleted.
        for session in chatSessions.values { session.stop() }
        chatSessions = [:]
        for conversation in chat.conversations() { chat.delete(id: conversation.id) }
    }

    private func chatGenerate(prompt: String, system: String, images: [AIImage] = []) async -> Result<String, AIError> {
        guard hasAPIKey, let key = apiKey else { return .failure(.missingAPIKey) }
        guard let model = selectedModel else { return .failure(.noModelSelected) }
        let result: Result<String, AIError>
        if !images.isEmpty {
            result = await ai.generateJSON(prompt: prompt, images: images, systemInstruction: system, schema: nil, apiKey: key, model: model, temperature: 0.5)
        } else {
            result = await ai.generateJSON(prompt: prompt, systemInstruction: system, schema: nil, apiKey: key, model: model, temperature: 0.5)
        }
        // Fix the selection so the Retry button works next time.
        if case .failure(.modelUnavailable) = result { await repairMissingModel() }
        return result
    }

    /// Drops review needs whose word was deleted. Runs wherever `syncVocabularyCards` runs.
    func syncReviewNeeds() {
        review.deleteOrphans(validWordIDs: Set(repository.wordSummaries().map(\.id)))
    }

    /// `mirrorArtifacts` is false when the real store could not be opened: the temporary one is empty, and syncing against it
    /// would remove the readable copies of artifacts that are still safe on disk.
    static func live(modelContext: ModelContext, mirrorArtifacts: Bool = true) -> AppEnvironment {
        // Artifacts also live as files in Application Support/Artifacts, so the Storage page can show them. Brought up to date
        // once here (files for artifacts saved before the folder existed; none for deleted ones).
        let artifactRepository = SwiftDataArtifactRepository(context: modelContext, mirror: mirrorArtifacts ? ArtifactFileMirror() : nil)
        artifactRepository.syncMirror()
        return AppEnvironment(
            ai: RoutingAIClient(),
            repository: SwiftDataWordRepository(context: modelContext),
            catalogue: ModelCatalogue(),
            ttsCatalogue: ModelCatalogue(cacheFileName: "TTSModelCatalogue.json", filter: TTSModelFilter.apply),
            keychain: KeychainStore(),
            settings: SettingsStore(),
            wordQueue: SwiftDataWordQueueRepository(context: modelContext),
            modelHealth: ModelHealthStore(defaults: .standard),
            resilient: true,
            cardRepository: SwiftDataCardRepository(context: modelContext),
            artifactRepository: artifactRepository,
            reviewRepository: SwiftDataReviewRepository(context: modelContext),
            chatRepository: SwiftDataChatRepository(context: modelContext),
            solveTool: SolveTool.live(context: modelContext),
            examRepository: SwiftDataExamRepository(context: modelContext),
            bookShelf: BookShelf(),
            mirrorService: MirrorService()
        )
    }
}

/// A tiny thread-safe holder so the retry client always reads the current policy.
final class PolicyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: RetryPolicy
    init(_ value: RetryPolicy) { stored = value }
    var value: RetryPolicy {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
