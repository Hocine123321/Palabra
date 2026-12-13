import SwiftUI

/// Past exams: how the scores are going, every finished exam newest first by month, and the words that keep going wrong.
struct ExamHistoryView: View {
    @Binding var path: [StudyRoute]
    @Environment(AppEnvironment.self) private var environment
    @State private var exams: [ExamResult] = []
    @State private var months: [Month] = []
    @State private var weakWords: [WeakWord] = []
    @State private var confirmDeleteAll = false

    /// One month of exams, for the section headers.
    struct Month: Identifiable {
        /// "2026-11": stable while the list is on screen.
        let id: String
        /// Any exam's date in the month, formatted for the header.
        let start: Date
        let exams: [ExamResult]
    }

    struct WeakWord: Identifiable, Equatable {
        let id: UUID
        let headword: String
        let accuracy: Double
        let attempts: Int
    }

    private var averagePercent: Int {
        guard !exams.isEmpty else { return 0 }
        return Int((exams.reduce(0) { $0 + $1.fraction } / Double(exams.count) * 100).rounded())
    }

    private var bestPercent: Int { Int(((exams.map(\.fraction).max() ?? 0) * 100).rounded()) }

    /// Oldest first, so the bars read left to right.
    private var trend: [Int] {
        Array(exams.prefix(12).reversed().map { Int(($0.fraction * 100).rounded()) })
    }

    var body: some View {
        ZStack {
            ScreenBackdrop(style: .calm)
            if exams.isEmpty {
                ScrollView {
                    EmptyStateView(
                        systemImage: "clock.arrow.circlepath",
                        title: "No exams yet",
                        message: "Finished exams show up here, with the words that keep going wrong."
                    )
                }
            } else {
                List {
                    Section {
                        summaryCard
                            .listRowInsets(EdgeInsets(
                                top: Theme.Spacing.xs, leading: Theme.Spacing.md,
                                bottom: Theme.Spacing.xs, trailing: Theme.Spacing.md
                            ))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    if !weakWords.isEmpty { weakSection }
                    ForEach(months) { month in
                        monthSection(month)
                    }
                }
                .glassScreen()
            }
        }
        .navigationTitle("Past Exams")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !exams.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmDeleteAll = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Delete All Exams")
                        .accessibilityIdentifier("deleteAllExamsButton")
                }
            }
        }
        .confirmationDialog("Delete all exam history?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) {
                environment.exams.deleteAll()
                reload()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { reload() }
    }

    // MARK: - Heading

    private var summaryCard: some View {
        GlassSurface {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Average").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                        Text(verbatim: "\(averagePercent)%")
                            .font(Theme.Font.title.monospacedDigit())
                            .foregroundStyle(Theme.ink)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Best").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                        Text(verbatim: "\(bestPercent)%")
                            .font(Theme.Font.title.monospacedDigit())
                            .foregroundStyle(Theme.accentDeep)
                    }
                }
                ExamScoreTrend(percents: trend)
                if exams.count == 1 {
                    Text("1 exam")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                } else {
                    Text("\(exams.count) exams")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            .padding(Theme.Spacing.md)
        }
        .accessibilityIdentifier("examHistorySummary")
    }

    // MARK: - Words that keep going wrong

    private var weakSection: some View {
        Section {
            ForEach(weakWords) { word in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: word.headword).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer(minLength: 0)
                        Text(verbatim: "\(Int((word.accuracy * 100).rounded()))%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Theme.error)
                    }
                    StudyProgressTrack(fraction: word.accuracy, height: 5)
                    if word.attempts == 1 {
                        Text("1 try")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary)
                    } else {
                        Text("\(word.attempts) tries")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button {
                var config = ExamConfig()
                config.source = .words(weakWords.map(\.id))
                config.questionCount = min(max(weakWords.count, 1), 30)
                path.append(.exam(config))
            } label: {
                Label("Practice These Words", systemImage: "arrow.counterclockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentDeep)
            }
            .accessibilityIdentifier("practiceWeakButton")
        } header: {
            Text("Needs practice")
        }
        .themedSection()
    }

    // MARK: - Exams

    private func monthSection(_ month: Month) -> some View {
        let items = month.exams
        return Section {
            ForEach(items, id: \.id) { exam in
                Button { path.append(.examResult(exam.id)) } label: { row(exam) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("examHistoryRow")
            }
            .onDelete { offsets in
                for index in offsets { environment.exams.delete(id: items[index].id) }
                reload()
            }
        } header: {
            Text(month.start, format: .dateTime.month(.wide).year())
        }
        .themedSection()
    }

    private func row(_ exam: ExamResult) -> some View {
        let percent = Int((exam.fraction * 100).rounded())
        return HStack(spacing: Theme.Spacing.md) {
            Text(verbatim: "\(percent)%")
                .font(Theme.Font.heading.monospacedDigit())
                .foregroundStyle(exam.fraction >= 0.7 ? Theme.success : (exam.fraction >= 0.5 ? Theme.accentDeep : Theme.error))
                .frame(minWidth: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(exam.createdAt, format: .dateTime.day().month().year().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(Theme.ink)
                Text("\(exam.questionCount) questions")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Loading

    private func reload() {
        exams = environment.exams.recent(limit: SwiftDataExamRepository.maxResults)
        months = groupByMonth(exams)
        // Words tested at least twice in the last exams, worst first.
        var names: [UUID: String] = [:]
        for exam in exams.prefix(30) {
            for record in exam.records where record.involvedWordIDs == nil { names[record.wordID] = record.headword }
        }
        let stats = environment.exams.wordStats(lastExams: 30)
        // Words deleted from the library since are left out.
        let existing = Set(environment.repository.wordSummaries().map(\.id))
        weakWords = stats
            .filter { existing.contains($0.key) && $0.value.attempts >= 2 && $0.value.accuracy < 0.7 }
            .compactMap { id, stat in
                names[id].map { WeakWord(id: id, headword: $0, accuracy: stat.accuracy, attempts: stat.attempts) }
            }
            .sorted { $0.accuracy < $1.accuracy }
            .prefix(10)
            .map { $0 }
    }

    /// Newest first in, newest first out, grouped by calendar month.
    private func groupByMonth(_ exams: [ExamResult]) -> [Month] {
        let calendar = Calendar.current
        var order: [String] = []
        var buckets: [String: (start: Date, exams: [ExamResult])] = [:]
        for exam in exams {
            let parts = calendar.dateComponents([.year, .month], from: exam.createdAt)
            let key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            if var bucket = buckets[key] {
                bucket.exams.append(exam)
                buckets[key] = bucket
            } else {
                order.append(key)
                buckets[key] = (calendar.date(from: parts) ?? exam.createdAt, [exam])
            }
        }
        return order.compactMap { key in
            guard let bucket = buckets[key] else { return nil }
            return Month(id: key, start: bucket.start, exams: bucket.exams)
        }
    }
}

/// A saved exam.
struct ExamResultView: View {
    let examID: UUID
    @Binding var path: [StudyRoute]
    @Environment(AppEnvironment.self) private var environment
    @State private var exam: ExamResult?
    @State private var benchmark = ExamBenchmark.none
    @State private var loaded = false

    var body: some View {
        ZStack {
            ScreenBackdrop(style: .calm)
            if let exam {
                ExamSummaryView(
                    records: exam.records, config: exam.config ?? ExamConfig(),
                    duration: exam.durationSeconds, benchmark: benchmark, path: $path
                )
            } else if loaded {
                ScrollView {
                    EmptyStateView(systemImage: "questionmark.circle", title: "Exam not found", message: "It may have been deleted.")
                }
            }
        }
        .navigationTitle("Exam")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let saved = environment.exams.result(id: examID)
            exam = saved
            loaded = true
            // A saved exam is compared with the ones that came before it, not with newer ones.
            guard let saved else { return }
            let all = environment.exams.recent(limit: SwiftDataExamRepository.maxResults)
            let older = all.firstIndex(where: { $0.id == saved.id }).map { Array(all.dropFirst($0 + 1)) } ?? []
            benchmark = ExamBenchmark.make(percents: older.map { Int(($0.fraction * 100).rounded()) })
        }
    }
}
