import SwiftUI

/// The four detail sections, addressable by id for the jump bar.
enum WordSection: String, CaseIterable, Identifiable {
    case examples, meaning, forms, similar

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .examples: return "Examples"
        case .meaning: return "Meaning"
        case .forms: return "Forms"
        case .similar: return "Similar"
        }
    }
}

/// Renders the four required sections (examples, meaning & usage, forms,
/// similar words) for a `WordContent`. Shared by the Add-word preview sheet
/// and the word detail screen. `Accessory` is an optional trailing view next
/// to the headword — the word detail screen uses it for the pronunciation
/// button; the preview sheet (before the word is even saved, so there's
/// nothing to pronounce yet) uses the plain `init(content:)` below instead.
struct WordContentView<Accessory: View>: View {
    let content: WordContent
    @ViewBuilder var accessory: () -> Accessory
    @State private var revealedExamples: Set<Int> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many times the headword was tapped seven times in a row (see `WordWave`).
    @State private var waves = 0
    @State private var waving = false
    @State private var speaker = SentenceSpeaker()
    @State private var knownKeys: Set<String> = KnownWordKeys.cached.keys
    /// The word tapped inside an example sentence (asks: open it, or add it).
    @State private var lookup: String?
    @State private var addFlow: AddWordFlow?
    @AppStorage("speechSlow") private var slowSpeech = false
    @Environment(AppEnvironment.self) private var environment
    var tints = WordTintSettings()

    var body: some View {
        sections
            .task {
                let keys = KnownWordKeys.current(environment.repository)
                if keys != knownKeys { knownKeys = keys }
            }
            .confirmationDialog(
                Text(verbatim: lookup ?? ""),
                isPresented: Binding(get: { lookup != nil }, set: { if !$0 { lookup = nil } }),
                titleVisibility: .visible,
                presenting: lookup
            ) { token in
                if let existing = environment.repository.find(key: WordKey.identity(token)) {
                    Button("Open \"\(existing.spanish)\"") { environment.router.openWord(existing.id) }
                } else {
                    Button("Add \"\(token)\" to Library") {
                        addFlow = AddWordFlow(inputWord: WordKey.identity(token), mode: .new, environment: environment)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { token in
                if let existing = environment.repository.find(key: WordKey.identity(token)), !existing.translation.isEmpty {
                    Text(verbatim: existing.translation)
                } else {
                    Text("Not in your Library yet")
                }
            }
            .sheet(item: $addFlow) { flow in
                WordPreviewSheet(flow: flow) { saved in
                    knownKeys.insert(WordKey.search(saved.spanish))
                    environment.router.openWord(saved.id)
                }
            }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            hero

            SectionCard(title: "Example Paragraphs", systemImage: "text.quote") {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(Array(content.examples.enumerated()), id: \.offset) { index, example in
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            HStack {
                                Chip(text: example.context)
                                Spacer()
                                Button { slowSpeech.toggle() } label: {
                                    Image(systemName: slowSpeech ? "tortoise.fill" : "tortoise")
                                        .font(.body)
                                        .foregroundStyle(slowSpeech ? Theme.accentDeep : Theme.inkSecondary)
                                        .frame(width: 44, height: 32)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(slowSpeech ? "Normal Speed" : "Slow Speed")
                                .accessibilityIdentifier("slowSpeechButton")
                                Button { speaker.toggle(example.spanish, slow: slowSpeech) } label: {
                                    Image(systemName: speaker.speaking == example.spanish ? "stop.circle.fill" : "speaker.wave.2.fill")
                                        .font(.body)
                                        .foregroundStyle(Theme.accentDeep)
                                        .frame(width: 44, height: 32)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(speaker.speaking == example.spanish ? "Stop" : "Listen")
                                .accessibilityIdentifier("speakExampleButton")
                            }
                            SpokenSentenceView(
                                sentence: example.spanish,
                                spokenRange: speaker.speaking == example.spanish ? speaker.spokenRange : nil,
                                knownKeys: knownKeys,
                                onTapWord: { lookup = $0 }
                            )
                            if revealedExamples.contains(index) {
                                Text(example.english)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.inkSecondary)
                                    .transition(.opacity)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggleExample(index) }
                        .accessibilityAddTraits(.isButton)
                        if index < content.examples.count - 1 { Divider() }
                    }
                }
            }
            .id(WordSection.examples)
            .onDisappear { speaker.stop() }

            SectionCard(title: "Meaning & Usage", systemImage: "text.book.closed") {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(content.meaning.explanation)
                        .foregroundStyle(Theme.ink)
                    Chip(text: content.usage.register)
                    Text(content.usage.explanation)
                        .foregroundStyle(Theme.ink)
                    if let nuance = content.usage.nuance {
                        Text(nuance)
                            .font(.subheadline)
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }
                .textSelection(.enabled)
            }
            .id(WordSection.meaning)

            SectionCard(title: "Word Forms", systemImage: "textformat") {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Text(content.forms.partOfSpeech.capitalized)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.inkSecondary)
                    ForEach(Array(content.forms.groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(group.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            FlowChips(items: group.items.map(formLabel))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .id(WordSection.forms)

            SectionCard(title: "Similar Words", systemImage: "arrow.triangle.branch") {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(Array(content.similarWords.enumerated()), id: \.offset) { _, similar in
                        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                            Text(similar.word)
                                .font(Theme.Font.rowTitle)
                                .foregroundStyle(Theme.ink)
                            Text(similar.difference)
                                .font(.subheadline)
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                }
            }
            .id(WordSection.similar)
        }
    }

    /// The headword on a muted cutout: part of speech, the word itself (with the optional
    /// pronunciation accessory) and its translations as flat chips.
    private var hero: some View {
        let paper = Color.white.opacity(0.45)
        return CutoutCard(tint: tints.color(key: WordKey.identity(content.word), partOfSpeech: content.forms.partOfSpeech)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if !content.forms.partOfSpeech.isEmpty {
                    Chip(text: content.forms.partOfSpeech, tint: paper)
                }
                HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                    headword
                    Spacer(minLength: Theme.Spacing.sm)
                    accessory()
                }
                if !content.meaning.translations.isEmpty {
                    FlowLayout {
                        ForEach(Array(content.meaning.translations.enumerated()), id: \.offset) { _, translation in
                            Chip(text: translation, tint: paper)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(Theme.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The word itself. Seven quick taps make it hop (letter by letter when it is short): see `WordWave`.
    @ViewBuilder
    private var headword: some View {
        let word = content.word
        let letterByLetter = EasterEggs.enabled && !reduceMotion && word.count <= EasterEggs.maxDancingLetters
        Text(word)
            .font(Theme.Font.display)
            .minimumScaleFactor(0.6)
            .lineLimit(2)
            .opacity(waving && letterByLetter ? 0 : 1)
            .overlay(alignment: .leading) {
                if letterByLetter {
                    WordWave(word: word, trigger: waves)
                        .opacity(waving ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .modifier(WordHop(trigger: waves, active: EasterEggs.enabled && !reduceMotion && !letterByLetter))
            .onTapGesture(count: 7) {
                guard EasterEggs.enabled else { return }
                waves += 1
                waving = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    waving = false
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: waves)
    }

    private func toggleExample(_ index: Int) {
        Motion.animate(Motion.quick) {
            if revealedExamples.contains(index) {
                revealedExamples.remove(index)
            } else {
                revealedExamples.insert(index)
            }
        }
    }

    private func formLabel(_ item: WordContent.Forms.FormGroup.FormItem) -> String {
        guard let note = item.note, !note.isEmpty else { return item.form }
        return "\(item.form) (\(note))"
    }
}

extension WordContentView where Accessory == EmptyView {
    /// No trailing accessory next to the headword — used by the Add-word
    /// preview sheet, where the word isn't saved yet so there's nothing to
    /// attach a pronunciation button to.
    init(content: WordContent) {
        self.content = content
        self.accessory = { EmptyView() }
    }
}

/// The folded headwords of the library, kept between word pages: reading every word to build them on each open made the
/// page late. Rebuilt when the number of words changes.
@MainActor
enum KnownWordKeys {
    static var cached: (count: Int, keys: Set<String>) = (-1, [])

    static func current(_ repository: any WordRepository) -> Set<String> {
        let count = repository.wordCount()
        if cached.count == count { return cached.keys }
        let keys = Set(repository.wordSummaries().map { WordKey.search($0.spanish) })
        cached = (count, keys)
        return keys
    }
}

/// Each letter of the headword hops in turn, a wave from left to right. Only drawn after seven taps on the word.
private struct WordWave: View {
    let word: String
    let trigger: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(word.enumerated()), id: \.offset) { index, letter in
                Text(String(letter))
                    .font(Theme.Font.display)
                    .keyframeAnimator(initialValue: 0.0, trigger: trigger) { content, lift in
                        content
                            .offset(y: lift)
                            .rotationEffect(.degrees(lift * (index % 2 == 0 ? 0.5 : -0.5)))
                    } keyframes: { _ in
                        KeyframeTrack {
                            LinearKeyframe(0.0, duration: 0.05 * Double(index) + 0.01)
                            CubicKeyframe(-18.0, duration: 0.16)
                            CubicKeyframe(0.0, duration: 0.26)
                        }
                    }
            }
        }
        .lineLimit(1)
    }
}

/// A word too long for the letter wave hops as one piece instead.
private struct WordHop: ViewModifier {
    let trigger: Int
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, lift in
                view.offset(y: lift)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-14.0, duration: 0.16)
                    CubicKeyframe(0.0, duration: 0.26)
                    CubicKeyframe(-8.0, duration: 0.14)
                    CubicKeyframe(0.0, duration: 0.2)
                }
            }
        } else {
            content
        }
    }
}
