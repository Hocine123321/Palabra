import Foundation

enum LessonAuthorError: Error, Equatable {
    case ai(AIError)
    /// The answer was not a lesson even after one retry.
    case malformed(String)
    case nothingRead

    /// Shown to the person (a `LocalizedStringKey` lookup at the call site) for the cases that have no `AIError` message.
    var userMessage: String {
        switch self {
        case .ai(let error): return error.userMessage
        case .malformed: return "The AI's answer wasn't a usable lesson. Try again."
        case .nothingRead: return "Nothing could be read from that photo."
        }
    }
}

struct Transcription: Equatable {
    var text: String
    /// Short notes about text the AI could not read.
    var uncertain: [String]
}

/// A lesson as formatted by the AI, with what the checks found. A draft with problems is still returned (after one retry)
/// so the person can see exactly what is wrong instead of getting nothing.
struct LessonDraft: Equatable {
    var lesson: Lesson
    var report: LessonFaithfulness.Report
    /// Structural problems from `LessonValidator`.
    var problems: [String]

    var isClean: Bool { problems.isEmpty && report.isClean }
}

/// Turns photos and raw text into a lesson. The AI only changes how the text is presented; see `LessonPrompts` for its rules
/// and `LessonFaithfulness` for the check on what comes back.
struct LessonAuthor {
    let ai: AIClient

    func transcribe(photo: AIImage, apiKey: String, model: AIModel, language: String) async -> Result<Transcription, LessonAuthorError> {
        let result = await ai.generateJSON(
            prompt: LessonPrompts.transcribePrompt, image: photo,
            systemInstruction: LessonPrompts.transcribeSystem(language: language),
            schema: nil, apiKey: apiKey, model: model, temperature: 0
        )
        switch result {
        case .failure(let error): return .failure(.ai(error))
        case .success(let text):
            struct Wire: Decodable { var text: String; var uncertain: [String]? }
            guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(CodeFence.extractJSON(text).utf8)) else {
                return .failure(.malformed("the transcription was not JSON"))
            }
            let trimmed = wire.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .failure(.nothingRead) }
            return .success(Transcription(text: trimmed, uncertain: wire.uncertain ?? []))
        }
    }

    /// A lesson is long JSON: the default 8K-token reply cap cuts it off, so these calls ask for more (the client never goes
    /// above what the model can write), and a source that still does not fit is formatted in parts and joined.
    static let outputTokens = 32_768
    /// Parts of a long source are at most this many characters; a part that is still cut off is halved down to `minPartLength`.
    static let partLength = 6_000
    static let minPartLength = 1_200

    func format(rawText: String, bookTitle: String, language: String, instruction: String?, takenLessonIDs: Set<String>, apiKey: String, model: AIModel) async -> Result<LessonDraft, LessonAuthorError> {
        let system = LessonPrompts.formatSystem(bookTitle: bookTitle, language: language)
        let whole = await run(
            prompt: LessonPrompts.formatPrompt(rawText: rawText, instruction: instruction),
            system: system, rawText: rawText, previous: nil, taken: takenLessonIDs, apiKey: apiKey, model: model
        )
        guard Self.partsMayHelp(whole), rawText.count > Self.minPartLength else { return whole }
        return await formatInParts(rawText: rawText, system: system, instruction: instruction, taken: takenLessonIDs, apiKey: apiKey, model: model)
    }

    /// A reply cut off, or one that came back unreadable (a cut-off reply is not always flagged as one), is usually too big for one answer.
    private static func partsMayHelp(_ result: Result<LessonDraft, LessonAuthorError>) -> Bool {
        switch result {
        case .failure(.ai(.truncated)), .failure(.malformed): return true
        default: return false
        }
    }

    /// Formats each part on its own (halving a part the model still cannot finish) and joins the lessons into one.
    private func formatInParts(rawText: String, system: String, instruction: String?, taken: Set<String>, apiKey: String, model: AIModel) async -> Result<LessonDraft, LessonAuthorError> {
        var parts: [String] = LessonChunker.split(rawText, maxLength: Self.partLength)
        var lessons: [Lesson] = []
        var index = 0
        while index < parts.count {
            let part = parts[index]
            let note = "\n\n" + LessonPrompts.partNote(number: index + 1, of: parts.count)
            let result = await run(
                prompt: LessonPrompts.formatPrompt(rawText: part, instruction: instruction) + note,
                system: system, rawText: part, previous: nil, taken: taken, apiKey: apiKey, model: model
            )
            switch result {
            case .success(let draft):
                lessons.append(draft.lesson)
                index += 1
            case .failure where Self.partsMayHelp(result) && part.count > Self.minPartLength:
                let halves = LessonChunker.split(part, maxLength: max(Self.minPartLength, part.count / 2))
                guard halves.count > 1 else { return result }
                parts.replaceSubrange(index...index, with: halves)
            case .failure(let error):
                return .failure(error)
            }
        }
        let merged = LessonIDs.assign(LessonChunker.merge(lessons), previous: nil, takenLessonIDs: taken)
        return .success(LessonDraft(lesson: merged, report: LessonFaithfulness.check(merged, source: rawText), problems: LessonValidator.problems(in: merged)))
    }

    func revise(current: Lesson, rawText: String, instruction: String, bookTitle: String, language: String, apiKey: String, model: AIModel) async -> Result<LessonDraft, LessonAuthorError> {
        let json = (try? LessonCoding.encode(current)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return await run(
            prompt: LessonPrompts.revisePrompt(currentJSON: json, rawText: rawText, instruction: instruction),
            system: LessonPrompts.formatSystem(bookTitle: bookTitle, language: language),
            rawText: rawText, previous: current, taken: [], apiKey: apiKey, model: model
        )
    }

    // MARK: One attempt, plus at most one retry with the concrete problems

    private func run(prompt: String, system: String, rawText: String, previous: Lesson?, taken: Set<String>, apiKey: String, model: AIModel) async -> Result<LessonDraft, LessonAuthorError> {
        var currentPrompt = prompt
        for attempt in 0...1 {
            switch await once(prompt: currentPrompt, system: system, rawText: rawText, previous: previous, taken: taken, apiKey: apiKey, model: model) {
            case .failure(.malformed(let detail)) where attempt == 0:
                currentPrompt = prompt + "\n\n" + LessonPrompts.retryAddendum(problems: ["The answer was not valid lesson JSON (\(detail))."], blockedNumbers: [])
            case .failure(let error):
                return .failure(error)
            case .success(let draft):
                if draft.isClean || attempt == 1 { return .success(draft) }
                currentPrompt = prompt + "\n\n" + LessonPrompts.retryAddendum(problems: draft.problems, blockedNumbers: draft.report.blockedNumbers)
            }
        }
        return .failure(.malformed("no attempt was made")) // unreachable: the loop always returns
    }

    private func once(prompt: String, system: String, rawText: String, previous: Lesson?, taken: Set<String>, apiKey: String, model: AIModel) async -> Result<LessonDraft, LessonAuthorError> {
        let tokens = Self.outputTokens
        let result = await ArtifactOutputBudget.$requestedTokens.withValue(tokens) {
            await ai.generateJSON(prompt: prompt, systemInstruction: system, schema: nil, apiKey: apiKey, model: model, temperature: 0.2)
        }
        switch result {
        case .failure(let error): return .failure(.ai(error))
        case .success(let text):
            guard let wire = try? JSONDecoder().decode(WireLesson.self, from: Data(CodeFence.extractJSON(text).utf8)) else {
                return .failure(.malformed("it could not be read as a lesson"))
            }
            let raw = Lesson(
                id: "", version: 1, title: wire.title, summary: wire.summary, terms: wire.terms ?? [:],
                pages: wire.pages.map { LessonPage(id: "", title: $0.title, dateLabel: $0.dateLabel, blocks: $0.blocks) },
                transcriptionNotes: wire.transcriptionNotes ?? []
            )
            let lesson = LessonIDs.assign(raw, previous: previous, takenLessonIDs: taken)
            return .success(LessonDraft(lesson: lesson, report: LessonFaithfulness.check(lesson, source: rawText), problems: LessonValidator.problems(in: lesson)))
        }
    }

    /// The AI's lesson JSON: the same as a lesson file, without ids (the app assigns them).
    private struct WireLesson: Decodable {
        var title: String
        var summary: String?
        var terms: [String: TermDefinition]?
        var pages: [WirePage]
        var transcriptionNotes: [String]?
    }

    private struct WirePage: Decodable {
        var title: String
        var dateLabel: String?
        var blocks: [Block]
    }
}
