import XCTest
@testable import Palabra

/// Pins what the hidden surprises react to and what they leave alone. Deliberately says nothing about wording.
final class EasterEggsTests: XCTestCase {
    private func date(_ month: Int, _ day: Int, hour: Int = 10) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testFoldRemovesAccentsPunctuationAndCase() {
        XCTAssertEqual(EasterEggs.fold("  ¿Cuál es el  SENTIDO, de la vida?! "), "cual es el sentido de la vida")
    }

    // MARK: typed

    func testTypedPhrasesAreCaughtWhateverTheirCaseOrPunctuation() {
        XCTAssertNotNil(EasterEggs.typed("Arriba, arriba, abajo, abajo, izquierda, derecha, izquierda, derecha, B, A"))
        XCTAssertTrue(EasterEggs.typed("arriba arriba abajo abajo izquierda derecha izquierda derecha b a start")?.confetti == true)
        XCTAssertNotNil(EasterEggs.typed("¿Cuál es el sentido de la vida?"))
        XCTAssertNotNil(EasterEggs.typed("Hola, Palabra!"))
    }

    func testOrdinaryWordsAndPartsOfThePhrasesAreLeftAlone() {
        for word in ["arriba", "casa", "hola", "vida", "arriba abajo", "sentido"] {
            XCTAssertNil(EasterEggs.typed(word), word)
        }
    }

    // MARK: search

    func testSearchEggsOnlyForTheirNames() {
        XCTAssertNotNil(EasterEggs.search("Molinos"))
        XCTAssertNotNil(EasterEggs.search(" don quijote "))
        XCTAssertNotNil(EasterEggs.search("ñ"))
        XCTAssertNil(EasterEggs.search("n"))
        XCTAssertNil(EasterEggs.search(""))
        XCTAssertNil(EasterEggs.search("casa"))
    }

    // MARK: shake

    func testShakeLinesCycleAndTheLastOneHasNoConfetti() {
        let first = EasterEggs.shake(count: 1)
        XCTAssertTrue(first.confetti)
        XCTAssertEqual(EasterEggs.shake(count: 5), first)
        XCTAssertFalse(EasterEggs.shake(count: 4).confetti)
        XCTAssertEqual(EasterEggs.shake(count: 0), first)
    }

    // MARK: placeholder

    func testPlaceholderOnSpecialDaysAndHours() {
        XCTAssertNotNil(EasterEggs.placeholder(now: date(12, 25), calendar: utc))
        XCTAssertNotNil(EasterEggs.placeholder(now: date(1, 6), calendar: utc))
        XCTAssertNotNil(EasterEggs.placeholder(now: date(3, 3, hour: 15), calendar: utc), "siesta")
        XCTAssertNotNil(EasterEggs.placeholder(now: date(3, 3, hour: 2), calendar: utc), "late night")
    }

    func testPlaceholderIsNilOnAnOrdinaryDay() {
        XCTAssertNil(EasterEggs.placeholder(now: date(3, 3, hour: 10), calendar: utc))
        XCTAssertNil(EasterEggs.placeholder(now: date(3, 3, hour: 17), calendar: utc))
        XCTAssertNil(EasterEggs.placeholder(now: date(3, 3, hour: 5), calendar: utc))
    }

    func testADayWinsOverAnHour() {
        XCTAssertEqual(EasterEggs.placeholder(now: date(12, 31, hour: 15), calendar: utc),
                       EasterEggs.placeholder(now: date(12, 31, hour: 10), calendar: utc))
    }

    // MARK: saved

    func testMilestonesOnlyOnTheExactCount() {
        XCTAssertEqual(EasterEggs.saved(word: "casa", total: 100)?.confetti, true)
        XCTAssertNil(EasterEggs.saved(word: "casa", total: 99))
        XCTAssertNil(EasterEggs.saved(word: "casa", total: 101))
    }

    func testProverbHalvesGetTheirEnding() {
        XCTAssertEqual(EasterEggs.saved(word: "Dime con quién andas", total: 7)?.text, "…y te diré quién eres.")
        XCTAssertEqual(EasterEggs.saved(word: "más vale tarde", total: 7)?.text, "…que nunca.")
        XCTAssertNil(EasterEggs.saved(word: "más vale tarde que nunca", total: 7))
    }

    func testUntranslatableWords() {
        XCTAssertNotNil(EasterEggs.saved(word: "sobremesa", total: 7))
        XCTAssertNotNil(EasterEggs.saved(word: "Duende", total: 7))
    }

    func testAllFiveVowelsExactlyOnce() {
        XCTAssertTrue(EasterEggs.isAllFiveVowelsOnce(EasterEggs.fold("murciélago")))
        XCTAssertTrue(EasterEggs.isAllFiveVowelsOnce("euforia"))
        XCTAssertFalse(EasterEggs.isAllFiveVowelsOnce("reeducacion"), "has all five, but e is there three times")
        XCTAssertFalse(EasterEggs.isAllFiveVowelsOnce("aeiou ya"), "one word only")
        XCTAssertFalse(EasterEggs.isAllFiveVowelsOnce("casa"))
    }

    func testPalindromes() {
        for word in ["oso", "reconocer", "anilina", "amor a roma"] {
            XCTAssertTrue(EasterEggs.isPalindrome(EasterEggs.fold(word)), word)
        }
        for word in ["casa", "a", "aa", ""] {
            XCTAssertFalse(EasterEggs.isPalindrome(EasterEggs.fold(word)), word)
        }
        XCTAssertNotNil(EasterEggs.saved(word: "Reconocer", total: 7))
    }

    func testLongWordsButNotLongPhrases() {
        XCTAssertNotNil(EasterEggs.saved(word: "electroencefalograma", total: 7))
        XCTAssertNil(EasterEggs.saved(word: "una frase muy muy larga de verdad", total: 7))
    }

    func testAnOrdinaryWordHasNoSurprise() {
        for word in ["casa", "perro", "hablar", "gato"] {
            XCTAssertNil(EasterEggs.saved(word: word, total: 7), word)
        }
    }

    // MARK: switched off in tests

    func testSurprisesAreOffWhileTestsRun() {
        XCTAssertFalse(EasterEggs.enabled)
    }
}
