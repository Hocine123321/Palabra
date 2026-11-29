import Foundation

/// Splits a long lesson source into parts the AI can format one at a time, and joins the lessons made from them.
enum LessonChunker {
    /// Parts of at most `maxLength` characters, cut at blank lines first, then at line ends, then between words; a word is only
    /// cut when it alone is longer than `maxLength`. Every part is trimmed and no text is dropped.
    static func split(_ text: String, maxLength: Int) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxLength > 0, trimmed.count > maxLength else { return trimmed.isEmpty ? [] : [trimmed] }
        var parts: [String] = []
        var current = ""
        func flush() {
            let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { parts.append(piece) }
            current = ""
        }
        for unit in units(of: trimmed, maxLength: maxLength) {
            if !current.isEmpty, current.count + unit.separator.count + unit.text.count > maxLength { flush() }
            current += (current.isEmpty ? "" : unit.separator) + unit.text
        }
        flush()
        return parts
    }

    /// One lesson from the lessons of the parts, in order: the first part's title and summary, every page, all the terms
    /// (the first definition of a term wins) and all the notes.
    static func merge(_ lessons: [Lesson]) -> Lesson {
        guard var result = lessons.first else { return Lesson(id: "", title: "", pages: []) }
        for lesson in lessons.dropFirst() {
            result.pages += lesson.pages
            for (key, value) in lesson.terms where result.terms[key] == nil { result.terms[key] = value }
            for note in lesson.transcriptionNotes where !result.transcriptionNotes.contains(note) { result.transcriptionNotes.append(note) }
            if result.summary?.isEmpty ?? true { result.summary = lesson.summary }
        }
        return result
    }

    // MARK: Pieces

    private struct Unit { var text: String; var separator: String }

    /// The text as paragraphs; a paragraph longer than `maxLength` becomes lines, and a line that is too long becomes runs of words.
    private static func units(of text: String, maxLength: Int) -> [Unit] {
        var out: [Unit] = []
        for paragraph in text.components(separatedBy: "\n\n") where !paragraph.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if paragraph.count <= maxLength {
                out.append(Unit(text: paragraph, separator: "\n\n"))
                continue
            }
            for line in paragraph.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if line.count <= maxLength {
                    out.append(Unit(text: line, separator: "\n"))
                } else {
                    out += hardSplit(line, maxLength: maxLength).map { Unit(text: $0, separator: " ") }
                }
            }
        }
        return out
    }

    /// A single run with no line break, cut between words.
    private static func hardSplit(_ line: String, maxLength: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: true) {
            let piece = String(word)
            if !current.isEmpty, current.count + 1 + piece.count > maxLength {
                out.append(current)
                current = ""
            }
            if piece.count > maxLength {
                var rest = Substring(piece)
                while rest.count > maxLength {
                    out.append(String(rest.prefix(maxLength)))
                    rest = rest.dropFirst(maxLength)
                }
                current = String(rest)
            } else {
                current += (current.isEmpty ? "" : " ") + piece
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
