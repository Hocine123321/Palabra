import XCTest
import SwiftData
@testable import Palabra

final class SmartOrderTests: XCTestCase {
    private func order(_ words: [String]) -> [String] { SmartOrder.apply(words, text: { $0 }) }

    func testMonthsComeInCalendarOrder() {
        XCTAssertEqual(order(["marzo", "enero", "diciembre", "mayo"]), ["enero", "marzo", "mayo", "diciembre"])
    }

    func testTheSeriesStaysWhereItsFirstMemberWas() {
        XCTAssertEqual(order(["casa", "marzo", "perro", "enero", "gato"]), ["casa", "enero", "marzo", "perro", "gato"])
    }

    func testAccentsCasesAndArticlesDoNotMatter() {
        XCTAssertEqual(order(["El Sábado", "el lunes", "Miércoles"]), ["el lunes", "Miércoles", "El Sábado"])
        XCTAssertEqual(order(["setiembre", "agosto", "octubre"]), ["agosto", "setiembre", "octubre"])
    }

    func testOneMemberAloneIsNotASeries() {
        XCTAssertEqual(order(["mayo", "casa", "perro"]), ["mayo", "casa", "perro"])
    }

    func testNumbersWrittenInSpanishAndDigits() {
        XCTAssertEqual(order(["cien", "tres", "treinta y uno", "veintidós", "dos mil", "quince", "7"]),
                       ["tres", "7", "quince", "veintidós", "treinta y uno", "cien", "dos mil"])
        XCTAssertEqual(SmartOrder.numberValue("dos mil quinientos veintiuno"), 2521)
        XCTAssertEqual(SmartOrder.numberValue("un millón"), 1_000_000)
        XCTAssertEqual(SmartOrder.numberValue("cuarenta y cinco"), 45)
        XCTAssertNil(SmartOrder.numberValue("casa"))
        XCTAssertNil(SmartOrder.numberValue("tres casas"))
    }

    func testAmbiguousWordJoinsTheSeriesWithMoreMembers() {
        // "mañana" is a part of the day and a relative day; here the days of the day have more members.
        XCTAssertEqual(order(["noche", "mañana", "tarde", "ayer"]), ["mañana", "tarde", "noche", "ayer"])
        // "segundo" is an ordinal and a unit of time; here the ordinals have more members.
        XCTAssertEqual(order(["tercero", "segundo", "primero"]), ["primero", "segundo", "tercero"])
    }

    func testTwoSeriesAreEachKeptTogether() {
        XCTAssertEqual(order(["viernes", "abril", "lunes", "febrero"]), ["lunes", "viernes", "febrero", "abril"])
    }

    func testEmptyAndSingleListsAreUntouched() {
        XCTAssertEqual(order([]), [])
        XCTAssertEqual(order(["uno"]), ["uno"])
    }

    func testTiesKeepTheOriginalOrder() {
        XCTAssertEqual(order(["dos", "2", "uno"]), ["uno", "dos", "2"])
    }
}

@MainActor
final class SectionEditsTests: XCTestCase {
    private func word(_ id: UUID = UUID(), _ category: String?) -> WordSummary {
        WordSummary(id: id, spanish: "x", translation: "y", category: category)
    }

    func testSummariesCountWordsPerSection() {
        let result = SectionEdits.summaries([word("Food"), word("Food"), word("Travel"), word(nil)])
        XCTAssertEqual(result, [SectionSummary(name: "Food", count: 2), SectionSummary(name: "Travel", count: 1)])
    }

    func testRenameToAnExistingSectionMerges() {
        XCTAssertEqual(SectionEdits.resolvedName("food", existing: ["Food", "Travel"]), "Food")
        XCTAssertEqual(SectionEdits.resolvedName("  Weather  ", existing: ["Food"]), "Weather")
        XCTAssertNil(SectionEdits.resolvedName("   ", existing: ["Food"]))
    }

    func testTagsAreSplitCleanedAndLimited() {
        XCTAssertEqual(SectionEdits.parseTags("Verb, #Common ,verb,, food"), ["verb", "common", "food"])
        XCTAssertEqual(SectionEdits.tagsText(["a", "b"]), "a, b")
        XCTAssertEqual(SectionEdits.parseTags("a,b,c,d,e,f,g,h").count, LibraryTaxonomy.maxTagsPerWord)
    }

    func testCollapsedSectionsRoundTripAndToggle() {
        var raw = ""
        raw = CollapsedSections.toggled("Food, & drink", in: raw)
        raw = CollapsedSections.toggled("Travel", in: raw)
        XCTAssertEqual(CollapsedSections.decode(raw), ["Food, & drink", "Travel"])
        raw = CollapsedSections.toggled("Travel", in: raw)
        XCTAssertEqual(CollapsedSections.decode(raw), ["Food, & drink"])
        XCTAssertEqual(CollapsedSections.decode("not json"), [])
    }

    func testMovingAndRemovingASectionKeepsTagsAndWords() {
        let repository = SwiftDataWordRepository(context: ModelContext(try! ModelContainer(for: Schema([Word.self]), configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])))
        let content = WordContent(
            word: "a", examples: [.init(context: "a", spanish: "u", english: "o"), .init(context: "b", spanish: "d", english: "t"), .init(context: "c", spanish: "t", english: "t")],
            meaning: .init(translations: ["t"], explanation: "e"), usage: .init(explanation: "u", register: "r", nuance: nil),
            forms: .init(partOfSpeech: "noun", groups: []), similarWords: []
        )
        let one = repository.insert(spanish: "uno", key: "uno", searchKey: "uno", content: content, rawJSON: Data())
        let two = repository.insert(spanish: "dos", key: "dos", searchKey: "dos", content: content, rawJSON: Data())
        let other = repository.insert(spanish: "tres", key: "tres", searchKey: "tres", content: content, rawJSON: Data())
        repository.updatePlacement(id: one.id, category: "Numbers", tags: ["x"])
        repository.updatePlacement(id: two.id, category: "Numbers", tags: [])
        repository.updatePlacement(id: other.id, category: "Other", tags: ["y"])

        repository.moveSection("Numbers", to: "Counting")
        XCTAssertEqual(repository.word(id: one.id)?.category, "Counting")
        XCTAssertEqual(repository.word(id: one.id)?.tags, ["x"])
        XCTAssertEqual(repository.word(id: other.id)?.category, "Other")

        repository.moveSection("Counting", to: nil)
        XCTAssertNil(repository.word(id: one.id)?.category)
        XCTAssertNil(repository.word(id: two.id)?.category)
        XCTAssertEqual(repository.word(id: one.id)?.tags, ["x"], "tags stay when a section is removed")
        XCTAssertEqual(repository.wordCount(), 3)
    }

    func testOldOrganizerSettingsTurnSmartOrderOn() throws {
        let old = Data(#"{"groupIntoSections":false}"#.utf8)
        let settings = try JSONDecoder().decode(OrganizerSettings.self, from: old)
        XCTAssertTrue(settings.smartOrder)
        XCTAssertFalse(settings.groupIntoSections)
    }
}
