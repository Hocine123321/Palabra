import SwiftUI

/// One pushed Study screen. Study has no tab or stack of its own: the app pushes `StudyHomeView` and these screens onto the
/// Spanish stack, and hands in the path they edit (`path.append(.deck(id))`, `path.removeAll()` goes back to Study's home).
struct StudyRouteView: View {
    let route: StudyRoute
    @Binding var path: [StudyRoute]
    /// Passed in by the app so cards mirrored from library words can show pronunciation.
    var cardAccessory: (UUID) -> AnyView = { _ in AnyView(EmptyView()) }
    /// Passed in by the app: a tint for a card's front (a colour word gets its colour), nil for the deck's own tint.
    var cardTint: (String) -> Color? = { _ in nil }

    var body: some View {
        switch route {
        case .review(let deckID):
            ReviewView(deckID: deckID, cardAccessory: cardAccessory, cardTint: cardTint)
        case .deck(let id):
            DeckDetailView(deckID: id, path: $path)
        case .examSetup:
            ExamSetupView(path: $path)
        case .exam(let config):
            ExamSessionView(config: config, path: $path)
        case .examHistory:
            ExamHistoryView(path: $path)
        case .examResult(let id):
            ExamResultView(examID: id, path: $path)
        }
    }
}
