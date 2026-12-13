import Combine
import SwiftUI
import SwiftData

/// Root of the Spanish tab. RootView resolves navigation and supplies Study availability.
struct SpanishHomeView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Query(SpanishHomeView.summaryDescriptor) private var words: [Word]
    let readyToStudy: Int
    var onStartReview: () -> Void
    var onLibraryCountChanged: () -> Void

    @State private var needCount = 0
    @State private var today = Date()

    static var summaryDescriptor: FetchDescriptor<Word> {
        var descriptor = FetchDescriptor<Word>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.propertiesToFetch = [\.id, \.key, \.spanish, \.translation]
        return descriptor
    }

    var body: some View {
        let summary = HubSummary(newestFirst: words, on: today)
        let toolsLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Theme.Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Spacing.sm))
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if readyToStudy > 0 { reviewShortcut }

                NavigationLink(value: Router.Destination.vocabulary) {
                    libraryCard(summary)
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityIdentifier("spanishRow.vocabulary")

                Text("Study tools")
                    .font(Theme.Font.heading)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)

                toolsLayout {
                    toolLink("Study", destination: .studyHome, icon: "rectangle.stack", tint: Theme.tileTints[1], id: "spanishRow.study")
                    toolLink("Need Review", destination: .needReview, icon: "flag", tint: Theme.tileTints[4], id: "spanishRow.needReview", badge: needCount)
                }
                toolsLayout {
                    toolLink("Chat", destination: .chatList, icon: "bubble.left.and.bubble.right", tint: Theme.tileTints[2], id: "spanishRow.chat")
                    toolLink("Artifacts", destination: .artifacts, icon: "sparkles", tint: Theme.tileTints[3], id: "spanishRow.artifacts")
                }

                if let highlight = summary.highlight {
                    Button { environment.router.openWord(highlight.id) } label: { wordOfTheDayCard(highlight) }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .accessibilityIdentifier("spanishRow.wordOfDay")
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.lg)
            .frame(maxWidth: .infinity)
        }
        .background { ScreenBackdrop(style: .rich) }
        .navigationTitle("Spanish")
        .onAppear(perform: refreshHub)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshHub() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
        .onChange(of: words.count) { _, _ in
            onLibraryCountChanged()
            refreshHub()
        }
    }

    private func refreshHub() {
        today = Date()
        environment.syncReviewNeeds()
        needCount = environment.review.openCount()
    }

    private var reviewShortcut: some View {
        Button(action: onStartReview) {
            CutoutCard(tint: Theme.tileTints[1], cornerRadius: Theme.Radius.card) {
                HStack(spacing: Theme.Spacing.md) {
                    IconTile(systemImage: "play.fill", tint: Color.white.opacity(0.55), size: 44)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Start Review").font(Theme.Font.heading)
                        if readyToStudy == 1 {
                            Text("1 card ready")
                        } else {
                            Text("\(readyToStudy) cards ready")
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    forwardArrow
                }
                .padding(Theme.Spacing.md)
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityIdentifier("spanishRow.startReview")
    }

    private var forwardArrow: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.bold))
            .frame(width: 32, height: 32)
            .background(Color.white.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }

    /// The library hero previews recent entries without introducing nested buttons.
    private func libraryCard(_ summary: HubSummary) -> some View {
        let inset = Theme.Spacing.md + 2
        return CutoutCard(tint: Theme.tileTints[4]) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.sm + 4) {
                    IconTile(systemImage: "text.book.closed", tint: Color.white.opacity(0.45), size: 40)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("Vocabulary").font(Theme.Font.title)
                        if summary.wordCount == 0 {
                            Text("Build your Spanish library")
                        } else if summary.wordCount == 1 {
                            Text("1 saved entry")
                        } else {
                            Text("\(summary.wordCount) saved entries")
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    forwardArrow
                }
                if !summary.recent.isEmpty && !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: Theme.Spacing.sm) {
                        ForEach(summary.recent) { word in
                            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                Text(verbatim: word.spanish)
                                    .font(Theme.Font.tile)
                                    .lineLimit(1)
                                if !word.translation.isEmpty {
                                    Text(verbatim: word.translation)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Theme.Spacing.sm + 2)
                            .background(Color.white.opacity(0.42), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(inset)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet))
        }
    }

    private func toolLink(_ title: LocalizedStringKey, destination: Router.Destination, icon: String, tint: Color, id: String, badge: Int = 0) -> some View {
        NavigationLink(value: destination) {
            GlassSurface(cornerRadius: Theme.Radius.card) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack {
                        IconTile(systemImage: icon, tint: tint, size: 36)
                        Spacer(minLength: 0)
                        if badge > 0 {
                            Chip(text: "\(badge)", tint: tint)
                                .accessibilityHidden(true)
                        }
                    }
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityValue(badge > 0 ? Text(verbatim: "\(badge)") : Text(verbatim: ""))
        .accessibilityIdentifier(id)
    }

    /// One saved word, big, on its own colour: the same word all day. Tap to open it.
    private func wordOfTheDayCard(_ word: HubSummary.Highlight) -> some View {
        CutoutCard(tint: Theme.tint(for: word.key)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Label("Word of the day", systemImage: "sun.max.fill")
                        .font(.footnote.weight(.bold))
                        .opacity(0.7)
                    Spacer(minLength: Theme.Spacing.sm)
                    forwardArrow
                }
                Text(verbatim: word.spanish)
                    .font(Theme.Font.display)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                if !word.translation.isEmpty {
                    Text(verbatim: word.translation)
                        .font(.title3.weight(.medium))
                        .opacity(0.75)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md + 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
    }
}
