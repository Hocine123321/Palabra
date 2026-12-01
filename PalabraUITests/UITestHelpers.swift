import XCTest

extension XCUIApplication {
    /// Taps a row on the Spanish hub and waits for the pushed screen's navigation bar.
    @discardableResult
    func openHubRow(_ identifier: String, expectingNavigationBar title: String, timeout: TimeInterval = 10) -> Bool {
        // Type-agnostic: a SwiftUI list link can surface as a button or a cell.
        let row = descendants(matching: .any).matching(identifier: identifier).firstMatch
        guard row.waitForExistence(timeout: timeout) else {
            XCTFail("\(identifier) not found on the Spanish hub")
            return false
        }
        row.tap()
        return navigationBars[title].waitForExistence(timeout: timeout)
    }

    /// Taps the Vocabulary row on the Spanish hub and waits for the library.
    @discardableResult
    func openVocabulary(timeout: TimeInterval = 10) -> Bool {
        openHubRow("spanishRow.vocabulary", expectingNavigationBar: "Library", timeout: timeout)
    }

    /// Waits for a word added through the library's bar to leave the queue and reach the library, then opens it.
    func openQueuedWord(_ word: String, timeout: TimeInterval = 15) {
        // The queue row names the word too, so wait for it to go before looking for the library entry.
        let queued = buttons.matching(NSPredicate(format: "label == %@", "Remove \(word) from queue")).firstMatch
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: queued)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: timeout), .completed, "\(word) is still queued")
        // "Begins with": the queue row's remove button names the word too, and must never be tapped.
        let entry = buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", word)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: timeout), "\(word) did not reach the library")
        entry.tap()
    }

    /// Taps the Study card on the Spanish hub and waits for Study's home.
    @discardableResult
    func openStudy(timeout: TimeInterval = 10) -> Bool {
        openHubRow("spanishRow.study", expectingNavigationBar: "Study", timeout: timeout)
    }
}
