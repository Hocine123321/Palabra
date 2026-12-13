import SwiftUI

/// One bar per question: how each has gone so far, with the one on screen marked. The whole shape of the exam at a
/// glance, instead of a bar that only says "somewhere in the middle".
struct ExamProgressStrip: View {
    let outcomes: [ExamOutcome?]
    /// The question on screen (0-based); nil once the exam has finished.
    var currentIndex: Int?
    var barHeight: CGFloat = 7

    var body: some View {
        HStack(spacing: Theme.Spacing.xs - 1) {
            ForEach(Array(outcomes.enumerated()), id: \.offset) { index, outcome in
                Capsule(style: .continuous)
                    .fill(fill(outcome))
                    .frame(height: index == currentIndex ? barHeight + 5 : barHeight)
                    .overlay {
                        if index == currentIndex {
                            Capsule(style: .continuous)
                                .strokeBorder(Theme.ink.opacity(0.45), lineWidth: 1.5)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: barHeight + 8)
        .animation(Motion.reduced(Motion.quick), value: outcomes.count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Question \(currentNumber) of \(barCount)"))
        .accessibilityIdentifier("examProgressStrip")
    }

    private var barCount: Int { max(outcomes.count, 1) }

    /// The 1-based number of the marked bar; the last one when the exam has finished.
    private var currentNumber: Int {
        guard !outcomes.isEmpty else { return 1 }
        guard let currentIndex else { return outcomes.count }
        return min(currentIndex + 1, outcomes.count)
    }

    private func fill(_ outcome: ExamOutcome?) -> Color {
        switch outcome {
        case .right: return Theme.success
        case .almost: return Theme.accent
        case .wrong: return Theme.error
        case nil: return Theme.fill
        }
    }
}

/// The last handful of exam scores as small bars on a 0–100 scale, oldest on the left. A quiet trend line, not a chart.
struct ExamScoreTrend: View {
    /// Percentages, oldest first.
    let percents: [Int]
    var barWidth: CGFloat = 12
    var maxHeight: CGFloat = 34

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.xs + 2) {
            ForEach(Array(percents.enumerated()), id: \.offset) { index, percent in
                Capsule(style: .continuous)
                    .fill(tint(percent, last: index == percents.count - 1))
                    .frame(width: barWidth, height: height(percent))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: maxHeight + 4, alignment: .bottom)
        .animation(Motion.reduced(Motion.quick), value: percents.count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Last score: \(percents.last ?? 0) out of 100"))
        .accessibilityIdentifier("examScoreTrend")
    }

    private func height(_ percent: Int) -> CGFloat {
        5 + CGFloat(max(0, min(100, percent))) / 100 * maxHeight
    }

    /// The newest score is the accent; the rest are quieter, and a low one is red.
    private func tint(_ percent: Int, last: Bool) -> Color {
        if last { return Theme.accent }
        return percent < 50 ? Theme.error.opacity(0.55) : Theme.inkSecondary.opacity(0.45)
    }
}
