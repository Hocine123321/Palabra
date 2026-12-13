import SwiftUI

/// The persistent bottom glass input capsule for adding a word. While the field is being typed in, a second capsule
/// with the Spanish letters sits right above it (not in the keyboard toolbar: on recent iOS that floats over the field).
struct AddWordBar: View {
    static let characterLimit = 60

    @Binding var text: String
    var isEnabled: Bool
    var onSubmit: () -> Void
    @FocusState private var focused: Bool

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The usual hint, or (on a few days and hours) another one: see `EasterEggs.placeholder`.
    @ViewBuilder
    private var field: some View {
        if EasterEggs.enabled, let hint = EasterEggs.placeholder(now: Date()) {
            TextField(hint, text: $text)
        } else {
            TextField("Add a Spanish word…", text: $text)
        }
    }

    var body: some View {
        let length = Self.trimmed(text).count
        let tooLong = length > Self.characterLimit
        VStack(spacing: 0) {
            if tooLong {
                Text("Use \(Self.characterLimit) characters or fewer.")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.error)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                    .padding(.bottom, Theme.Spacing.xs)
                    .accessibilityIdentifier("wordInputLimit")
            }
            if focused {
                AccentKeyRow { text.append($0) }
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, Theme.Spacing.xs)
                    .glassCapsule()
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.xs)
                    .transition(.opacity)
            }
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "sparkle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentDeep)
                    .accessibilityHidden(true)
                field
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit {
                        if length > 0 && !tooLong { onSubmit() }
                    }
                Button(action: onSubmit) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.accentDeep)
                }
                .disabled(length == 0 || tooLong)
                .accessibilityLabel("Add word")
                .accessibilityIdentifier("addWordButton")
            }
            .glassAccessory()
        }
        .animation(Motion.reduced(Motion.quick), value: focused)
        .opacity(isEnabled ? 1 : 0.4)
        .disabled(!isEnabled)
    }
}
