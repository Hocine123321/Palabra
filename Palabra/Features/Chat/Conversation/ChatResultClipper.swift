import Foundation

/// Fits what a capability returned into the room a stored result has. A list is cut at an item (never in the middle of
/// one) and says how many of how many it holds, so the assistant knows to ask for the rest instead of working from a broken tail.
enum ChatResultClipper {
    static func clip(_ value: JSONValue, limit: Int = ChatLimits.maxResultLength) -> String {
        let full = value.jsonString
        guard full.count > limit else { return full }
        guard case .array(let items) = value else {
            return String(full.prefix(max(0, limit - 40))) + "…[cut: the result was too long]"
        }
        var low = 0
        var high = items.count
        while low < high {
            let middle = (low + high + 1) / 2
            if render(items, shown: middle).count <= limit { low = middle } else { high = middle - 1 }
        }
        return render(items, shown: low)
    }

    private static func render(_ items: [JSONValue], shown: Int) -> String {
        let list = JSONValue.array(Array(items.prefix(shown))).jsonString
        return "{\"items\":\(list),\"shown\":\(shown),\"total\":\(items.count),\"note\":\"Only the first \(shown) of \(items.count) fit. Ask again for the rest (a later offset, or a narrower filter) before drawing conclusions about the whole.\"}"
    }
}
