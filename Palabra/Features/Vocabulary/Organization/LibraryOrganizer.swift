import Foundation
import Observation

/// Runs "Re-organize library": sends the words to the AI in batches, then
/// applies the sections and tags it returns. Holds only session state
/// (progress / result); the outcome itself is stored on each `Word`.
///
/// Design notes (built for libraries of hundreds of words):
/// - Batches keep the reply inside the model's output limit. The section names found so far are passed to later batches so
///   they reuse them; a big library first gets a section plan from a spread-out sample, so batch 1 and batch 20 name things alike.
/// - A batch that fails is not the end: a reply that was cut off, unreadable or too slow is asked again as two halves, and a
///   hiccup (offline, rate limit, server) is retried after a pause. Words the AI skipped are asked for once more.
/// - Each batch is saved as soon as it is done, so a failure or Stop late in a big run keeps the work. A run over all words clears
///   the old sections when its first batch comes back; whatever is still unplaced after a stop is then exactly what
///   "Only not organized yet" finishes.
/// - Words the AI still skips or mangles fall back to the "Other" section rather than vanishing.
@MainActor
@Observable
final class LibraryOrganizer {
    enum Phase: Equatable {
        case idle
        case planning
        case running(done: Int, total: Int)
        case finished(organized: Int, sections: Int)
        /// Nothing was changed.
        case failed(AIError)
        /// Some batches were saved before the run stopped; the rest are still unorganized.
        case partial(organized: Int, total: Int, error: AIError)
    }

    enum Scope: Equatable {
        /// Re-place every word from scratch.
        case all
        /// Only words that have no section yet.
        case unorganizedOnly
    }

    static let batchSize = 60
    /// From this many words on, a section plan is asked for first.
    static let planThreshold = 120
    static let planSampleSize = 150
    /// Tries of one batch (and of each half it is split into) before the run gives up.
    static let maxAttempts = 3

    private(set) var phase: Phase = .idle
    /// Seconds before the first retry of a failed call (the second waits twice as long); tests set 0.
    var retryPause: Double = 2
    private var task: Task<Void, Never>?

    var isRunning: Bool {
        switch phase {
        case .planning, .running: return true
        default: return false
        }
    }

    func dismissResult() {
        if !isRunning { phase = .idle }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func start(scope: Scope, environment: AppEnvironment) {
        guard !isRunning else { return }
        phase = .running(done: 0, total: 0)
        task = Task { [weak self] in
            await self?.run(scope: scope, environment: environment)
        }
    }

    /// What one run needs for every call.
    private struct Job {
        let environment: AppEnvironment
        let apiKey: String
        let model: AIModel
        let settings: OrganizerSettings
    }

    private func run(scope: Scope, environment: AppEnvironment) async {
        guard environment.hasAPIKey, let apiKey = environment.apiKey else { phase = .failed(.missingAPIKey); return }
        guard let model = environment.selectedModel else {
            phase = .failed(environment.selectedModelID == nil ? .noModelSelected : .modelUnavailable(environment.selectedModelID ?? ""))
            return
        }

        let all = environment.repository.allWords()
        let targets = scope == .all ? all : all.filter { $0.category == nil }
        guard !targets.isEmpty else { phase = .finished(organized: 0, sections: Set(all.compactMap(\.category)).count); return }

        let job = Job(environment: environment, apiKey: apiKey, model: model, settings: environment.organizerSettings)
        var known: [String] = scope == .all ? [] : Array(Set(all.compactMap(\.category))).sorted()
        if known.isEmpty, targets.count >= Self.planThreshold {
            phase = .planning
            known = await sectionPlan(for: targets, job: job)
            if Task.isCancelled { return }
        }

        let batches = stride(from: 0, to: targets.count, by: Self.batchSize).map { Array(targets[$0..<min($0 + Self.batchSize, targets.count)]) }
        var committed = 0
        var clearedOld = false
        phase = .running(done: 0, total: targets.count)

        for batch in batches {
            if Task.isCancelled { return }
            switch await organize(batch, known: known, job: job, failures: 0, skippedRetried: false) {
            case .failure(let error):
                if error == .cancelled || Task.isCancelled { return }
                phase = committed == 0 ? .failed(error) : .partial(organized: committed, total: targets.count, error: error)
                return
            case .success(let applied):
                if scope == .all, !clearedOld {
                    environment.repository.clearAllPlacements()
                    clearedOld = true
                }
                environment.repository.updatePlacements(applied)
                committed += applied.count
                for placement in applied.values where !known.contains(placement.category) { known.append(placement.category) }
            }
            phase = .running(done: committed, total: targets.count)
        }

        if Task.isCancelled { return }
        let sections = Set(environment.repository.allWords().compactMap(\.category)).count
        phase = .finished(organized: committed, sections: sections)
    }

    // MARK: One batch

    /// Places one batch, asking again when the AI cannot finish it in one answer (see the type's notes).
    private func organize(_ batch: [Word], known: [String], job: Job, failures: Int, skippedRetried: Bool) async -> Result<[UUID: WordPlacement], AIError> {
        if Task.isCancelled { return .failure(.cancelled) }
        let inputs = batch.map { OrganizerWordInput(word: $0.spanish, translation: $0.translation, partOfSpeech: $0.partOfSpeech) }
        let reply = await job.environment.ai.organizeWords(inputs, existingCategories: known, settings: job.settings, apiKey: job.apiKey, model: job.model, language: job.environment.aiLanguage)
        switch reply {
        case .success(let result):
            var placements = Self.place(batch: batch, result: result, known: known, maxTags: job.settings.maxTagsPerWord)
            // Some words skipped (not the whole batch): one more try for just those, before they fall back to "Other".
            let answered = Set(result.entries.map { WordKey.identity($0.word) })
            let skipped = batch.filter { !answered.contains(WordKey.identity($0.spanish)) }
            if !skipped.isEmpty, skipped.count < batch.count, !skippedRetried {
                if case .success(let more) = await organize(skipped, known: Self.merged(known, placements), job: job, failures: failures, skippedRetried: true) {
                    placements.merge(more) { _, new in new }
                }
            }
            return .success(placements)
        case .failure(let error):
            if error == .cancelled || Task.isCancelled { return .failure(.cancelled) }
            guard error.isRetryable else { return .failure(error) }
            // Each split counts as an attempt, so a service that fails every call is given up on after a few levels, not after one call per word.
            if batch.count > 1, Self.splitHelps(error), failures + 1 < Self.maxAttempts {
                let middle = batch.count / 2
                let first = await organize(Array(batch[..<middle]), known: known, job: job, failures: failures + 1, skippedRetried: skippedRetried)
                guard case .success(var placements) = first else { return first }
                let second = await organize(Array(batch[middle...]), known: Self.merged(known, placements), job: job, failures: failures + 1, skippedRetried: skippedRetried)
                guard case .success(let rest) = second else { return second }
                placements.merge(rest) { _, new in new }
                return .success(placements)
            }
            guard failures + 1 < Self.maxAttempts else { return .failure(error) }
            try? await Task.sleep(nanoseconds: UInt64(retryPause * Double(failures + 1) * 1_000_000_000))
            return await organize(batch, known: known, job: job, failures: failures + 1, skippedRetried: skippedRetried)
        }
    }

    /// A reply that was cut off, unreadable or too slow is usually too big: half the words fit.
    static func splitHelps(_ error: AIError) -> Bool {
        switch error {
        case .truncated, .malformedResponse, .validationFailed, .timeout: return true
        default: return false
        }
    }

    private static func merged(_ known: [String], _ placements: [UUID: WordPlacement]) -> [String] {
        var out = known
        for placement in placements.values where !out.contains(placement.category) { out.append(placement.category) }
        return out
    }

    // MARK: Section plan

    /// The section names for a big library, chosen once from a sample spread over all of it. Empty when the AI cannot give
    /// a plan: the batches then find their sections as before.
    private func sectionPlan(for words: [Word], job: Job) async -> [String] {
        let sample = Self.sample(words, count: Self.planSampleSize)
        let lines = sample.map { "\($0.spanish) — \($0.translation)" }.joined(separator: "\n")
        let prompt = "LIBRARY SIZE: \(words.count) words. SAMPLE (\(sample.count) words):\n\(lines)"
        let reply = await job.environment.ai.generateJSON(
            prompt: prompt,
            systemInstruction: LibraryOrganizerPrompts.planInstruction(settings: job.settings, language: job.environment.aiLanguage, libraryCount: words.count),
            schema: LibraryOrganizerPrompts.planSchema,
            apiKey: job.apiKey, model: job.model, temperature: 0.2
        )
        guard case .success(let text) = reply else { return [] }
        return LibraryOrganizerPrompts.parsePlan(text)
    }

    /// `count` words spread evenly over `words` (all of them when there are fewer).
    static func sample(_ words: [Word], count: Int) -> [Word] {
        guard words.count > count, count > 0 else { return words }
        return (0..<count).map { words[$0 * words.count / count] }
    }

    /// Pure: maps an AI batch result onto the batch's words. Matching is by
    /// normalized headword; anything the AI missed lands in the fallback section.
    static func place(batch: [Word], result: OrganizerBatchResult, known: [String], maxTags: Int) -> [UUID: WordPlacement] {
        var byWord: [String: OrganizerBatchResult.Entry] = [:]
        for entry in result.entries { byWord[WordKey.identity(entry.word)] = entry }
        var knownNames = known
        var out: [UUID: WordPlacement] = [:]
        for word in batch {
            let entry = byWord[WordKey.identity(word.spanish)]
            var placement = LibraryTaxonomy.clean(WordPlacement(category: entry?.category ?? "", tags: entry?.tags ?? []))
            placement.category = LibraryTaxonomy.canonicalCategory(placement.category, known: knownNames)
            placement.tags = Array(placement.tags.prefix(maxTags))
            if !knownNames.contains(placement.category) { knownNames.append(placement.category) }
            out[word.id] = placement
        }
        return out
    }
}
