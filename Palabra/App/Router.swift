import SwiftUI

/// The app's top-level tabs. Study is not one: it is a screen of the Spanish tab (`Router.Destination.studyHome`).
enum AppTab: Hashable {
    case spanish
    case solve
    case books
    case settings
}

@MainActor
@Observable
final class Router {
    /// Pushed screens of the Spanish tab only. Settings, Solve and Books own their own stacks.
    enum Destination: Hashable {
        case vocabulary
        case wordDetail(UUID)
        case artifacts
        case artifactDetail(UUID)
        case needReview
        case chatList
        case chat(UUID)
        /// Study's home, and every screen pushed above it (`StudyRoute`s live in this same path; see `studyRoutes`).
        case studyHome
        case study(StudyRoute)
    }

    var path: [Destination] = []
    var tab: AppTab = .spanish
    /// The words in the order the library showed them when one was opened: the word screen swipes between
    /// neighbours in this order. Empty (or not containing the word) means no swiping.
    var wordOrder: [UUID] = []

    /// The Study screens above `.studyHome`, as the array the Study views edit. Setting it replaces them and leaves the rest of the path alone.
    var studyRoutes: [StudyRoute] {
        get {
            path.compactMap { destination -> StudyRoute? in
                if case .study(let route) = destination { return route }
                return nil
            }
        }
        set {
            let others = path.filter { destination in
                if case .study = destination { return false }
                return true
            }
            path = others + newValue.map { Destination.study($0) }
        }
    }

    /// Study is reached from the Spanish tab only. Already inside Study (however deep) it stays where it is.
    func openStudy() {
        tab = .spanish
        if path.first != .studyHome { path = [.studyHome] }
    }

    /// Starts an all-deck review with Study underneath it, so Back goes to the decks.
    func openReview() {
        tab = .spanish
        path = [.studyHome, .study(.review(nil))]
    }

    /// Settings is its own tab, so this works the same from every tab.
    func openSettings() { tab = .settings }

    /// Always lands on the word with the library underneath it, so Back goes to the
    /// library (not the hub) and an already-pushed library or detail is never stacked twice.
    func openWord(_ id: UUID) {
        tab = .spanish
        path = [.vocabulary, .wordDetail(id)]
    }
}
