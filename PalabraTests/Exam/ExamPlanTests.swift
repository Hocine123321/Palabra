import XCTest
@testable import Palabra

/// The plan the setup screen shows must match what `ExamBuilder` will actually do.
final class ExamPlanTests: XCTestCase {
    private let library = ExamFixtures.library()

    func testThePoolIsWhatTheSourceOffers() {
        XCTAssertEqual(ExamPlan.poolCount(.all, words: library), 8)
        XCTAssertEqual(ExamPlan.poolCount(.weakest, words: library), 8)
        XCTAssertEqual(ExamPlan.poolCount(.recent, words: library), 8)
        XCTAssertEqual(ExamPlan.poolCount(.needReview, words: library), 2)
        XCTAssertEqual(ExamPlan.poolCount(.section("Food"), words: library), 2)
        XCTAssertEqual(ExamPlan.poolCount(.section("Verbs"), words: library), 2)
        XCTAssertEqual(ExamPlan.poolCount(.section("Missing"), words: library), 0)
        // Tags are matched ignoring case, the way the builder matches them.
        XCTAssertEqual(ExamPlan.poolCount(.tag("COMMON"), words: library), 2)
        XCTAssertEqual(ExamPlan.poolCount(.words([library[0].id, library[1].id, UUID()]), words: library), 2)
    }

    func testAPlanCountsQuestionsWordsAndTime() {
        var config = ExamConfig()
        config.questionCount = 10
        config.skills = [.vocabulary]
        let plan = ExamPlan(config: config, words: library)
        XCTAssertEqual(plan.poolCount, 8)
        XCTAssertEqual(plan.questionCount, 10)
        // Ten questions, eight words: a long exam asks two of them twice.
        XCTAssertEqual(plan.wordsAsked, 8)
        XCTAssertEqual(plan.kinds, [.meaningChoice, .reverseChoice, .similarChoice, .matchPairs])
        // The four vocabulary kinds average 18 s, times ten questions.
        XCTAssertEqual(plan.estimatedSeconds, 180)
        XCTAssertEqual(plan.estimatedMinutes, 3)
        XCTAssertTrue(plan.canStart)
        XCTAssertFalse(plan.isThinPool)
    }

    func testAShortExamNeverClaimsMoreWordsThanItAsks() {
        var config = ExamConfig()
        config.questionCount = 5
        config.skills = [.typing]
        let plan = ExamPlan(config: config, words: library)
        XCTAssertEqual(plan.questionCount, 5)
        XCTAssertEqual(plan.wordsAsked, 5)
        XCTAssertEqual(plan.estimatedMinutes, 2) // 5 × 22 s = 110 s
    }

    func testAPlanWithoutWordsOrSkillsCannotStart() {
        var config = ExamConfig()
        config.source = .needReview
        config.skills = []
        var plan = ExamPlan(config: config, words: library)
        XCTAssertFalse(plan.canStart)
        XCTAssertEqual(plan.questionCount, 0)
        XCTAssertEqual(plan.estimatedMinutes, 0)

        config.source = .section("Nothing here")
        config.skills = [.vocabulary]
        plan = ExamPlan(config: config, words: library)
        XCTAssertFalse(plan.canStart)
        XCTAssertEqual(plan.poolCount, 0)
    }

    func testRecentlyAddedOnlyOffersTheNewestQuestionsWorth() {
        var config = ExamConfig()
        config.source = .recent
        config.questionCount = 5
        config.skills = [.typing]
        let plan = ExamPlan(config: config, words: library)
        // The builder takes the newest five, so the exam only offers five.
        XCTAssertEqual(plan.poolCount, 5)
        XCTAssertEqual(plan.wordsAsked, 5)

        config.questionCount = 30
        XCTAssertEqual(ExamPlan(config: config, words: library).poolCount, 8)
    }

    func testAThinPoolIsFlagged() {
        var config = ExamConfig()
        config.questionCount = 5
        let plan = ExamPlan(config: config, words: Array(library.prefix(3)))
        XCTAssertTrue(plan.isThinPool)
        XCTAssertEqual(plan.wordsAsked, 3)
        XCTAssertEqual(plan.questionCount, 5)
        // Three words, five questions: still a startable exam.
        XCTAssertTrue(plan.canStart)
        XCTAssertEqual(ExamPlan(config: config, words: []).isThinPool, false)
    }

    func testTwoWordsMakeAtMostFourQuestions() {
        var config = ExamConfig()
        config.questionCount = 20
        config.skills = [.typing]
        let plan = ExamPlan(config: config, words: Array(library.prefix(2)))
        // Each word is asked twice at most (the builder never repeats the list a third time).
        XCTAssertEqual(plan.questionCount, 4)
        XCTAssertEqual(plan.wordsAsked, 2)
        XCTAssertTrue(plan.canStart)
    }

    func testThePlanAgreesWithTheBuilderOnTheWordsAsked() {
        var config = ExamConfig()
        config.questionCount = 6
        config.skills = ExamFixtures.offlineSkills
        let plan = ExamPlan(config: config, words: library)
        var builder = ExamBuilder(rng: SeededGenerator(seed: 7), pool: library)
        let planned = builder.plannedWords(config: config, stats: [:])
        XCTAssertEqual(planned.count, plan.questionCount)
        XCTAssertEqual(Set(planned.map(\.id)).count, plan.wordsAsked)
    }

    func testThePlanAgreesWithTheBuilderForEverySource() {
        let sources: [ExamSource] = [.all, .weakest, .recent, .needReview, .section("Food"), .tag("common")]
        for source in sources {
            var config = ExamConfig()
            config.source = source
            config.questionCount = 5
            config.skills = [.typing]
            let plan = ExamPlan(config: config, words: library)
            var builder = ExamBuilder(rng: SeededGenerator(seed: 11), pool: library)
            let planned = builder.plannedWords(config: config, stats: [:])
            XCTAssertEqual(Set(planned.map(\.id)).count, plan.wordsAsked, "\(source)")
            XCTAssertEqual(planned.count, plan.questionCount, "\(source)")
        }
    }

    // MARK: - Comparison with earlier exams

    func testABenchmarkComparesWithTheLastAndTheBest() {
        let benchmark = ExamBenchmark.make(percents: [70, 80, 60])
        XCTAssertEqual(benchmark.previousPercent, 70)
        XCTAssertEqual(benchmark.bestPercent, 80)
        XCTAssertEqual(benchmark.examCount, 3)
        XCTAssertEqual(benchmark.change(from: 85), 15)
        XCTAssertEqual(benchmark.change(from: 55), -15)
        XCTAssertTrue(benchmark.isNewBest(85))
        XCTAssertFalse(benchmark.isNewBest(80))
        XCTAssertFalse(benchmark.isNewBest(70))
    }

    func testAFirstExamHasNothingToCompare() {
        let benchmark = ExamBenchmark.make(percents: [])
        XCTAssertEqual(benchmark, .none)
        XCTAssertNil(benchmark.change(from: 90))
        XCTAssertFalse(benchmark.isNewBest(90))
    }
}
