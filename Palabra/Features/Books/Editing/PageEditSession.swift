import SwiftUI
import UIKit

/// Where a string lives while a page is edited: in a block (by the block's identity, so it survives inserts and
/// deletes above it) or in the page header (`block == nil`).
struct FieldKey: Hashable {
    var block: UUID?
    var field: BlockField
}

/// A page being edited in place. The person types straight into the page; the text lives here, and is written to the
/// lesson store once, a moment after typing pauses (and when the page is left), not on every key. Return, Backspace and
/// the "Aa" menu change the structure the way a notes app does.
@MainActor
@Observable
final class PageEditSession {
    struct DraftBlock: Identifiable, Equatable {
        let id: UUID
        var block: Block
    }

    struct FocusRequest: Equatable {
        var key: FieldKey
        /// A UTF-16 offset into the field; nil puts the caret at the end.
        var caret: Int?
    }

    let lessonID: String
    let pageID: String
    var lessonTitle: String
    var pageTitle: String
    var dateLabel: String
    var blocks: [DraftBlock]
    /// Set to move the caret; the field it names takes it and clears it.
    var focusRequest: FocusRequest?
    /// The field the keyboard is in right now.
    var focusedKey: FieldKey? {
        didSet { onTypingChange?(focusedKey != nil) }
    }

    @ObservationIgnored private(set) var isDirty = false
    let originalLessonTitle: String
    @ObservationIgnored var onTypingChange: ((Bool) -> Void)?
    @ObservationIgnored var saveHandler: ((PageEditSession, _ final: Bool) -> Bool)?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var focusClearTask: Task<Void, Never>?

    /// How long typing must pause before the page is written.
    static let saveDelay: Duration = .milliseconds(800)

    init(page: BookPage) {
        lessonID = page.lessonID
        pageID = page.page.id
        lessonTitle = page.lessonTitle
        originalLessonTitle = page.lessonTitle
        pageTitle = page.page.title
        dateLabel = page.page.dateLabel ?? ""
        blocks = page.page.blocks.map { DraftBlock(id: UUID(), block: $0) }
    }

    // MARK: Reading and typing

    func text(_ key: FieldKey) -> String {
        guard let id = key.block else {
            switch key.field {
            case .lessonTitle: return lessonTitle
            case .pageTitle: return pageTitle
            case .dateLabel: return dateLabel
            default: return ""
            }
        }
        return blocks.first { $0.id == id }?.block.value(of: key.field) ?? ""
    }

    func setText(_ key: FieldKey, _ value: String) {
        guard text(key) != value else { return }
        if let id = key.block {
            guard let at = index(of: id) else { return }
            blocks[at].block = blocks[at].block.setting(key.field, to: value)
        } else {
            switch key.field {
            case .lessonTitle: lessonTitle = value
            case .pageTitle: pageTitle = value
            case .dateLabel: dateLabel = value
            default: return
            }
        }
        markDirty()
    }

    func index(of id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }

    /// Every field the page shows, in reading order: the header, then each block.
    var allKeys: [FieldKey] {
        var out = [FieldKey(block: nil, field: .lessonTitle), FieldKey(block: nil, field: .pageTitle), FieldKey(block: nil, field: .dateLabel)]
        for draft in blocks { out += draft.block.fields.map { FieldKey(block: draft.id, field: $0) } }
        return out
    }

    // MARK: Focus

    func requestFocus(_ key: FieldKey, caret: Int? = nil) {
        focusRequest = FocusRequest(key: key, caret: caret)
        focusClearTask?.cancel()
        // A field the page does not draw would keep the request forever.
        focusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.focusRequest = nil
        }
    }

    func focusNext(after key: FieldKey) {
        let keys = allKeys
        if let at = keys.firstIndex(of: key), at + 1 < keys.count {
            requestFocus(keys[at + 1], caret: 0)
        } else {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    // MARK: Return and Backspace

    /// Return in a field. `head` is the text before the caret and `tail` the text after it (both as lesson markup).
    func returnPressed(in key: FieldKey, head: String, tail: String) {
        guard let id = key.block, let at = index(of: id) else {
            focusNext(after: key)
            return
        }
        let block = blocks[at].block
        switch (block, key.field) {
        case (.paragraph, .paragraph), (.heading, .heading), (.keyPoint, .keyText), (.quote, .quoteText):
            // The block keeps what is before the caret; what follows becomes a new paragraph.
            blocks[at].block = block.setting(key.field, to: head)
            let new = DraftBlock(id: UUID(), block: .paragraph(tail))
            blocks.insert(new, at: at + 1)
            markDirty()
            requestFocus(FieldKey(block: new.id, field: .paragraph), caret: 0)
        case (.list(let title, var items, let ordered), .item(let i)) where items.indices.contains(i):
            if head.isEmpty && tail.isEmpty && i == items.count - 1 {
                // Return on an empty last item ends the list.
                items.removeLast()
                if items.isEmpty {
                    blocks[at].block = .paragraph("")
                    markDirty()
                    requestFocus(FieldKey(block: id, field: .paragraph), caret: 0)
                } else {
                    let new = DraftBlock(id: UUID(), block: .paragraph(""))
                    blocks[at].block = .list(title: title, items: items, ordered: ordered)
                    blocks.insert(new, at: at + 1)
                    markDirty()
                    requestFocus(FieldKey(block: new.id, field: .paragraph), caret: 0)
                }
            } else {
                items[i] = head
                items.insert(tail, at: i + 1)
                blocks[at].block = .list(title: title, items: items, ordered: ordered)
                markDirty()
                requestFocus(FieldKey(block: id, field: .item(i + 1)), caret: 0)
            }
        case (.comparison, .cell(let r, let c, let line)):
            // A new line in the same table cell.
            guard case .comparison(let title, let corner, let columns, var rows) = block,
                  rows.indices.contains(r), rows[r].cells.indices.contains(c) else { return }
            var lines = rows[r].cells[c].components(separatedBy: "\n")
            guard lines.indices.contains(line) else { return }
            lines[line] = head
            lines.insert(tail, at: line + 1)
            rows[r].cells[c] = lines.joined(separator: "\n")
            blocks[at].block = .comparison(title: title, corner: corner, columns: columns, rows: rows)
            markDirty()
            requestFocus(FieldKey(block: id, field: .cell(row: r, col: c, line: line + 1)), caret: 0)
        default:
            focusNext(after: key)
        }
    }

    /// Backspace with the caret at the very start of a field. True when the structure changed (the key press is used up).
    func backspaceAtStart(in key: FieldKey) -> Bool {
        guard let id = key.block, let at = index(of: id) else { return false }
        let block = blocks[at].block
        switch (block, key.field) {
        case (.paragraph(let text), .paragraph):
            guard at > 0 else { return false }
            let previous = blocks[at - 1]
            if let field = previous.block.primaryTextField, let before = previous.block.value(of: field) {
                blocks[at - 1].block = previous.block.setting(field, to: before + text)
                blocks.remove(at: at)
                markDirty()
                requestFocus(FieldKey(block: previous.id, field: field), caret: InlineMarkup.plainText(before).utf16.count)
                return true
            }
            guard text.isEmpty, blocks.count > 1 else { return false }
            blocks.remove(at: at)
            markDirty()
            if let last = previous.block.fields.last { requestFocus(FieldKey(block: previous.id, field: last)) }
            return true
        case (.heading(let text, _), .heading), (.keyPoint(_, let text), .keyText), (.quote(let text, _), .quoteText):
            // A first Backspace takes the style off, as in Notes.
            blocks[at].block = .paragraph(text)
            markDirty()
            requestFocus(FieldKey(block: id, field: .paragraph), caret: 0)
            return true
        case (.list(let title, var items, let ordered), .item(let i)) where items.indices.contains(i):
            if i > 0 {
                let before = items[i - 1]
                items[i - 1] = before + items[i]
                items.remove(at: i)
                blocks[at].block = .list(title: title, items: items, ordered: ordered)
                markDirty()
                requestFocus(FieldKey(block: id, field: .item(i - 1)), caret: InlineMarkup.plainText(before).utf16.count)
                return true
            }
            // The first item leaves the list and becomes a paragraph; the rest stay a list.
            let first = DraftBlock(id: UUID(), block: .paragraph(items[0]))
            items.removeFirst()
            if items.isEmpty {
                blocks[at] = first
            } else {
                blocks[at].block = .list(title: title, items: items, ordered: ordered)
                blocks.insert(first, at: at)
            }
            markDirty()
            requestFocus(FieldKey(block: first.id, field: .paragraph), caret: 0)
            return true
        case (.comparison(let title, let corner, let columns, var rows), .cell(let r, let c, let line)) where line > 0:
            guard rows.indices.contains(r), rows[r].cells.indices.contains(c) else { return false }
            var lines = rows[r].cells[c].components(separatedBy: "\n")
            guard lines.indices.contains(line) else { return false }
            let before = lines[line - 1]
            lines[line - 1] = before + lines[line]
            lines.remove(at: line)
            rows[r].cells[c] = lines.joined(separator: "\n")
            blocks[at].block = .comparison(title: title, corner: corner, columns: columns, rows: rows)
            markDirty()
            requestFocus(FieldKey(block: id, field: .cell(row: r, col: c, line: line - 1)), caret: InlineMarkup.plainText(before).utf16.count)
            return true
        default:
            return false
        }
    }

    // MARK: Whole-block edits

    func insertBlock(_ block: Block, at position: Int) {
        let draft = DraftBlock(id: UUID(), block: block)
        blocks.insert(draft, at: min(max(position, 0), blocks.count))
        markDirty()
        if let field = block.firstField { requestFocus(FieldKey(block: draft.id, field: field), caret: 0) }
    }

    func insertBlock(after id: UUID?, kind: BlockDraft.Kind) {
        let position = id.flatMap(index(of:)).map { $0 + 1 } ?? 0
        insertBlock(.blank(kind), at: position)
    }

    /// The last block of a page stays (delete the page instead).
    func deleteBlock(_ id: UUID) {
        guard blocks.count > 1, let at = index(of: id) else { return }
        blocks.remove(at: at)
        markDirty()
    }

    func moveBlock(_ id: UUID, by offset: Int) {
        guard let from = index(of: id) else { return }
        let to = from + offset
        guard blocks.indices.contains(to) else { return }
        blocks.insert(blocks.remove(at: from), at: to)
        markDirty()
    }

    func addRow(to id: UUID) {
        guard let at = index(of: id), let added = blocks[at].block.addingRow() else { return }
        blocks[at].block = added.block
        markDirty()
        requestFocus(FieldKey(block: id, field: added.focus), caret: 0)
    }

    func removeLastRow(from id: UUID) {
        guard let at = index(of: id), let smaller = blocks[at].block.removingLastRow() else { return }
        blocks[at].block = smaller
        markDirty()
    }

    func canRemoveRow(from id: UUID) -> Bool {
        guard let at = index(of: id) else { return false }
        return blocks[at].block.removingLastRow() != nil
    }

    /// The "Aa" menu: restyle the block the keyboard is in.
    func restyle(_ id: UUID, to style: BlockStyle) {
        guard let at = index(of: id), let replacement = blocks[at].block.restyled(style), !replacement.isEmpty else { return }
        let drafts = replacement.enumerated().map { offset, block in DraftBlock(id: offset == 0 ? id : UUID(), block: block) }
        blocks.replaceSubrange(at...at, with: drafts)
        markDirty()
        if let first = drafts.first, let field = first.block.fields.first(where: { $0 != .title }) {
            requestFocus(FieldKey(block: first.id, field: field))
        }
    }

    // MARK: Saving

    private func markDirty() {
        isDirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes the page now when it changed since the last write. `final` is the person leaving the page: even a page
    /// they emptied is saved (as a placeholder paragraph), because the lesson cannot have a page with no blocks.
    func flush(final: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        guard isDirty else { return }
        if saveHandler?(self, final) == true { isDirty = false }
    }

    /// The blocks as they are saved: rows and blocks left blank are dropped, the way the old forms did. Nil when
    /// nothing is left and this is not the final save.
    func savedBlocks(final: Bool) -> [Block]? {
        let kept = blocks.compactMap { Self.normalized($0.block) }
        if !kept.isEmpty { return kept }
        return final ? [.paragraph("…")] : nil
    }

    static func normalized(_ block: Block) -> Block? {
        guard let draft = BlockDraft(block) else { return block }
        return draft.block()
    }
}

/// The edit sessions of the pages of one open book: created as pages come on screen, saved together.
@MainActor
@Observable
final class PageEditHub {
    @ObservationIgnored private var sessions: [String: PageEditSession] = [:]
    /// Saves one page. Set by the reader.
    @ObservationIgnored var save: ((PageEditSession, _ final: Bool) -> Bool)?

    /// True while the keyboard is in a field of any page.
    private(set) var isTyping = false
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    /// Moving from one field to the next ends one edit and starts another: wait a beat before saying typing stopped.
    private func typingChanged(_ typing: Bool) {
        hideTask?.cancel()
        if typing {
            isTyping = true
        } else {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                self?.isTyping = false
            }
        }
    }

    func session(for page: BookPage) -> PageEditSession {
        if let existing = sessions[page.id] { return existing }
        let session = PageEditSession(page: page)
        session.saveHandler = { [weak self] session, final in
            guard let self, let save = self.save else { return false }
            let ok = save(session, final)
            if ok { self.lessonTitleSaved(by: session) }
            return ok
        }
        session.onTypingChange = { [weak self] typing in self?.typingChanged(typing) }
        sessions[page.id] = session
        return session
    }

    func flushAll(final: Bool = false) {
        for session in sessions.values { session.flush(final: final) }
    }

    /// Forget every draft (after an edit that changed the lesson some other way, or when editing ends).
    func reset() {
        sessions = [:]
        hideTask?.cancel()
        isTyping = false
    }

    /// The lesson's title is shown on every page of it: pages not edited by hand follow a rename.
    private func lessonTitleSaved(by saved: PageEditSession) {
        for other in sessions.values where other !== saved && other.lessonID == saved.lessonID && other.lessonTitle == other.originalLessonTitle {
            other.lessonTitle = saved.lessonTitle
        }
    }
}

private struct PageEditSessionKey: EnvironmentKey {
    static let defaultValue: PageEditSession? = nil
}

extension EnvironmentValues {
    /// Set while a page is being edited in place; nil when it is only being read.
    var pageEditSession: PageEditSession? {
        get { self[PageEditSessionKey.self] }
        set { self[PageEditSessionKey.self] = newValue }
    }
}
