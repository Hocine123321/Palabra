import SwiftUI

/// Rename, merge and delete the library's sections by hand. Words are never deleted: a deleted section just leaves its
/// words unorganized.
struct ManageSectionsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sections: [SectionSummary] = []
    @State private var renaming: SectionSummary?
    @State private var newName = ""
    @State private var deleting: SectionSummary?

    var body: some View {
        List {
            if sections.isEmpty {
                Text("No sections yet.").foregroundStyle(Theme.inkSecondary)
            }
            ForEach(sections) { section in
                HStack {
                    Text(verbatim: section.name)
                    Spacer()
                    Text("\(section.count)").foregroundStyle(Theme.inkSecondary)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { deleting = section }
                    Button("Rename") { newName = section.name; renaming = section }.tint(Theme.accent)
                }
                .contextMenu {
                    Button("Rename") { newName = section.name; renaming = section }
                    Button("Delete", role: .destructive) { deleting = section }
                }
            }
            .themedSection()
            if !sections.isEmpty {
                Section {} footer: {
                    Text("Renaming a section to the name of another one merges them. Deleting a section keeps its words.")
                }
            }
        }
        .glassScreen()
        .navigationTitle("Manage Sections")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .alert("Rename Section", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Section Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { rename() }
        }
        .confirmationDialog("Delete this section?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { section in
            Button("Delete", role: .destructive) {
                environment.repository.moveSection(section.name, to: nil)
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its words are kept, and show under Not organized yet.")
        }
    }

    private func reload() {
        sections = SectionEdits.summaries(environment.repository.wordSummaries())
    }

    private func rename() {
        guard let section = renaming else { return }
        let others = sections.map(\.name).filter { $0 != section.name }
        guard let target = SectionEdits.resolvedName(newName, existing: others), target != section.name else { return }
        environment.repository.moveSection(section.name, to: target)
        reload()
    }
}
