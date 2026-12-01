import Foundation

/// What a library section is, for the Manage Sections screen.
struct SectionSummary: Equatable, Identifiable {
    var name: String
    var count: Int
    var id: String { name }
}

/// The person's own changes to sections and tags (no AI). Pure helpers plus a repository extension.
enum SectionEdits {
    /// Sections with their word counts, A to Z.
    static func summaries(_ words: [WordSummary]) -> [SectionSummary] {
        var counts: [String: Int] = [:]
        for word in words { if let category = word.category, !category.isEmpty { counts[category, default: 0] += 1 } }
        return counts.map { SectionSummary(name: $0.key, count: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name a rename ends up with: cleaned, and an existing section of the same name (any case, accent or plural)
    /// takes the words in (a merge). Nil when the new name is empty.
    static func resolvedName(_ typed: String, existing: [String]) -> String? {
        let cleaned = LibraryTaxonomy.cleanName(typed)
        guard !cleaned.isEmpty else { return nil }
        return LibraryTaxonomy.canonicalCategory(cleaned, known: existing)
    }

    /// Tags typed in one field: separated by commas, spaces around them ignored, "#" allowed.
    static func parseTags(_ text: String) -> [String] {
        LibraryTaxonomy.cleanTags(text.split(whereSeparator: { $0 == "," || $0 == "،" || $0 == "\n" }).map(String.init))
    }

    static func tagsText(_ tags: [String]) -> String { tags.joined(separator: ", ") }
}

extension WordRepository {
    /// Moves every word of section `from` into `to`, or out of any section when `to` is nil. Tags stay.
    func moveSection(_ from: String, to: String?) {
        let affected = allWords().filter { $0.category == from }
        if let to {
            updatePlacements(Dictionary(uniqueKeysWithValues: affected.map { ($0.id, WordPlacement(category: to, tags: $0.tags)) }))
        } else {
            for word in affected { updatePlacement(id: word.id, category: nil, tags: word.tags) }
        }
    }
}

/// Which sections are folded, remembered between launches (one string in UserDefaults through `@AppStorage`).
enum CollapsedSections {
    static let key = "collapsedSections"

    static func decode(_ raw: String) -> Set<String> {
        guard let data = raw.data(using: .utf8), let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(names)
    }

    static func encode(_ names: Set<String>) -> String {
        (try? JSONEncoder().encode(names.sorted())).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func toggled(_ name: String, in raw: String) -> String {
        var names = decode(raw)
        if names.contains(name) { names.remove(name) } else { names.insert(name) }
        return encode(names)
    }
}
