import SwiftUI

/// Chooses what an exam covers: which words, how many questions, which skills, and whether AI helps. The plan card at
/// the top says what those choices add up to — questions, words, roughly how long — so the exam holds no surprises.
struct ExamSetupView: View {
    @Binding var path: [StudyRoute]
    @Environment(AppEnvironment.self) private var environment
    @State private var config = ExamConfig()
    @State private var words: [ExamWord] = []
    @State private var loaded = false

    private struct Count {
        let name: String
        let count: Int
    }

    private var sections: [Count] {
        Dictionary(grouping: words.compactMap(\.category), by: { $0 })
            .map { Count(name: $0.key, count: $0.value.count) }
            .sorted { $0.name < $1.name }
    }

    private var tags: [Count] {
        var counts: [String: Int] = [:]
        for word in words { for tag in Set(word.tags.map { $0.lowercased() }) { counts[tag, default: 0] += 1 } }
        return counts.map { Count(name: $0.key, count: $0.value) }.sorted { $0.name < $1.name }
    }

    private var needReviewCount: Int { words.filter(\.needsReview).count }
    private var plan: ExamPlan { ExamPlan(config: config, words: words) }
    private var canStart: Bool { plan.canStart }
    private var aiAvailable: Bool { environment.hasAPIKey && environment.selectedModel != nil }
    private var speechAvailable: Bool { environment.speech.isAvailable }

    /// A section or tag the person picked, shown as a chip that can be cleared.
    private var chosenSectionOrTag: String? {
        switch config.source {
        case .section(let name): return name
        case .tag(let tag): return "#\(tag)"
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            ScreenBackdrop(style: .rich)
            if loaded && words.isEmpty {
                ScrollView {
                    EmptyStateView(
                        systemImage: "text.book.closed",
                        title: "No words to test yet",
                        message: "Add words to your library, then come back for an exam."
                    )
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        planCard
                        wordsCard
                        countCard
                        skillsCard
                        aiCard
                        startButton
                        historyButton
                    }
                    .padding(Theme.Spacing.md)
                }
            }
        }
        .navigationTitle("Exam")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            words = environment.examWords()
            loaded = true
            // A section or tag that no longer exists falls back to every word.
            if case .section(let name) = config.source, !sections.contains(where: { $0.name == name }) { config.source = .all }
            if case .tag(let tag) = config.source, !tags.contains(where: { $0.name == tag }) { config.source = .all }
            if !aiAvailable { config.useAI = false }
        }
    }

    // MARK: - The plan

    private var planCard: some View {
        CutoutCard(tint: Theme.tileTints[3]) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(alignment: .bottom, spacing: Theme.Spacing.lg) {
                    planStat(plan.questionCount, caption: "questions")
                    planStat(plan.estimatedMinutes, caption: "minutes")
                    planStat(plan.wordsAsked, caption: "words")
                    Spacer(minLength: 0)
                }
                .opacity(canStart ? 1 : 0.55)
                Text(config.useAI
                     ? LocalizedStringKey("Fresh sentences and checked answers from your AI model.")
                     : LocalizedStringKey("Made from your own words. No connection needed."))
                    .font(.footnote)
                    .opacity(0.7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Spacing.md + 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .accessibilityIdentifier("examPlanCard")
    }

    /// One number with its word under it, never wrapping, so a long count cannot push the card around.
    private func planStat(_ value: Int, caption: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(value)")
                .font(Theme.Font.title.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption).font(.caption.weight(.semibold)).opacity(0.65)
        }
    }

    // MARK: - Cards

    private func card<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            content()
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private var wordsCard: some View {
        card("Words") {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                FlowLayout(spacing: Theme.Spacing.sm) {
                    sourceChip(.all, title: "All words", count: plan.poolCount)
                    sourceChip(.weakest, title: "Weakest first", count: ExamPlan.poolCount(.weakest, words: words))
                    sourceChip(.recent, title: "Recently added", count: ExamPlan.poolCount(.recent, words: words))
                    if needReviewCount > 0 {
                        sourceChip(.needReview, title: "Need Review", count: needReviewCount)
                    }
                    if let chosenSectionOrTag { chosenChip(chosenSectionOrTag) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !sections.isEmpty || !tags.isEmpty { sectionMenu }
                if plan.isThinPool {
                    Text("With fewer than 4 words some question types are skipped.")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                } else {
                    Text("\(plan.poolCount) words in this exam's pool")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
        }
    }

    /// A source you can pick in one tap, with how many words it holds.
    private func sourceChip(_ source: ExamSource, title: LocalizedStringKey, count: Int) -> some View {
        let selected = config.source == source
        return Button {
            config.source = source
        } label: {
            HStack(spacing: Theme.Spacing.xs + 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(verbatim: "\(count)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .opacity(0.65)
            }
            .foregroundStyle(selected ? Theme.onTint : Theme.ink)
            .padding(.horizontal, Theme.Spacing.sm + 4)
            .padding(.vertical, 8)
            .background(selected ? Theme.accent : Theme.fill.opacity(0.8), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The section or tag in use, with a tap to go back to every word.
    private func chosenChip(_ text: String) -> some View {
        Button { config.source = .all } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text(verbatim: text).font(.subheadline.weight(.semibold)).lineLimit(1)
                Image(systemName: "xmark.circle.fill").font(.caption)
            }
            .foregroundStyle(Theme.onTint)
            .padding(.horizontal, Theme.Spacing.sm + 4)
            .padding(.vertical, 8)
            .background(Theme.accent, in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Clear"))
        .accessibilityIdentifier("examSourceClear")
    }

    private var sectionMenu: some View {
        Menu {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                Button { config.source = .section(section.name) } label: {
                    Text(verbatim: "\(section.name) (\(section.count))")
                }
            }
            if !sections.isEmpty, !tags.isEmpty { Divider() }
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                Button { config.source = .tag(tag.name) } label: {
                    Text(verbatim: "#\(tag.name) (\(tag.count))")
                }
            }
        } label: {
            Label("A Section or a Tag", systemImage: "square.grid.2x2")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accentDeep)
        }
        .accessibilityIdentifier("examSourcePicker")
    }

    private var countCard: some View {
        card("Questions") {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Picker("Questions", selection: $config.questionCount) {
                    ForEach(ExamConfig.questionCounts, id: \.self) { count in
                        Text(verbatim: "\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("examCountPicker")
                if canStart {
                    Text("About \(plan.estimatedMinutes) min")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                    if plan.questionCount < config.questionCount {
                        Text("There aren't enough words for that many questions.")
                            .font(.caption)
                            .foregroundStyle(Theme.accentDeep)
                    }
                }
            }
        }
    }

    private var skillsCard: some View {
        card("Skills") {
            VStack(spacing: Theme.Spacing.sm) {
                ForEach(ExamSkill.allCases) { skill in skillRow(skill) }
            }
        }
    }

    private func skillRow(_ skill: ExamSkill) -> some View {
        let unavailable = (skill == .speaking && !speechAvailable) || (skill.needsAI && !config.useAI)
        let on = config.skills.contains(skill) && !unavailable
        return Button {
            if config.skills.contains(skill) { config.skills.remove(skill) } else { config.skills.insert(skill) }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                IconTile(systemImage: skill.systemImage, tint: on ? Theme.accent : Theme.fill, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(skill.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(LocalizedStringKey(skill.detail)).font(.caption).foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.leading)
                    if unavailable {
                        Text(skill == .speaking ? LocalizedStringKey("Not available on this device.") : LocalizedStringKey("Turn on AI to use this."))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accentDeep)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.accent : Theme.inkSecondary)
            }
            .contentShape(Rectangle())
            .opacity(unavailable ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .disabled(unavailable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("examSkill-\(skill.rawValue)")
    }

    private var aiCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Toggle(isOn: $config.useAI) {
                Label("Use AI", systemImage: "sparkles").font(.subheadline.weight(.semibold))
            }
            .tint(Theme.accent)
            .disabled(!aiAvailable)
            .accessibilityIdentifier("examAIToggle")
            Text(aiAvailable
                 ? LocalizedStringKey("Fresh example sentences, written answers checked for you, and tips on your mistakes at the end. Uses your AI key. Everything else works without it.")
                 : LocalizedStringKey("Add an AI key in Settings to turn this on. The exam works fully without it."))
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    // MARK: - Starting

    private var startButton: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Button { path.append(.exam(config)) } label: {
                Label("Start Exam", systemImage: "play.fill")
            }
            .buttonStyle(.primary)
            .disabled(!canStart)
            .accessibilityIdentifier("startExamButton")
            if !canStart, !words.isEmpty {
                Text(plan.poolCount == 0
                     ? LocalizedStringKey("This choice has no words yet.")
                     : LocalizedStringKey("Pick at least one skill."))
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
    }

    private var historyButton: some View {
        Button { path.append(.examHistory) } label: {
            Label("Past Exams", systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassAction)
        .accessibilityIdentifier("examHistoryButton")
    }
}
