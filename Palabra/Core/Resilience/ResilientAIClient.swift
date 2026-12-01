import Foundation

/// Wraps any `AIClient` and adds the app's self-healing behavior, so every screen gets it
/// without its own retry code:
///
/// - retries transient failures automatically, with growing waits;
/// - waits for the network instead of counting an offline failure as an attempt;
/// - switches to the fallback API key when the first one keeps failing;
/// - when nothing automatic is left, asks the person to stop, retry, or retry patiently;
/// - records what happened so failures are never invisible.
///
/// Call sites still pass the primary key. This client substitutes the fallback key when
/// needed, so no screen has to know a fallback exists.
final class ResilientAIClient: AIClient, @unchecked Sendable {
    private let base: AIClient
    private let center: ResilienceCenter
    private let fallbackKey: @Sendable () -> String?
    private let policyProvider: @Sendable () async -> RetryPolicy
    private let connectivity: ConnectivityWaiting
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let now: @Sendable () -> Date
    /// Background work (auto-pronunciation, auto-organize) must never pop up a question.
    private let interactive: Bool
    /// One try, no waiting, no questions: for callers that have their own fallback (photo reading falls back to on-device OCR).
    private let singleAttempt: Bool
    /// What the app has learned about each model; fed by every request this client makes.
    private let modelHealth: ModelHealthStore?
    /// Other models to try, best first, when `model` fails. Nil disables switching.
    private let backupModels: (@Sendable (AIModel) async -> [AIModel])?
    /// At most this many models are tried for one request.
    static let maxModelSwitches = 3

    init(
        base: AIClient,
        center: ResilienceCenter,
        fallbackKey: @escaping @Sendable () -> String?,
        policy: @escaping @Sendable () async -> RetryPolicy,
        connectivity: ConnectivityWaiting = NetworkMonitor(),
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        now: @escaping @Sendable () -> Date = { Date() },
        interactive: Bool = true,
        singleAttempt: Bool = false,
        modelHealth: ModelHealthStore? = nil,
        backupModels: (@Sendable (AIModel) async -> [AIModel])? = nil
    ) {
        self.base = base
        self.center = center
        self.fallbackKey = fallbackKey
        self.policyProvider = policy
        self.connectivity = connectivity
        self.sleep = sleep
        self.now = now
        self.interactive = interactive
        self.singleAttempt = singleAttempt
        self.modelHealth = modelHealth
        self.backupModels = backupModels
    }

    /// A variant that tries once and returns the error, so the caller can use its own fallback at once.
    func failingFast() -> ResilientAIClient {
        ResilientAIClient(base: base, center: center, fallbackKey: fallbackKey, policy: policyProvider,
                          connectivity: connectivity, sleep: sleep, now: now, interactive: false, singleAttempt: true,
                          modelHealth: modelHealth, backupModels: backupModels)
    }

    /// A variant for background tasks: same retries and key switching, but it never asks.
    func quiet() -> ResilientAIClient {
        ResilientAIClient(base: base, center: center, fallbackKey: fallbackKey, policy: policyProvider,
                          connectivity: connectivity, sleep: sleep, now: now, interactive: false, singleAttempt: singleAttempt,
                          modelHealth: modelHealth, backupModels: backupModels)
    }

    // MARK: AIClient

    func listModels(apiKey: String) async -> Result<[AIModel], AIError> {
        await runCore("Loading models", primary: apiKey, model: nil, switchable: false) { key, _ in await self.base.listModels(apiKey: key) }
    }

    func generateWord(_ input: String, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<WordContent, AIError> {
        await run("Generating \"\(input)\"", primary: apiKey, model: model) { key, model in await self.base.generateWord(input, apiKey: key, model: model, language: language) }
    }

    func sendChat(apiKey: String, model: AIModel, word: WordContent, history: [ChatMessage], newMessage: String, language: SupportedLanguage) async -> Result<String, AIError> {
        await run("Chat reply", primary: apiKey, model: model) { key, model in await self.base.sendChat(apiKey: key, model: model, word: word, history: history, newMessage: newMessage, language: language) }
    }

    func synthesizeSpeech(_ text: String, apiKey: String, model: AIModel) async -> Result<Data, AIError> {
        // Pronunciation models are a different kind of model: never swapped for a text model.
        await runCore("Pronunciation", primary: apiKey, model: model, switchable: false) { key, used in await self.base.synthesizeSpeech(text, apiKey: key, model: used ?? model) }
    }

    func generateJSON(prompt: String, systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        await run("AI request", primary: apiKey, model: model) { key, model in await self.base.generateJSON(prompt: prompt, systemInstruction: systemInstruction, schema: schema, apiKey: key, model: model, temperature: temperature) }
    }

    func generateJSON(prompt: String, images: [AIImage], systemInstruction: String, schema: [String: Any]?, apiKey: String, model: AIModel, temperature: Double) async -> Result<String, AIError> {
        await run("Reading a photo", primary: apiKey, model: model, needsImages: !images.isEmpty) { key, model in await self.base.generateJSON(prompt: prompt, images: images, systemInstruction: systemInstruction, schema: schema, apiKey: key, model: model, temperature: temperature) }
    }

    func organizeWords(_ words: [OrganizerWordInput], existingCategories: [String], settings: OrganizerSettings, apiKey: String, model: AIModel, language: SupportedLanguage) async -> Result<OrganizerBatchResult, AIError> {
        await run("Organizing words", primary: apiKey, model: model) { key, model in await self.base.organizeWords(words, existingCategories: existingCategories, settings: settings, apiKey: key, model: model, language: language) }
    }

    // MARK: the loop

    /// A request that names a model, and may be answered by another one when that model fails.
    private func run<T: Sendable>(_ what: String, primary: String, model: AIModel, needsImages: Bool = false, _ operation: @escaping @Sendable (String, AIModel) async -> Result<T, AIError>) async -> Result<T, AIError> {
        await runCore(what, primary: primary, model: model, switchable: true, needsImages: needsImages) { key, used in await operation(key, used ?? model) }
    }

    /// The backup models for `model`; for a request with pictures, without those known to take none.
    private func candidates(for model: AIModel, needsImages: Bool) async -> [AIModel] {
        let all = await backupModels?(model) ?? []
        return needsImages ? all.filter { $0.acceptsImages != false } : all
    }

    /// Runs `operation`, reacting to each failure according to `ErrorStrategy`.
    /// `operation` gets the key and the model to use; the model is nil for requests that name none.
    private func runCore<T: Sendable>(_ what: String, primary: String, model requested: AIModel?, switchable: Bool, needsImages: Bool = false, _ operation: @escaping @Sendable (String, AIModel?) async -> Result<T, AIError>) async -> Result<T, AIError> {
        let policy = await policyProvider()
        // Feature off, or a caller with its own fallback: one try, but the model's health is still learned.
        guard policy.autoRetryEnabled, !singleAttempt else {
            let result = await operation(primary, requested)
            learn(requested, result)
            return result
        }
        let mayChangeModel = switchable && policy.switchModelEnabled && requested != nil && backupModels != nil
        var startModel = requested
        var currentModel = requested
        var triedModels: Set<String> = []
        // Known to be limited right now: start with a model that works instead of failing first.
        if mayChangeModel, let requested, let health = modelHealth, !health.status(for: requested.id, now: now()).isUsable,
           let better = await candidates(for: requested, needsImages: needsImages).first {
            startModel = better
            currentModel = better
            await center.post(.backupModel(better.displayName), warning: false)
        }

        var patientRound = 0
        let requestID = UUID()
        defer { Task { @MainActor [center] in center.setRetrying(nil, request: requestID) } }
        var lastError: AIError = .unknown(nil, "")

        while true {
            if Task.isCancelled { await center.setRetrying(nil, request: requestID); return .failure(.cancelled) }
            let fallback = fallbackKey()
            let hasFallback = fallback != nil
            let health = await center.health
            guard let slot = health.slotToUse(hasFallback: hasFallback, now: now()) else {
                // Both keys are benched: nothing to try until one recovers.
                let error = lastError == .unknown(nil, "") ? AIError.rateLimited : lastError
                switch await askOrGiveUp(error: error, attempts: 0, what: what, canSwitchKey: false) {
                case .stop: await finish(what, error, "Stopped", request: requestID); return .failure(error)
                case .retryNow, .retryPatiently:
                    await center.updateHealth { $0.reset(.primary); $0.reset(.fallback) }
                    continue
                }
            }
            let key = slot == .primary ? primary : (fallback ?? primary)

            var failedAttempts = 0
            attemptLoop: while true {
                let result = await operation(key, currentModel)
                learn(currentModel, result)
                switch result {
                case .success:
                    await center.updateHealth { $0.recordSuccess(slot) }
                    await center.setRetrying(nil, request: requestID)
                    await center.setOffline(false)
                    return result
                case .failure(let error):
                    lastError = error
                    let usable = slot == .primary && hasFallback
                    // Honor the wait Google asked for, when it told us one.
                    let hint = (base as? RetryHintProviding)?.takeRetryHint()
                    var backup: AIModel?
                    if mayChangeModel, let used = currentModel, triedModels.count < Self.maxModelSwitches {
                        backup = await candidates(for: used, needsImages: needsImages).first { !triedModels.contains($0.id) }
                    }
                    let action = ErrorStrategy.next(after: error, failedAttempts: failedAttempts, policy: policy, hasFallback: usable, hasBackupModel: backup != nil, serverHint: hint)
                    // A model that is at fault is not the key's fault: only bench the key when the key is what is failing.
                    if action != .switchModel { await center.updateHealth { _ = $0.recordFailure(slot, error: error, now: self.now()) } }
                    switch action {
                    case .switchModel:
                        guard let backup, let used = currentModel else { continue attemptLoop }
                        triedModels.insert(used.id)
                        currentModel = backup
                        failedAttempts = 0
                        await center.setRetrying(nil, request: requestID)
                        await center.record(what: what, error: error, outcome: "Switched to a backup model")
                        await center.post(.backupModel(backup.displayName), warning: false)
                        continue attemptLoop
                    case .giveUp:
                        await finish(what, error, "Not retryable", request: requestID)
                        return .failure(error)
                    case .waitForNetwork:
                        // The phone says it is online, yet the request failed as "offline" (DNS failure, captive portal,
                        // a blocked host, a dead VPN). Waiting for "the network" would return at once and spin forever,
                        // so treat it like any transient failure: back off, then ask. Only a genuinely lost connection
                        // waits for connectivity without using up an attempt.
                        if connectivity.isConnected {
                            if failedAttempts < policy.maxAutomaticAttempts {
                                let wait = policy.delay(forAttempt: failedAttempts)
                                failedAttempts += 1
                                await countdown(wait, request: requestID, error: error, attempt: failedAttempts, of: policy.maxAutomaticAttempts, usingFallback: slot == .fallback)
                                if Task.isCancelled { await center.setRetrying(nil, request: requestID); return .failure(.cancelled) }
                                continue attemptLoop
                            }
                            await center.setRetrying(nil, request: requestID)
                            switch await askOrGiveUp(error: error, attempts: failedAttempts, what: what, canSwitchKey: false) {
                            case .stop:
                                await finish(what, error, "Stopped", request: requestID)
                                return .failure(error)
                            case .retryNow:
                                failedAttempts = 0
                                continue attemptLoop
                            case .retryPatiently:
                                patientRound += 1
                                let wait = policy.patientDelay(forAttempt: patientRound - 1)
                                await countdown(wait, request: requestID, error: error, attempt: patientRound, of: patientRound, usingFallback: slot == .fallback)
                                failedAttempts = 0
                                continue attemptLoop
                            }
                        }
                        await center.setOffline(true)
                        await center.setRetrying(nil, request: requestID)
                        let back = await connectivity.waitForConnection(timeout: 45)
                        await center.setOffline(false)
                        if !back {
                            switch await askOrGiveUp(error: error, attempts: failedAttempts, what: what, canSwitchKey: false) {
                            case .stop: await finish(what, error, "Stopped while offline", request: requestID); return .failure(error)
                            default: continue attemptLoop
                            }
                        }
                        // Being offline doesn't count as a failed attempt.
                        continue attemptLoop
                    case .retry(let after):
                        failedAttempts += 1
                        let total = ErrorStrategy.maxAttempts(for: error, policy: policy)
                        await countdown(after, request: requestID, error: error, attempt: failedAttempts, of: total, usingFallback: slot == .fallback)
                        if Task.isCancelled { await center.setRetrying(nil, request: requestID); return .failure(.cancelled) }
                        continue attemptLoop
                    case .switchKey:
                        await center.setRetrying(nil, request: requestID)
                        await center.record(what: what, error: error, outcome: "Switched to backup key")
                        await center.post("Your main key failed, so the backup key is being used.", warning: true)
                        // The other key starts over with the model this request began with.
                        currentModel = startModel
                        triedModels = []
                        break attemptLoop   // re-enter outer loop; health now benches the failed key
                    case .askUser:
                        await center.setRetrying(nil, request: requestID)
                        let choice = await askOrGiveUp(error: error, attempts: failedAttempts, what: what, canSwitchKey: usable)
                        switch choice {
                        case .stop:
                            await finish(what, error, "Stopped by you", request: requestID)
                            return .failure(error)
                        case .retryNow:
                            failedAttempts = 0
                            continue attemptLoop
                        case .retryPatiently:
                            patientRound += 1
                            let wait = policy.patientDelay(forAttempt: patientRound - 1)
                            await countdown(wait, request: requestID, error: error, attempt: patientRound, of: patientRound, usingFallback: slot == .fallback)
                            failedAttempts = 0
                            continue attemptLoop
                        }
                    }
                }
            }
        }
    }

    /// Tells the model health store what a request showed about its model.
    private func learn<T>(_ model: AIModel?, _ result: Result<T, AIError>) {
        guard let model, let modelHealth else { return }
        switch result {
        case .success: modelHealth.recordSuccess(model.id, now: now())
        case .failure(let error): modelHealth.recordFailure(model.id, error: error, now: now())
        }
    }

    /// Non-interactive (background) work never asks: it stops quietly, and the failure is logged.
    private func askOrGiveUp(error: AIError, attempts: Int, what: String, canSwitchKey: Bool) async -> RetryDecision {
        guard interactive, !Task.isCancelled else { return .stop }
        return await center.ask(ResilienceCenter.Decision(error: error, attempts: attempts, canSwitchKey: canSwitchKey, what: what))
    }

    private func finish(_ what: String, _ error: AIError, _ outcome: String, request requestID: UUID) async {
        await center.setRetrying(nil, request: requestID)
        await center.record(what: what, error: error, outcome: outcome, now: now())
    }

    /// Waits `seconds`, updating the visible countdown once a second.
    private func countdown(_ seconds: TimeInterval, request requestID: UUID, error: AIError, attempt: Int, of total: Int, usingFallback: Bool) async {
        var left = Int(seconds.rounded(.up))
        while left > 0 {
            await center.setRetrying(.init(reason: error, attempt: attempt, of: total, secondsLeft: left, usingFallbackKey: usingFallback), request: requestID)
            await sleep(1)
            if Task.isCancelled { return }
            left -= 1
        }
        await center.setRetrying(.init(reason: error, attempt: attempt, of: total, secondsLeft: 0, usingFallbackKey: usingFallback), request: requestID)
    }
}
