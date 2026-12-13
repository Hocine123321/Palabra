import Foundation

/// What an exam will look like before it starts: how many questions, how many words they cover, roughly how long it
/// takes and which kinds will be asked. Pure: no storage, no clock, no UI, so the setup screen can promise exactly what
/// `ExamBuilder` will deliver.
struct ExamPlan: Equatable, Sendable {
    /// Questions the exam will ask.
    let questionCount: Int
    /// Different words those questions cover (a long exam asks some words twice).
    let wordsAsked: Int
    /// Words the chosen source offers: the exam's pool.
    let poolCount: Int
    /// Rough time to answer everything, from the kinds of question the chosen skills allow.
    let estimatedSeconds: Int
    /// The question kinds that will be asked, in the order the skills are listed.
    let kinds: [ExamQuestionKind]

    init(config: ExamConfig, words: [ExamWord]) {
        let offered = Self.poolCount(config.source, words: words)
        let allowed = config.kinds
        // "Recently added" only ever offers the newest questions' worth, exactly as the builder selects.
        var pool = offered
        if case .recent = config.source { pool = min(offered, max(1, config.questionCount)) }
        poolCount = pool
        kinds = allowed
        guard pool > 0, !allowed.isEmpty else {
            questionCount = 0
            wordsAsked = 0
            estimatedSeconds = 0
            return
        }
        let questions = max(1, config.questionCount)
        // Each word is asked once, then the list is repeated once if the exam is longer: no more questions fit than
        // that, so the plan never promises more than the builder can make.
        questionCount = min(questions, pool * 2)
        wordsAsked = min(pool, questionCount)
        // The kinds are mixed at random, so the average is the honest estimate.
        let perQuestion = allowed.reduce(0) { $0 + Self.seconds(for: $1) } / allowed.count
        estimatedSeconds = perQuestion * questionCount
    }

    var canStart: Bool { questionCount > 0 }

    /// The source has fewer words than a matching question needs, so some kinds will be skipped.
    var isThinPool: Bool {
        guard poolCount > 0 else { return false }
        return poolCount < ExamBuilder<SystemRandomNumberGenerator>.matchSize
    }

    /// Whole minutes, rounded, never zero for an exam that can start ("about 1 min").
    var estimatedMinutes: Int {
        guard estimatedSeconds > 0 else { return 0 }
        return max(1, Int((Double(estimatedSeconds) / 60).rounded()))
    }

    /// How long one question of this kind takes to answer, on average (seconds).
    static func seconds(for kind: ExamQuestionKind) -> Int {
        switch kind {
        case .meaningChoice, .reverseChoice: return 12
        case .similarChoice: return 15
        case .matchPairs: return 35
        case .typeSpanish, .typeMeaning: return 22
        case .fillBlank: return 20
        case .formChoice: return 15
        case .reorder: return 30
        case .listening: return 20
        case .speaking: return 15
        case .writeSentence, .translate: return 45
        }
    }

    /// How many library words a source offers. The setup screen shows this number and `ExamBuilder` selects from it, so
    /// the two can never disagree.
    static func poolCount(_ source: ExamSource, words: [ExamWord]) -> Int {
        switch source {
        case .all, .weakest, .recent:
            return words.filter { !$0.headword.trimmingCharacters(in: .whitespaces).isEmpty }.count
        case .needReview:
            return words.filter(\.needsReview).count
        case .section(let name):
            return words.filter { $0.category == name }.count
        case .tag(let tag):
            return words.filter { word in
                word.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }.count
        case .words(let ids):
            let wanted = Set(ids)
            return words.filter { wanted.contains($0.id) }.count
        }
    }
}

/// How one exam compares with the ones before it, for the result screen. Pure: the caller passes the percents, newest
/// first, of the exams it should be compared with (never the exam itself).
struct ExamBenchmark: Equatable, Sendable {
    /// The exam right before this one.
    var previousPercent: Int?
    var bestPercent: Int?
    /// How many earlier exams it is compared with.
    var examCount: Int

    static let none = ExamBenchmark(previousPercent: nil, bestPercent: nil, examCount: 0)

    static func make(percents: [Int]) -> ExamBenchmark {
        ExamBenchmark(previousPercent: percents.first, bestPercent: percents.max(), examCount: percents.count)
    }

    /// Points above (positive) or below (negative) the previous exam, nil for a first exam.
    func change(from percent: Int) -> Int? {
        guard let previousPercent else { return nil }
        return percent - previousPercent
    }

    /// True when no earlier exam did better.
    func isNewBest(_ percent: Int) -> Bool {
        guard examCount > 0, let bestPercent else { return false }
        return percent > bestPercent
    }
}
