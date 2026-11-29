import Foundation

/// Reads the list arguments of capabilities the way models actually write them. A model asked for `{"words": ["a", "b"]}`
/// also sends `{"words": "a, b"}`, `{"word": "a"}`, `{"words": "[\"a\",\"b\"]"}` (a JSON string), `{"words": {"words": [...]}}`
/// or a list of `{"word": "a"}` objects; all of them mean the same thing and none should end in "bad arguments".
enum CapabilityArguments {
    /// The list under the first of `names` that is present (empty when none is), as a flat array of values.
    static func list(_ object: [String: JSONValue], names: [String]) -> [JSONValue] {
        for name in names {
            if let value = object[name], value != .null { return flatten(value) }
        }
        return []
    }

    /// The words of a `words.add` list: strings, or objects holding one of `word`, `spanish`, `text`, `term`, `key`.
    /// `nil` when an item is neither.
    static func words(_ items: [JSONValue]) -> [String]? {
        var out: [String] = []
        for item in items {
            switch item {
            case .string(let text): out.append(text)
            case .object(let entry):
                guard let text = ["word", "spanish", "text", "term", "key", "palabra"].lazy.compactMap({ entry[$0]?.stringValue }).first else { return nil }
                out.append(text)
            default: return nil
            }
        }
        return out
    }

    /// A reference to a saved word: `id` (also `wordId`, `word_id`) and/or `key` (also `word`, `spanish`).
    static func reference(_ entry: [String: JSONValue]) -> (id: String?, key: String?) {
        let id = ["id", "wordId", "word_id", "uuid"].lazy.compactMap { entry[$0]?.stringValue }.first
        let key = ["key", "word", "spanish"].lazy.compactMap { entry[$0]?.stringValue }.first
        return (id, key)
    }

    /// The two sides of a flashcard: `front`/`back`, or the pairs models like to use instead.
    static func cardSides(_ entry: [String: JSONValue]) -> (front: String, back: String)? {
        let pairs = [("front", "back"), ("question", "answer"), ("term", "definition"), ("spanish", "translation"), ("q", "a"), ("word", "meaning")]
        for (frontKey, backKey) in pairs {
            if let front = entry[frontKey]?.stringValue, let back = entry[backKey]?.stringValue { return (front, back) }
        }
        return nil
    }

    // MARK: Shapes

    private static let wrapperKeys = ["words", "items", "cards", "list", "entries"]

    private static func flatten(_ value: JSONValue) -> [JSONValue] {
        switch value {
        case .array(let items):
            return items
        case .string(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("[") || text.hasPrefix("{"), let data = text.data(using: .utf8), let parsed = try? JSONDecoder().decode(JSONValue.self, from: data) {
                return flatten(parsed)
            }
            let separators = CharacterSet(charactersIn: "\n,;،؛")
            return text.components(separatedBy: separators)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { JSONValue.string($0) }
        case .object(let entry):
            for key in wrapperKeys {
                if let inner = entry[key], inner != .null { return flatten(inner) }
            }
            return [.object(entry)]
        default:
            return []
        }
    }
}
