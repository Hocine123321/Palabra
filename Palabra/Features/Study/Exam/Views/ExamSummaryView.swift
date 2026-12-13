import SwiftUI

/// The result of an exam: the score, how it compares with earlier ones, how each skill went, the missed words, and what
/// to do about them. Used right after an exam and when opening a saved one.
struct ExamSummaryView: View {
    let records: [ExamAnswerRecord]
    let config: ExamConfig
    let duration: TimeInterval
    /// A localization key shown at the top (for example, that the AI could not be reached).
    var notice: String?
    /// Ask the AI for a coach's summary as soon as the screen opens (otherwise there is a button).
    var autoCoach = false
    /// Questions taken out of the exam (skipped, or impossible to answer): not part of the score.
    var skipped = 0
    /// How this exam compares with the ones before it (empty for a first exam).
    var benchmark = ExamBenchmark.none
    @Binding var path: [StudyRoute]

    @Environment(AppEnvironment.self) private var environment
    @State private var coach: ExamCoachReport?
    @State private var coachLoading = false
    @State private var coachFailed = false
    @State private var flaggedCount: Int?

    private var percent: Int { ExamScoring.percent(records) }
    private var missed: [ExamAnswerRecord] { records.filter { !$0.isCorrect } }
    private var correctCount: Int { records.filter(\.isCorrect).count }

    /// The words that were missed, once each.
    private var missedWordIDs: [UUID] {
        var seen = Set<UUID>()
        return missed.flatMap(\.words).filter { seen.insert($0).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if let notice { Text(LocalizedStringKey(notice)).font(.footnote).foregroundStyle(Theme.inkSecondary) }
                scoreCard
                skillsCard
                if !missed.isEmpty {
                    coachCard
                    missedCard
                    actions
                }
                if missed.isEmpty {
                    Button { path.removeAll() } label: { Text("Done") }
                        .buttonStyle(.primary)
                        .accessibilityIdentifier("examDoneButton")
                } else {
                    Button { path.removeAll() } label: { Text("Done").frame(maxWidth: .infinity) }
                        .buttonStyle(.glassAction)
                        .accessibilityIdentifier("examDoneButton")
                }
            }
            .padding(Theme.Spacing.md)
        }
        .task {
            if autoCoach, coach == nil, !missed.isEmpty { await loadCoach() }
        }
    }

    // MARK: - Cards

    /// The score as a hero: the ring, the headline, how it compares, and how long it took.
    private var scoreCard: some View {
        CutoutCard(tint: Theme.tileTints[1]) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.md + 2) {
                    StudyProgressRing(
                        fraction: Double(percent) / 100, label: percent,
                        track: Theme.onTint.opacity(0.22), progress: Theme.onTint, ink: Theme.onTint, size: 84
                    )
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(headline).font(Theme.Font.heading)
                            .accessibilityIdentifier("examScoreHeadline")
                        Text("\(correctCount) of \(records.count) right")
                            .font(.subheadline)
                            .opacity(0.75)
                        Text(durationText).font(.caption).opacity(0.7)
                        if skipped == 1 {
                            Text("1 skipped").font(.caption).opacity(0.7)
                        } else if skipped > 1 {
                            Text("\(skipped) skipped").font(.caption).opacity(0.7)
                        }
                    }
                    Spacer(minLength: 0)
                }
                benchmarkLine
            }
            .padding(Theme.Spacing.md + 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .accessibilityIdentifier("examScoreCard")
    }

    /// "Your best score so far", or how far this one moved from the last.
    @ViewBuilder
    private var benchmarkLine: some View {
        if benchmark.isNewBest(percent) {
            Label("Your best score so far", systemImage: "star.fill")
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("examBestLabel")
        } else if let change = benchmark.change(from: percent) {
            if change >= 0 {
                Label("\(abs(change)) points higher than your last exam", systemImage: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("examChangeLabel")
            } else {
                Label("\(abs(change)) points lower than your last exam", systemImage: "arrow.down.right")
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("examChangeLabel")
            }
        } else if benchmark.examCount == 0 {
            Text("This is your first exam.").font(.footnote).opacity(0.7)
        }
    }

    private var headline: LocalizedStringKey {
        switch percent {
        case 90...: return "Excellent!"
        case 70..<90: return "Well done"
        case 50..<70: return "Getting there"
        default: return "Keep practicing"
        }
    }

    private var durationText: String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = duration >= 60 ? [.minute, .second] : [.second]
        return formatter.string(from: max(1, duration)) ?? ""
    }

    @ViewBuilder
    private var skillsCard: some View {
        let skills = ExamScoring.bySkill(records)
        if skills.count > 1 {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("By skill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                ForEach(Array(skills.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: entry.skill.systemImage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.accentDeep)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(LocalizedStringKey(entry.skill.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                Text("\(entry.count) questions").font(.caption).foregroundStyle(Theme.inkSecondary)
                            }
                            Spacer(minLength: 0)
                            Text(verbatim: "\(Int((entry.fraction * 100).rounded()))%")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(entry.fraction >= 0.7 ? Theme.success : (entry.fraction >= 0.5 ? Theme.accentDeep : Theme.error))
                        }
                        StudyProgressTrack(fraction: entry.fraction)
                    }
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
    }

    @ViewBuilder
    private var coachCard: some View {
        if coachLoading || coach != nil || coachFailed || environment.examAI() != nil {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Label("Coach", systemImage: "sparkles").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                if coachLoading {
                    HStack(spacing: Theme.Spacing.sm) {
                        ProgressView()
                        Text("Looking at your mistakes…").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    }
                } else if let coach {
                    if !coach.summary.isEmpty { Text(verbatim: coach.summary).font(.subheadline).foregroundStyle(Theme.ink) }
                    ForEach(Array(coach.tips.enumerated()), id: \.offset) { _, tip in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: tip.word).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                            Text(verbatim: tip.tip).font(.footnote).foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    if !coach.focus.isEmpty {
                        Text(verbatim: coach.focus).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                    }
                } else {
                    if coachFailed {
                        Text("AI couldn't be reached.").font(.footnote).foregroundStyle(Theme.error)
                    }
                    Button { Task { await loadCoach() } } label: {
                        Label("Get tips from AI", systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassAction)
                    .accessibilityIdentifier("examCoachButton")
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(tint: Theme.accentSoft)
            .accessibilityIdentifier("examCoachCard")
        }
    }

    private var missedCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("To review").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            ForEach(missed) { record in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: record.headword).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        if let kind = record.kind {
                            Text(LocalizedStringKey(kind.skill.title)).font(.caption).foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    if !record.given.isEmpty, record.kind != .matchPairs {
                        answerLine(record.given, symbol: "xmark", tint: Theme.error)
                    }
                    if !record.expected.isEmpty, record.kind != .matchPairs {
                        answerLine(record.expected, symbol: "checkmark", tint: Theme.success)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("examMissedRow")
            }
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    /// What was written next to what was right, marked with a small coloured tick or cross.
    private func answerLine(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs + 2) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
            Text(verbatim: text).font(.footnote).foregroundStyle(Theme.inkSecondary)
        }
    }

    private var actions: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Button { practiceMissed() } label: {
                Label("Practice the Missed Words", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("practiceMissedButton")
            if flaggedCount == nil {
                Button { flaggedCount = environment.flagExamMisses(records) } label: {
                    Label("Add Them to Need Review", systemImage: "flag").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassAction)
                .accessibilityIdentifier("flagMissedButton")
            } else {
                Label("Added to Need Review", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentDeep)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("flagMissedButton")
            }
            if let flaggedCount {
                Text("\(flaggedCount) words added to Need Review.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .accessibilityIdentifier("flaggedLabel")
            }
        }
    }

    // MARK: - Actions

    private func practiceMissed() {
        var retry = config
        retry.source = .words(missedWordIDs)
        retry.questionCount = min(max(missedWordIDs.count, 1), 30)
        path.append(.exam(retry))
    }

    private func loadCoach() async {
        guard !coachLoading, let ai = environment.examAI() else {
            coachFailed = environment.examAI() == nil
            return
        }
        coachLoading = true
        coachFailed = false
        let outcome = await ai.coach(records: records, percent: percent)
        coachLoading = false
        switch outcome {
        case .success(let report): coach = report
        case .failure: coachFailed = true
        }
    }
}
