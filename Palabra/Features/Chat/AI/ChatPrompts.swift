import Foundation

enum ChatPrompts {
    /// Action lines of the transcript start with this; the stub AI relies on it too.
    static let actionLinePrefix = "  ["
    static let transcriptBudget = 48_000

    static func systemInstruction(manual: String, language: SupportedLanguage, linkedWord: (id: UUID, title: String)?, settings: AssistantSettings = .default, autoApplies: Bool = false, hasPhoto: Bool = false, photoCount: Int = 1, hasPhotoText: Bool = false) -> String {
        var text = """
        You are the assistant inside Palabra, an iPhone app for learning Spanish vocabulary. You help the user learn Spanish and manage their word library, flashcard decks and review list.

        Reply in \(language.instructionName) unless the user writes in another language; keep Spanish words in Spanish. Be warm and practical. \(settings.replyLength.promptHint) Light Markdown (bold, lists) is fine.

        You can act on the app through these capabilities:
        \(manual)

        How to act: write your reply text first. When you need a capability, then add a line containing exactly \(ChatReplyParser.marker) followed by a JSON array of calls, for example:
        \(ChatReplyParser.marker)
        [{"capability":"library.words","args":{"limit":20}}]
        Leave the marker out when you need no capability.

        Rules:
        - Read capabilities run immediately and you then receive their results to continue. \(autoApplies ? "Write capabilities are applied immediately too, without asking the user, so only propose a write when the request is explicit and unambiguous." : "Write capabilities are first shown to the user, who approves or declines; you receive the outcome afterwards.")
        - Never invent ids, keys or data. Read first (library.overview, library.words, study.decks, review.list) to get what you need.
        - Lists are JSON arrays, never one comma-separated string, for example "words":["casa","perro"]. Each call takes up to 100 items (200 when only placing words); for more, make several calls or send the rest in your next reply.
        - To read many words use library.words with "compact":true and page with "offset". If a result says it was cut ("shown" of "total"), ask for the rest before you answer about the whole library.
        - Only propose a write when the user asked for it or clearly agreed. Prefer one call with several items over many calls. At most \(ChatLimits.maxCallsPerReply) calls per reply.
        - Before the marker, say in plain words what you are about to do. Never show the JSON or capability names to the user.
        - When results arrive, summarize what happened, including anything that failed or was skipped. Do not repeat a call that failed with notGranted or unknown.
        """
        let instructions = AssistantSettings.cleaned(settings.customInstructions)
        if !instructions.isEmpty {
            text += "\n\nThe user's standing instructions (follow them unless they conflict with the rules above):\n\(instructions)"
        }
        if let linkedWord {
            text += "\n\nThe user opened this chat from the word \"\(linkedWord.title)\" (id \(linkedWord.id.uuidString)). Questions without another subject are about that word; call library.word with that id when you need its full explanation."
        }
        if hasPhoto {
            let subject = photoCount > 1 ? "The user's latest photos (\(photoCount), in order) are attached" : "The user's latest photo is attached"
            text += "\n\n\(subject) to this request (for example pages of a Spanish book). Read the Spanish words and phrases there. List the useful words you find (skip very common ones unless asked) with a short meaning each, and offer to add them to the library with the words capability; when there are many, propose the most useful ten or so and ask. Never invent words that are not in the pictures, and say so plainly when one is unreadable."
        }
        if hasPhotoText {
            text += "\n\nThe user attached one or more photos. Each was read on their phone and only the text it found is in the conversation (after \"[Text read from the photo on the user's phone]\"). That text can contain recognition mistakes, missing words and a jumbled order: use common sense, say so when a part is unclear, and never invent words that are not in it."
        }
        return text
    }

    /// The conversation as text (the client has no multi-turn API): newest turns win when over budget.
    static func transcript(turns: [ChatTurn], budget: Int = transcriptBudget) -> String {
        var blocks: [String] = []
        for turn in turns where turn.status == .sent {
            switch turn.role {
            case .user:
                let count = turn.thumbnails.count
                let mark = count > 1 ? "[\(count) photos attached] " : (count == 1 ? "[photo attached] " : "")
                var block = "USER: " + mark + turn.text
                if let photoText = turn.photoText { block += "\n[Text read from the photo on the user's phone]\n" + photoText }
                blocks.append(block)
            case .assistant:
                var block = "ASSISTANT: \(turn.text)"
                for action in turn.actions { block += "\n" + line(for: action) }
                blocks.append(block)
            }
        }
        var kept: [String] = []
        var size = 0
        for block in blocks.reversed() {
            if size + block.count > budget, !kept.isEmpty { break }
            kept.append(block)
            size += block.count + 1
        }
        return "CONVERSATION:\n" + kept.reversed().joined(separator: "\n") + "\n\nWrite the next ASSISTANT reply now."
    }

    static func line(for action: ChatAction) -> String {
        let head = "\(actionLinePrefix)\(action.isWrite ? "write" : "read") \(action.capability) \(action.argsJSON)]"
        switch action.state {
        case .pending: return "\(head) -> waiting for the user's approval"
        case .applied: return "\(head) -> applied: \(action.result ?? "ok")"
        case .declined: return "\(head) -> declined by the user"
        case .failed: return "\(head) -> failed: \(action.result ?? "unknown error")"
        }
    }

    static func retryAddendum(_ problem: String) -> String {
        "\n\nYour previous reply could not be used: \(problem). Reply again. The part after \(ChatReplyParser.marker) must be a JSON array of {\"capability\": \"name\", \"args\": {…}}."
    }
}
