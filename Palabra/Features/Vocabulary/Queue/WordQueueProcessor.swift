import Foundation
import Observation
import UIKit

/// Drains `AppEnvironment.wordQueue`: while there is a pending item, waits
/// for connectivity if needed, asks the AI quietly (no retry dialog — see
/// `AppEnvironment.backgroundAI`), and saves each result exactly like
/// `AddWordFlow.save()` would (via `WordWriter`). One item at a time, so a big
/// queue can't flood the API at once: untried words first (oldest first), and a
/// word waiting to be retried never holds up the others. A queued new word that
/// is already in the library is dropped, never overwritten.
///
/// `drain(environment:)` is cheap to call repeatedly — on app launch, on
/// returning to the foreground, right after a word is queued, and from a
/// manual Retry — a call while already draining is a no-op.
///
/// The request in flight gets iOS's short background grace period. Beyond that
/// (or after a force-quit) the queue resumes the next time the app is opened.
@MainActor
@Observable
final class WordQueueProcessor {
    private(set) var isDraining = false
    private var task: Task<Void, Never>?
    /// Identifies the current drain, so a cancelled one that finishes late cannot clear the state of the next one.
    private var runID = 0

    /// How long one pass waits for the network before re-checking the
    /// queue; kept short so a relaunch/foreground pass is noticed quickly.
    private let connectivityPollTimeout: TimeInterval
    /// Backoff before retrying an item that failed for a reason other than
    /// being offline (the AI client's own retries already happened once
    /// per attempt; this is the pause between those outer attempts).
    private let retryDelay: TimeInterval
    /// Outer attempts (beyond the AI client's own internal retries) before
    /// giving up on a retryable error and marking the item `.failed`.
    private let maxAttempts: Int
    private let sleep: @Sendable (TimeInterval) async -> Void
    /// Seconds of pause left before a word that just failed may be tried again.
    private var cooldowns: [UUID: TimeInterval] = [:]
    /// Words whose result reached the repository but not the disk: finding them in the library is our own doing.
    private var awaitingFlush: Set<UUID> = []
    /// Pauses are slept in steps this long, so a word added meanwhile starts almost at once.
    static let pauseStep: TimeInterval = 1

    init(
        connectivityPollTimeout: TimeInterval = 20,
        retryDelay: TimeInterval = 30,
        maxAttempts: Int = 5,
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.connectivityPollTimeout = connectivityPollTimeout
        self.retryDelay = retryDelay
        self.maxAttempts = maxAttempts
        self.sleep = sleep
    }

    static let saveFailedMessage = "The word couldn't be saved to your library."
    static let alreadySavedMessage = "A queued word was already in your library."

    func drain(environment: AppEnvironment) {
        guard task == nil else { return }
        runID += 1
        let id = runID
        task = Task { [weak self] in
            await self?.run(environment: environment, id: id)
            self?.finish(id)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        runID += 1
        isDraining = false
    }

    /// Clears the bookkeeping only if no newer drain has started since `id` began.
    private func finish(_ id: Int) {
        guard runID == id else { return }
        task = nil
    }

    private func run(environment: AppEnvironment, id: Int) async {
        isDraining = true
        defer { if runID == id { isDraining = false } }
        // Nothing can genuinely still be in flight at the start of a fresh drain
        // (see the protocol doc) — recover anything orphaned by a previous launch.
        environment.wordQueue.resetStuckProcessing()
        while !Task.isCancelled {
            let pending = environment.wordQueue.allItems().filter { $0.status == .pending }
            guard !pending.isEmpty else { return }
            // An instant snapshot, not `ConnectivityWaiting.waitForConnection`: that
            // method is for a request already in flight, not for deciding whether to
            // start one. Polling our own way also means a single `sleep` injection
            // point covers both this and the retry pauses below, for tests.
            guard environment.connectivity.isConnected else {
                await sleep(connectivityPollTimeout)
                continue
            }
            let ready = pending.filter { (cooldowns[$0.id] ?? 0) <= 0 }
            guard let item = ready.min(by: { ($0.attempts, $0.createdAt) < ($1.attempts, $1.createdAt) }) else {
                let shortest = pending.map { cooldowns[$0.id] ?? 0 }.min() ?? Self.pauseStep
                let step = min(Self.pauseStep, shortest)
                await sleep(step)
                cooldowns = cooldowns.mapValues { $0 - step }
                continue
            }
            let grace = BackgroundGrace()
            await process(item, environment: environment)
            grace.end()
        }
    }

    private func process(_ item: WordQueueItem, environment: AppEnvironment) async {
        // Plain values: the person can remove the item while the request is on its way.
        let id = item.id, word = item.inputWord, mode = item.mode, language = item.language, tries = item.attempts
        if dropIfAlreadySaved(id: id, word: word, mode: mode, environment: environment) { return }
        guard environment.hasAPIKey, let apiKey = environment.apiKey else {
            environment.wordQueue.markFailed(id: id, lastError: AIError.missingAPIKey.userMessage)
            return
        }
        var chosen = environment.selectedModel
        // A saved choice that is no longer listed: try to repair it before giving up.
        if chosen == nil, environment.selectedModelID != nil, await environment.repairMissingModel() != nil {
            chosen = environment.selectedModel
        }
        guard let model = chosen else {
            let error: AIError = environment.selectedModelID == nil ? .noModelSelected : .modelUnavailable(environment.selectedModelID ?? "")
            environment.wordQueue.markFailed(id: id, lastError: error.userMessage)
            return
        }
        environment.wordQueue.markProcessing(id: id)
        let result = await environment.backgroundAI.generateWord(word, apiKey: apiKey, model: model, language: language)
        if Task.isCancelled { return }
        guard environment.wordQueue.allItems().contains(where: { $0.id == id }) else { return }
        switch result {
        case .success(let content):
            // The AI may have corrected the spelling to a word that is already saved.
            if dropIfAlreadySaved(id: id, word: content.word, mode: mode, environment: environment) { return }
            guard let saved = WordWriter.commit(content: content, mode: mode, environment: environment) else {
                // Not on disk: keep the request, so the word is not lost. A few outer attempts, then it shows as failed.
                awaitingFlush.insert(id)
                retryLater(id: id, tries: tries, message: Self.saveFailedMessage, environment: environment)
                return
            }
            forget(id)
            environment.wordQueue.remove(id: id)
            if EasterEggs.enabled, let egg = EasterEggs.saved(word: saved.spanish, total: environment.repository.wordCount()) {
                environment.play(egg)
            } else {
                environment.resilience.post(.wordAdded(saved.spanish))
            }
        case .failure(let error):
            if error == .offline {
                // Doesn't count as a failed attempt — the outer loop waits for the network.
                environment.wordQueue.markPending(id: id, attempts: tries, lastError: nil)
                cooldowns[id] = retryDelay
                return
            }
            var retryable = error.isRetryable
            if case .modelUnavailable = error, await environment.repairMissingModel() != nil { retryable = true }
            if retryable {
                retryLater(id: id, tries: tries, message: error.userMessage, environment: environment)
            } else {
                environment.wordQueue.markFailed(id: id, lastError: error.userMessage)
            }
        }
    }

    private func retryLater(id: UUID, tries: Int, message: String, environment: AppEnvironment) {
        let attempts = tries + 1
        if attempts < maxAttempts {
            cooldowns[id] = retryDelay
            environment.wordQueue.markPending(id: id, attempts: attempts, lastError: message)
        } else {
            cooldowns[id] = nil
            environment.wordQueue.markFailed(id: id, lastError: message)
        }
    }

    private func dropIfAlreadySaved(id: UUID, word: String, mode: AddWordFlow.Mode, environment: AppEnvironment) -> Bool {
        guard mode == .new, !awaitingFlush.contains(id), environment.repository.find(key: WordKey.identity(word)) != nil else { return false }
        forget(id)
        environment.wordQueue.remove(id: id)
        environment.resilience.post(Self.alreadySavedMessage)
        return true
    }

    private func forget(_ id: UUID) {
        cooldowns[id] = nil
        awaitingFlush.remove(id)
    }
}

/// The extra time iOS gives an app that leaves the screen, held while one request is in flight.
@MainActor
private final class BackgroundGrace {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "palabra.wordQueue") { [weak self] in
            let grace = self
            MainActor.assumeIsolated { grace?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
