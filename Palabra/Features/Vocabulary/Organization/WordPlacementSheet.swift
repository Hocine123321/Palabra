import SwiftUI

/// Moves one word to a section and edits its tags by hand.
struct WordPlacementSheet: View {
    let wordID: UUID
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [String] = []
    @State private var choice = ""
    @State private var newName = ""
    @State private var tagsText = ""
    @State private var title = ""
    @State private var loaded = false

    private static let none = ""
    private static let new = "\u{0}new"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Section", selection: $choice) {
                        Text("None").tag(Self.none)
                        ForEach(sections, id: \.self) { Text(verbatim: $0).tag($0) }
                        Text("New Section").tag(Self.new)
                    }
                    if choice == Self.new {
                        TextField("Section Name", text: $newName)
                            .accessibilityIdentifier("placementNewSection")
                    }
                } header: {
                    Text(verbatim: title)
                }
                .themedSection()
                Section {
                    TextField("tag, another tag", text: $tagsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("placementTags")
                } header: {
                    Text("Tags")
                } footer: {
                    Text("Separate tags with commas.")
                }
                .themedSection()
            }
            .glassScreen()
            .navigationTitle("Section & Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(choice == Self.new && SectionEdits.resolvedName(newName, existing: sections) == nil)
                        .accessibilityIdentifier("placementSave")
                }
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true
            sections = SectionEdits.summaries(environment.repository.wordSummaries()).map(\.name)
            if let word = environment.repository.word(id: wordID) {
                title = word.spanish
                choice = word.category.flatMap { sections.contains($0) ? $0 : nil } ?? Self.none
                tagsText = SectionEdits.tagsText(word.tags)
            }
        }
    }

    private func save() {
        let category: String? = choice == Self.none ? nil : (choice == Self.new ? SectionEdits.resolvedName(newName, existing: sections) : choice)
        environment.repository.updatePlacement(id: wordID, category: category, tags: SectionEdits.parseTags(tagsText))
        dismiss()
    }
}
