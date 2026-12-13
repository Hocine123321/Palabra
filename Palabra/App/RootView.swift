import CoreSpotlight
import SwiftUI

struct RootView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var dueCount = 0
    @State private var readyToStudy = 0

    var body: some View {
        @Bindable var env = environment
        TabView(selection: $env.router.tab) {
            NavigationStack(path: $env.router.path) {
                SpanishHomeView(
                    readyToStudy: readyToStudy,
                    onStartReview: { environment.router.openReview() },
                    onLibraryCountChanged: {
                        environment.syncVocabularyCards()
                        refreshDueBadge()
                    }
                )
                    .navigationDestination(for: Router.Destination.self) { destination in
                        switch destination {
                        case .vocabulary:
                            VocabularyLibraryView()
                        case .wordDetail(let id):
                            WordDetailHost(wordID: id, banner: { AnyView(ReviewNeedBanner(wordID: $0)) }, onAsk: openChat)
                        case .artifacts:
                            ArtifactsListView()
                        case .artifactDetail(let id):
                            ArtifactDetailView(artifactID: id)
                        case .needReview:
                            NeedReviewView()
                        case .chatList:
                            ChatListView()
                        case .chat(let id):
                            ChatView(conversationID: id)
                        case .studyHome:
                            StudyHomeView(path: studyPath)
                        case .study(let route):
                            StudyRouteView(route: route, path: studyPath, cardAccessory: { AnyView(VocabularyCardPronunciation(wordID: $0)) }, cardTint: { WordTint.cardTint(front: $0) })
                        }
                    }
            }
            .tabItem { Label("Spanish", systemImage: "text.book.closed") }
            .badge(dueCount)
            .tag(AppTab.spanish)

            SolveRootView()
                .tabItem { Label("Solve", systemImage: "function") }
                .tag(AppTab.solve)

            BooksRootView()
                .tabItem { Label("Books", systemImage: "books.vertical") }
                .tag(AppTab.books)

            NavigationStack { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        // UIKit-backed containers (tab bar, navigation, forms) keep the old layout direction on a live
        // language change; a new identity rebuilds the tree as a relaunch would. Tab and path live in the router.
        .id(environment.appLanguage)
        .overlay(alignment: .top) { ResilienceOverlay() }
        .overlay { EggOverlay() }
        // The deeper orange: toolbar text and link buttons need 4.5:1 on cream, and white labels on prominent buttons need it too.
        .tint(Theme.accentDeep)
        .preferredColorScheme(environment.appearanceMode.colorScheme)
        .environment(\.locale, environment.appLanguage.locale)
        .environment(\.layoutDirection, environment.appLanguage.layoutDirection)
        .fullScreenCover(isPresented: onboardingBinding) {
            OnboardingView()
        }
        .onAppear {
            environment.syncVocabularyCards()
            environment.syncReviewNeeds()
            refreshDueBadge()
        }
        // Reviewing happens in Study, on the Spanish tab; coming back to any tab refreshes the count.
        .onChange(of: environment.router.tab) { _, _ in refreshDueBadge() }
        // Study is a screen of the Spanish stack now: leaving it (or any screen) refreshes the count shown on its card and the tab.
        .onChange(of: environment.router.path) { _, _ in refreshDueBadge() }
        .onChange(of: environment.newCardsPerDay) { _, _ in refreshDueBadge() }
        // Picks up anything queued offline: once on launch, and again every
        // time the app returns to the foreground (a drain already in
        // progress, or an empty queue, makes this a no-op).
        .task { environment.queueProcessor.drain(environment: environment) }
        .task {
            await environment.migrateLegacyPronunciation()
            await backfillPronunciation()
        }
        .task { await environment.mirrorSyncIfEnabled() }
        .task { SpotlightIndexer.reindex(environment.repository.wordSummaries()) }
        .task { await ReminderScheduler.reschedule(environment: environment) }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                environment.queueProcessor.drain(environment: environment)
                refreshDueBadge()
                consumeIntent()
                Task { await environment.mirrorSyncIfEnabled() }
                Task { await backfillPronunciation() }
            } else if newPhase == .background {
                // Fresh numbers for the reminder, and a current index for iOS search.
                SpotlightIndexer.reindex(environment.repository.wordSummaries())
                Task { await ReminderScheduler.reschedule(environment: environment) }
            }
        }
        // A word tapped in iOS search.
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let id = SpotlightIndexer.wordID(from: activity) { environment.router.openWord(id) }
        }
        // A .palabra file opened from Files, the share sheet or AirDrop.
        .onOpenURL { url in
            if url.isFileURL { environment.openLibraryFile(url) }
        }
        // A Shortcut or the Action button (Random Word, Open Study).
        .onChange(of: IntentBridge.shared.pending) { _, _ in consumeIntent() }
        .onAppear { consumeIntent() }
    }

    /// The Study screens' path: they live in the Spanish stack, above `.studyHome`.
    private var studyPath: Binding<[StudyRoute]> {
        Binding(get: { environment.router.studyRoutes }, set: { environment.router.studyRoutes = $0 })
    }

    private func consumeIntent() {
        guard let action = IntentBridge.shared.pending else { return }
        IntentBridge.shared.pending = nil
        switch action {
        case .randomWord:
            let ids = environment.repository.wordSummaries().map(\.id)
            guard let id = RandomWord.pick(from: ids, excluding: nil) else { return }
            environment.router.wordOrder = ids
            environment.router.openWord(id)
        case .openStudy:
            environment.router.openStudy()
        }
    }

    /// Not under UI tests: the stub answers would add audio to seeded words behind the tests' backs.
    private func backfillPronunciation() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestStub") { return }
        #endif
        await environment.backfillPronunciation()
    }

    private func refreshDueBadge() {
        let now = Date()
        let counts = environment.cards.counts(now: now)
        let due = DeckCounts.totalDue(counts)
        let fresh = counts.values.reduce(0) { $0 + $1.new }
        let allowance = fresh > 0 ? environment.cards.remainingNewCards(now: now, newLimit: environment.newCardsPerDay) : 0
        dueCount = due
        readyToStudy = due + min(fresh, allowance)
    }

    /// "Ask about this word": find or create the chat for the word (importing the word's old chat the first
    /// time) and push it above the word page. This is the one place that knows both `Word` and `Chat`.
    private func openChat(wordID: UUID, title: String) {
        let id: UUID
        if let existing = environment.chat.conversation(forWordID: wordID) {
            id = existing.id
        } else {
            let legacy = environment.repository.word(id: wordID)?.chat ?? []
            let turns = legacy.filter { $0.status == .sent && !$0.text.isEmpty }.map {
                ChatTurn(role: $0.role == .user ? .user : .assistant, text: $0.text, createdAt: $0.createdAt)
            }
            id = environment.chat.create(title: title, wordID: wordID, turns: turns, now: Date()).id
        }
        environment.router.path.append(.chat(id))
    }

    private var onboardingBinding: Binding<Bool> {
        Binding(get: { !environment.hasCompletedOnboarding }, set: { environment.hasCompletedOnboarding = !$0 })
    }
}
