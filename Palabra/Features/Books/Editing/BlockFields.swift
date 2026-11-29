import Foundation

/// One editable string of a block (or of the page header), so the page can be edited where it is drawn.
/// `slot` is the name the reader has always used for the string's recall targets: keep it stable.
enum BlockField: Hashable {
    case heading, paragraph
    case keyLabel, keyText
    case quoteText, quoteSource
    case title, corner, caption
    case item(Int)
    case eventDate(Int), eventTitle(Int), eventDetail(Int)
    case statValue(Int), statUnit(Int), statLabel(Int), statNote(Int)
    case column(Int), rowLabel(Int)
    case cell(row: Int, col: Int, line: Int)
    case stageLabel(Int), stageNode(stage: Int, node: Int)
    case stepTitle(Int), stepDetail(Int)
    case term(Int), definition(Int)
    /// The page header (not part of any block).
    case lessonTitle, pageTitle, dateLabel

    var slot: String {
        switch self {
        case .heading: "h"
        case .paragraph: "p"
        case .keyLabel: "l"
        case .keyText: "k"
        case .quoteText: "q"
        case .quoteSource: "s"
        case .title: "t"
        case .corner: "co"
        case .caption: "cap"
        case .item(let i): "i\(i)"
        case .eventDate(let i): "e\(i)d"
        case .eventTitle(let i): "e\(i)t"
        case .eventDetail(let i): "e\(i)x"
        case .statValue(let i): "v\(i)"
        case .statUnit(let i): "u\(i)"
        case .statLabel(let i): "l\(i)"
        case .statNote(let i): "n\(i)"
        case .column(let c): "c\(c)"
        case .rowLabel(let r): "r\(r)l"
        case .cell(let r, let c, let line): "r\(r)c\(c)n\(line)"
        case .stageLabel(let s): "s\(s)l"
        case .stageNode(let s, let n): "s\(s)n\(n)"
        case .stepTitle(let i): "s\(i)t"
        case .stepDetail(let i): "s\(i)d"
        case .term(let i): "d\(i)t"
        case .definition(let i): "d\(i)x"
        case .lessonTitle: "lesson"
        case .pageTitle: "page"
        case .dateLabel: "date"
        }
    }

    /// Fields whose text is plain (no bold, no recall targets): the page header.
    var isPlain: Bool {
        switch self {
        case .lessonTitle, .pageTitle, .dateLabel: true
        default: false
        }
    }
}

/// How the person can restyle a block of text (the "Aa" menu).
enum BlockStyle: CaseIterable, Identifiable {
    case body, title, heading, subheading, bulleted, numbered, keyPoint, quote
    var id: Self { self }
}

extension Block {
    /// The field Return and Backspace treat as the block's one paragraph of text.
    var primaryTextField: BlockField? {
        switch self {
        case .heading: .heading
        case .paragraph: .paragraph
        case .keyPoint: .keyText
        case .quote: .quoteText
        default: nil
        }
    }

    /// Every field the page shows for this block, in reading order.
    var fields: [BlockField] {
        switch self {
        case .heading: return [.heading]
        case .paragraph: return [.paragraph]
        case .list(_, let items, _):
            return [BlockField.title] + items.indices.map { BlockField.item($0) }
        case .keyPoint: return [.keyLabel, .keyText]
        case .quote: return [.quoteText, .quoteSource]
        case .timeline(_, let events):
            return [BlockField.title] + events.indices.flatMap { [BlockField.eventDate($0), .eventTitle($0), .eventDetail($0)] }
        case .stats(_, let items):
            return [BlockField.title] + items.indices.flatMap { [BlockField.statValue($0), .statUnit($0), .statLabel($0), .statNote($0)] }
        case .comparison(_, _, let columns, let rows):
            var out: [BlockField] = [.title, .corner] + columns.indices.map { BlockField.column($0) }
            for r in rows.indices {
                out.append(.rowLabel(r))
                for c in rows[r].cells.indices {
                    let lines = rows[r].cells[c].components(separatedBy: "\n").count
                    out += (0..<lines).map { BlockField.cell(row: r, col: c, line: $0) }
                }
            }
            return out
        case .causeEffect(_, let stages):
            var out: [BlockField] = [.title]
            for s in stages.indices {
                out.append(.stageLabel(s))
                out += stages[s].nodes.indices.map { BlockField.stageNode(stage: s, node: $0) }
            }
            return out
        case .process(_, let steps):
            return [BlockField.title] + steps.indices.flatMap { [BlockField.stepTitle($0), .stepDetail($0)] }
        case .definitions(_, let items):
            return [BlockField.title] + items.indices.flatMap { [BlockField.term($0), .definition($0)] }
        case .image: return [.caption]
        case .unsupported: return []
        }
    }

    /// The text of a field, or nil when this block has no such field. Optional fields that are not set read as "".
    func value(of field: BlockField) -> String? {
        switch (self, field) {
        case (.heading(let text, _), .heading): return text
        case (.paragraph(let text), .paragraph): return text
        case (.list(let title, _, _), .title): return title ?? ""
        case (.list(_, let items, _), .item(let i)): return items.indices.contains(i) ? items[i] : nil
        case (.keyPoint(let label, _), .keyLabel): return label ?? ""
        case (.keyPoint(_, let text), .keyText): return text
        case (.quote(let text, _), .quoteText): return text
        case (.quote(_, let source), .quoteSource): return source ?? ""
        case (.timeline(let title, _), .title): return title ?? ""
        case (.timeline(_, let events), .eventDate(let i)): return events.indices.contains(i) ? events[i].date : nil
        case (.timeline(_, let events), .eventTitle(let i)): return events.indices.contains(i) ? events[i].title : nil
        case (.timeline(_, let events), .eventDetail(let i)): return events.indices.contains(i) ? (events[i].detail ?? "") : nil
        case (.stats(let title, _), .title): return title ?? ""
        case (.stats(_, let items), .statValue(let i)): return items.indices.contains(i) ? items[i].value : nil
        case (.stats(_, let items), .statUnit(let i)): return items.indices.contains(i) ? (items[i].unit ?? "") : nil
        case (.stats(_, let items), .statLabel(let i)): return items.indices.contains(i) ? items[i].label : nil
        case (.stats(_, let items), .statNote(let i)): return items.indices.contains(i) ? (items[i].note ?? "") : nil
        case (.comparison(let title, _, _, _), .title): return title ?? ""
        case (.comparison(_, let corner, _, _), .corner): return corner ?? ""
        case (.comparison(_, _, let columns, _), .column(let c)): return columns.indices.contains(c) ? columns[c] : nil
        case (.comparison(_, _, _, let rows), .rowLabel(let r)): return rows.indices.contains(r) ? rows[r].label : nil
        case (.comparison(_, _, _, let rows), .cell(let r, let c, let line)):
            guard rows.indices.contains(r), rows[r].cells.indices.contains(c) else { return nil }
            let lines = rows[r].cells[c].components(separatedBy: "\n")
            return lines.indices.contains(line) ? lines[line] : nil
        case (.causeEffect(let title, _), .title): return title ?? ""
        case (.causeEffect(_, let stages), .stageLabel(let s)): return stages.indices.contains(s) ? (stages[s].label ?? "") : nil
        case (.causeEffect(_, let stages), .stageNode(let s, let n)):
            guard stages.indices.contains(s), stages[s].nodes.indices.contains(n) else { return nil }
            return stages[s].nodes[n]
        case (.process(let title, _), .title): return title ?? ""
        case (.process(_, let steps), .stepTitle(let i)): return steps.indices.contains(i) ? steps[i].title : nil
        case (.process(_, let steps), .stepDetail(let i)): return steps.indices.contains(i) ? (steps[i].detail ?? "") : nil
        case (.definitions(let title, _), .title): return title ?? ""
        case (.definitions(_, let items), .term(let i)): return items.indices.contains(i) ? items[i].term : nil
        case (.definitions(_, let items), .definition(let i)): return items.indices.contains(i) ? items[i].definition : nil
        case (.image(let panel), .caption): return panel.caption ?? ""
        default: return nil
        }
    }

    /// The block with one field changed. Optional fields set to "" become nil. A field the block does not have changes nothing.
    func setting(_ field: BlockField, to newText: String) -> Block {
        func opt(_ text: String) -> String? { text.isEmpty ? nil : text }
        guard value(of: field) != nil else { return self }
        switch self {
        case .heading(_, let level):
            return .heading(text: newText, level: level)
        case .paragraph:
            return .paragraph(newText)
        case .list(let title, var items, let ordered):
            switch field {
            case .title: return .list(title: opt(newText), items: items, ordered: ordered)
            case .item(let i): items[i] = newText; return .list(title: title, items: items, ordered: ordered)
            default: return self
            }
        case .keyPoint(let label, let text):
            return field == .keyLabel ? .keyPoint(label: opt(newText), text: text) : .keyPoint(label: label, text: newText)
        case .quote(let text, let source):
            return field == .quoteText ? .quote(text: newText, source: source) : .quote(text: text, source: opt(newText))
        case .timeline(let title, var events):
            switch field {
            case .title: return .timeline(title: opt(newText), events: events)
            case .eventDate(let i): events[i].date = newText
            case .eventTitle(let i): events[i].title = newText
            case .eventDetail(let i): events[i].detail = opt(newText)
            default: return self
            }
            return .timeline(title: title, events: events)
        case .stats(let title, var items):
            switch field {
            case .title: return .stats(title: opt(newText), items: items)
            case .statValue(let i): items[i].value = newText
            case .statUnit(let i): items[i].unit = opt(newText)
            case .statLabel(let i): items[i].label = newText
            case .statNote(let i): items[i].note = opt(newText)
            default: return self
            }
            return .stats(title: title, items: items)
        case .comparison(let title, let corner, var columns, var rows):
            switch field {
            case .title: return .comparison(title: opt(newText), corner: corner, columns: columns, rows: rows)
            case .corner: return .comparison(title: title, corner: opt(newText), columns: columns, rows: rows)
            case .column(let c): columns[c] = newText
            case .rowLabel(let r): rows[r].label = newText
            case .cell(let r, let c, let line):
                var lines = rows[r].cells[c].components(separatedBy: "\n")
                lines[line] = newText
                rows[r].cells[c] = lines.joined(separator: "\n")
            default: return self
            }
            return .comparison(title: title, corner: corner, columns: columns, rows: rows)
        case .causeEffect(let title, var stages):
            switch field {
            case .title: return .causeEffect(title: opt(newText), stages: stages)
            case .stageLabel(let s): stages[s].label = opt(newText)
            case .stageNode(let s, let n): stages[s].nodes[n] = newText
            default: return self
            }
            return .causeEffect(title: title, stages: stages)
        case .process(let title, var steps):
            switch field {
            case .title: return .process(title: opt(newText), steps: steps)
            case .stepTitle(let i): steps[i].title = newText
            case .stepDetail(let i): steps[i].detail = opt(newText)
            default: return self
            }
            return .process(title: title, steps: steps)
        case .definitions(let title, var items):
            switch field {
            case .title: return .definitions(title: opt(newText), items: items)
            case .term(let i): items[i].term = newText
            case .definition(let i): items[i].definition = newText
            default: return self
            }
            return .definitions(title: title, items: items)
        case .image(var panel):
            panel.caption = opt(newText)
            return .image(panel)
        case .unsupported:
            return self
        }
    }

    // MARK: Rows (list items, timeline events, table rows ...)

    var hasRows: Bool {
        switch self {
        case .list, .timeline, .stats, .comparison, .causeEffect, .process, .definitions: true
        default: false
        }
    }

    /// The block with one blank row added at the end, and the field to start typing in.
    func addingRow() -> (block: Block, focus: BlockField)? {
        switch self {
        case .list(let title, let items, let ordered):
            return (.list(title: title, items: items + [""], ordered: ordered), .item(items.count))
        case .timeline(let title, let events):
            return (.timeline(title: title, events: events + [TimelineEvent(date: "", title: "", detail: nil)]), .eventDate(events.count))
        case .stats(let title, let items):
            return (.stats(title: title, items: items + [StatItem(label: "", value: "", unit: nil, note: nil)]), .statValue(items.count))
        case .comparison(let title, let corner, let columns, let rows):
            let row = ComparisonRow(label: "", cells: Array(repeating: "", count: columns.count))
            return (.comparison(title: title, corner: corner, columns: columns, rows: rows + [row]), .rowLabel(rows.count))
        case .causeEffect(let title, let stages):
            return (.causeEffect(title: title, stages: stages + [FlowStage(label: nil, nodes: [""])]), .stageNode(stage: stages.count, node: 0))
        case .process(let title, let steps):
            return (.process(title: title, steps: steps + [ProcessStep(title: "", detail: nil)]), .stepTitle(steps.count))
        case .definitions(let title, let items):
            return (.definitions(title: title, items: items + [DefinitionItem(id: nil, term: "", definition: "")]), .term(items.count))
        default:
            return nil
        }
    }

    /// The block without its last row, or nil when it has none to spare (a block keeps one row, a flow keeps two stages).
    func removingLastRow() -> Block? {
        switch self {
        case .list(let title, let items, let ordered) where items.count > 1:
            return .list(title: title, items: Array(items.dropLast()), ordered: ordered)
        case .timeline(let title, let events) where events.count > 1:
            return .timeline(title: title, events: Array(events.dropLast()))
        case .stats(let title, let items) where items.count > 1:
            return .stats(title: title, items: Array(items.dropLast()))
        case .comparison(let title, let corner, let columns, let rows) where rows.count > 1:
            return .comparison(title: title, corner: corner, columns: columns, rows: Array(rows.dropLast()))
        case .causeEffect(let title, let stages) where stages.count > 2:
            return .causeEffect(title: title, stages: Array(stages.dropLast()))
        case .process(let title, let steps) where steps.count > 1:
            return .process(title: title, steps: Array(steps.dropLast()))
        case .definitions(let title, let items) where items.count > 1:
            return .definitions(title: title, items: Array(items.dropLast()))
        default:
            return nil
        }
    }

    // MARK: Restyling text

    /// The text of a block that is one paragraph of text, or the items of a list: what the "Aa" menu can restyle.
    var restylableTexts: [String]? {
        switch self {
        case .heading(let text, _), .paragraph(let text), .keyPoint(_, let text), .quote(let text, _): [text]
        case .list(_, let items, _): items
        default: nil
        }
    }

    /// The blocks that replace this one in `style`: a list becomes one block per item when it is restyled to text, and
    /// text becomes a one-item list. Nil for blocks that are not text.
    func restyled(_ style: BlockStyle) -> [Block]? {
        guard let texts = restylableTexts else { return nil }
        switch style {
        case .bulleted: return [Block.list(title: nil, items: texts, ordered: false)]
        case .numbered: return [.list(title: nil, items: texts, ordered: true)]
        case .body: return texts.map { Block.paragraph($0) }
        case .title: return texts.map { Block.heading(text: $0, level: 1) }
        case .heading: return texts.map { Block.heading(text: $0, level: 2) }
        case .subheading: return texts.map { Block.heading(text: $0, level: 3) }
        case .keyPoint: return texts.map { Block.keyPoint(label: nil, text: $0) }
        case .quote: return texts.map { Block.quote(text: $0, source: nil) }
        }
    }

    // MARK: A blank block of a kind

    static func blank(_ kind: BlockDraft.Kind) -> Block {
        switch kind {
        case .heading: .heading(text: "", level: 2)
        case .paragraph: .paragraph("")
        case .list: .list(title: nil, items: [""], ordered: false)
        case .keyPoint: .keyPoint(label: nil, text: "")
        case .quote: .quote(text: "", source: nil)
        case .timeline: .timeline(title: nil, events: [TimelineEvent(date: "", title: "", detail: nil)])
        case .stats: .stats(title: nil, items: [StatItem(label: "", value: "", unit: nil, note: nil)])
        case .comparison: .comparison(title: nil, corner: nil, columns: ["", ""], rows: [ComparisonRow(label: "", cells: ["", ""])])
        case .causeEffect: .causeEffect(title: nil, stages: [FlowStage(label: nil, nodes: [""]), FlowStage(label: nil, nodes: [""])])
        case .process: .process(title: nil, steps: [ProcessStep(title: "", detail: nil)])
        case .definitions: .definitions(title: nil, items: [DefinitionItem(id: nil, term: "", definition: "")])
        }
    }

    /// The field to start typing in on a freshly added block.
    var firstField: BlockField? { fields.first { $0 != .title } ?? fields.first }
}
