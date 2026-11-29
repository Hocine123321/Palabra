import SwiftUI

/// What the reader hands a page while it is in Edit mode, for the things that change the lesson's pages (the text itself
/// is typed straight into the page, see `PageEditSession`).
struct PageEditing {
    var addPage: () -> Void
    var movePage: (Int) -> Void
    var deletePage: () -> Void
}

/// The small menu at the edge of each block in Edit mode: add a block or an item, move, delete.
struct BlockEditMenu: View {
    let session: PageEditSession
    let id: UUID
    let block: Block
    let isFirst: Bool
    let isLast: Bool
    @Environment(\.bookPalette) private var palette

    var body: some View {
        Menu {
            Menu("Add Block Below", systemImage: "plus") {
                ForEach(BlockDraft.Kind.allCases) { kind in
                    Button(kind.titleKey) { session.insertBlock(after: id, kind: kind) }
                }
            }
            if block.hasRows {
                Button("Add Item", systemImage: "text.badge.plus") { session.addRow(to: id) }
                Button("Remove Last Item", systemImage: "text.badge.minus") { session.removeLastRow(from: id) }
                    .disabled(!session.canRemoveRow(from: id))
            }
            Button("Move Up", systemImage: "arrow.up") { session.moveBlock(id, by: -1) }
                .disabled(isFirst)
            Button("Move Down", systemImage: "arrow.down") { session.moveBlock(id, by: 1) }
                .disabled(isLast)
            Button("Delete", systemImage: "trash", role: .destructive) { session.deleteBlock(id) }
                .disabled(session.blocks.count <= 1)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .foregroundStyle(palette.accent.opacity(0.7))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Edit Block")
        .accessibilityIdentifier("blockMenu.\(id.uuidString)")
    }
}

/// The page-level menu under the header in Edit mode.
struct PageEditMenu: View {
    let session: PageEditSession
    let editing: PageEditing
    @Environment(\.bookPalette) private var palette

    var body: some View {
        Menu {
            Menu("Add Block", systemImage: "plus") {
                ForEach(BlockDraft.Kind.allCases) { kind in
                    Button(kind.titleKey) { session.insertBlock(after: nil, kind: kind) }
                }
            }
            Button("Add Page After", systemImage: "doc.badge.plus") { editing.addPage() }
            Button("Move Page Earlier", systemImage: "arrow.up") { editing.movePage(-1) }
            Button("Move Page Later", systemImage: "arrow.down") { editing.movePage(1) }
            Button("Delete Page", systemImage: "trash", role: .destructive) { editing.deletePage() }
        } label: {
            Label("Edit Page", systemImage: "square.and.pencil")
                .font(palette.font(.footnote, weight: .semibold))
                .foregroundStyle(palette.accent)
        }
        .accessibilityIdentifier("pageMenu")
    }
}

extension BlockDraft.Kind {
    var titleKey: LocalizedStringKey {
        switch self {
        case .heading: "Heading"
        case .paragraph: "Paragraph"
        case .list: "List"
        case .keyPoint: "Key point"
        case .quote: "Quote"
        case .timeline: "Timeline"
        case .stats: "Numbers"
        case .comparison: "Comparison"
        case .causeEffect: "Cause and effect"
        case .process: "Steps"
        case .definitions: "Terms"
        }
    }
}
