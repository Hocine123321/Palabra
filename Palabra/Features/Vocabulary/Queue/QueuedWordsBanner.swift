import SwiftUI

/// Shown above the library content whenever `AppEnvironment.wordQueue` has
/// items: words waiting for `WordQueueProcessor` to generate and save them. A
/// failed row shows why and offers Retry; any row can be removed.
struct QueuedWordsBanner: View {
    let items: [WordQueueItem]
    var isOnline: Bool = true
    var onRetry: (UUID) -> Void
    var onRemove: (UUID) -> Void
    @State private var detailsOverride: Bool? = nil
    @State private var removal: Removal?

    private struct Removal {
        let id: UUID
        let word: String
    }

    var body: some View {
        let failedCount = items.filter { $0.status == .failed }.count
        let isExpanded = detailsOverride ?? (items.count == 1)
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Button {
                Motion.animate(Motion.quick) { detailsOverride = !isExpanded }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: failedCount > 0 ? "exclamationmark.circle" : (isOnline ? "hourglass" : "wifi.slash"))
                        .foregroundStyle(failedCount > 0 ? Theme.error : Theme.accentDeep)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        if items.count == 1 {
                            Text("1 word queued")
                        } else {
                            Text("\(items.count) words queued")
                        }
                        if failedCount > 0 {
                            Text("\(failedCount) to check")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.error)
                        } else if !isOnline {
                            Text("Waiting for connection…")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkSecondary)
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityIdentifier("wordQueueToggle")

            if isExpanded {
                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(items, id: \.id) { item in
                        Divider()
                        row(for: item)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.sm)
        .confirmationDialog(
            "Remove this request?",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible,
            presenting: removal
        ) { request in
            Button("Remove from Queue", role: .destructive) { onRemove(request.id) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("Palabra will stop trying to add \(request.word).")
        }
    }

    @ViewBuilder
    private func row(for item: WordQueueItem) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.inputWord)
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                statusText(for: item)
                    .font(.caption)
                    .foregroundStyle(item.status == .failed ? Theme.error : Theme.inkSecondary)
            }
            Spacer(minLength: Theme.Spacing.sm)
            if item.status == .failed {
                Button("Retry") { onRetry(item.id) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
            Button {
                removal = Removal(id: item.id, word: item.inputWord)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(item.inputWord) from queue")
        }
    }

    /// `.failed`'s message is a runtime `AIError.userMessage` `String`, not a literal,
    /// so — like `ErrorBanner` elsewhere — it's intentionally left unlocalized; see the
    /// note above the AIError entries in Localizable.strings.
    @ViewBuilder
    private func statusText(for item: WordQueueItem) -> some View {
        switch item.status {
        case .pending:
            if !isOnline {
                Text("Waiting for connection…")
            } else if item.attempts > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Retrying shortly…")
                    if let message = item.lastErrorMessage { Text(LocalizedStringKey(message)) }
                }
            } else {
                Text("In line…")
            }
        case .processing: Text("Generating…")
        case .failed: Text(item.lastErrorMessage ?? "Couldn't generate this word.")
        }
    }
}
