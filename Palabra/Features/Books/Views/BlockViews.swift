import SwiftUI
import UIKit

/// Draws one block of a lesson page. Layout depends on the block's kind; the content comes from the lesson file.
struct BlockView: View {
    let block: Block
    let scope: PageScope
    /// Position of the block on its page. Part of every recall key.
    let index: Int

    /// Set while the page is edited in place: the block's identity in the edit session.
    var editID: UUID? = nil

    @Environment(\.bookPalette) private var palette
    @Environment(\.pageEditSession) private var session
    @Environment(\.locale) private var locale

    private var isEditing: Bool { session != nil && editID != nil }

    /// One string of the block: reading text with its markup applied, or (in Edit mode) the same string drawn by a text
    /// view the person types into. `placeholder` is what an empty optional field says while editing.
    @ViewBuilder
    private func rich(_ text: String, _ field: BlockField, _ font: BookFont = .body, ink: BookInk = .ink, placeholder: String = "") -> some View {
        if let session, let editID {
            InlineTextEditor(
                session: session,
                key: FieldKey(block: editID, field: field),
                font: font,
                ink: ink,
                placeholder: locale.appString(placeholder)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            RichText(text, in: scope, slot: "\(index).\(field.slot)", font: palette.font(font))
                .foregroundStyle(ink.color(palette))
        }
    }

    var body: some View {
        switch block {
        case .heading(let text, let level):
            heading(text, level)
        case .paragraph(let text):
            rich(text, .paragraph)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .list(let title, let items, let ordered):
            list(title, items, ordered)
        case .keyPoint(let label, let text):
            keyPoint(label, text)
        case .quote(let text, let source):
            quote(text, source)
        case .timeline(let title, let events):
            timeline(title, events)
        case .stats(let title, let items):
            stats(title, items)
        case .comparison(let title, let corner, let columns, let rows):
            comparison(title, corner, columns, rows)
        case .causeEffect(let title, let stages):
            causeEffect(title, stages)
        case .process(let title, let steps):
            process(title, steps)
        case .definitions(let title, let items):
            definitions(title, items)
        case .image(let panel):
            imagePanel(panel)
        case .unsupported:
            unsupported
        }
    }

    // MARK: Text blocks

    private func heading(_ text: String, _ level: Int) -> some View {
        let style: Font.TextStyle = level <= 1 ? .title : (level == 2 ? .title3 : .headline)
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            rich(text, .heading, BookFont(style: style, weight: .bold), placeholder: "Heading")
            if level <= 2 {
                Rectangle().fill(palette.accent).frame(width: 36, height: 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }

    /// The optional title above a block. While editing it is always there, so a title can be added by typing in it.
    @ViewBuilder
    private func titleView(_ title: String?) -> some View {
        if title != nil || isEditing {
            rich(title ?? "", .title, BookFont(style: .subheadline, weight: .semibold), ink: .accent, placeholder: "Title (optional)")
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func list(_ title: String?, _ items: [String], _ ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 2) {
            titleView(title)
            ForEach(items.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm + 2) {
                    Text(verbatim: ordered ? "\(i + 1)" : "•")
                        .font(palette.font(.subheadline, weight: .bold))
                        .foregroundStyle(palette.accent)
                        .frame(minWidth: 16)
                    rich(items[i], .item(i))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func keyPoint(_ label: String?, _ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        return HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(palette.accent).frame(width: 4)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if label != nil || isEditing {
                    rich(label ?? "", .keyLabel, BookFont(style: .caption, weight: .bold), ink: .accent, placeholder: "Label (optional)")
                }
                rich(text, .keyText, BookFont(style: .headline, weight: .semibold), placeholder: "Key point")
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.accent.opacity(0.08), in: shape)
        .clipShape(shape)
    }

    private func quote(_ text: String, _ source: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            rich(text, .quoteText, BookFont(style: .title3), placeholder: "Quote")
            if source != nil || isEditing {
                rich(source ?? "", .quoteSource, BookFont(style: .footnote), ink: .secondary, placeholder: "Source (optional)")
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            Rectangle().fill(palette.rule).frame(width: 3)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Timeline, process

    private func timeline(_ title: String?, _ events: [TimelineEvent]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 2) {
            titleView(title)
            ForEach(events.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    VStack(spacing: 0) {
                        Circle().fill(palette.accent).frame(width: 10, height: 10).padding(.top, 6)
                        if i < events.count - 1 {
                            Rectangle().fill(palette.rule).frame(width: 2).frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        rich(events[i].date, .eventDate(i), BookFont(style: .subheadline, weight: .bold, monospacedDigit: true), ink: .accent, placeholder: "Date")
                        rich(events[i].title, .eventTitle(i), BookFont(style: .body, weight: .semibold), placeholder: "Event")
                        if events[i].detail != nil || isEditing {
                            rich(events[i].detail ?? "", .eventDetail(i), BookFont(style: .callout), ink: .secondary, placeholder: "Detail (optional)")
                        }
                    }
                    .padding(.bottom, Theme.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func process(_ title: String?, _ steps: [ProcessStep]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 2) {
            titleView(title)
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    VStack(spacing: 0) {
                        Text(verbatim: "\(i + 1)")
                            .font(palette.font(.footnote, weight: .bold))
                            .foregroundStyle(palette.paper)
                            .frame(width: 26, height: 26)
                            .background(palette.accent, in: Circle())
                        if i < steps.count - 1 {
                            Rectangle().fill(palette.rule).frame(width: 2).frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        rich(steps[i].title, .stepTitle(i), BookFont(style: .body, weight: .semibold), placeholder: "Step")
                        if steps[i].detail != nil || isEditing {
                            rich(steps[i].detail ?? "", .stepDetail(i), BookFont(style: .callout), ink: .secondary, placeholder: "Detail (optional)")
                        }
                    }
                    .padding(.bottom, Theme.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Statistics

    private func stats(_ title: String?, _ items: [StatItem]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 2) {
            titleView(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Theme.Spacing.sm + 4, alignment: .top)], spacing: Theme.Spacing.sm + 4) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                            rich(items[i].value, .statValue(i), BookFont(style: .title, weight: .bold, monospacedDigit: true), ink: .accent, placeholder: "Value")
                            if items[i].unit != nil || isEditing {
                                rich(items[i].unit ?? "", .statUnit(i), BookFont(style: .caption, weight: .semibold), ink: .secondary, placeholder: "Unit")
                            }
                        }
                        rich(items[i].label, .statLabel(i), BookFont(style: .subheadline), placeholder: "Label")
                        if items[i].note != nil || isEditing {
                            rich(items[i].note ?? "", .statNote(i), BookFont(style: .caption), ink: .secondary, placeholder: "Note (optional)")
                        }
                    }
                    .bookCard(palette)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Comparison

    private func comparison(_ title: String?, _ corner: String?, _ columns: [String], _ rows: [ComparisonRow]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 2) {
            titleView(title)
            if columns.count >= 2 {
                comparisonGrid(corner, columns, rows)
            } else {
                ForEach(rows.indices, id: \.self) { r in
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        rich(rows[r].label, .rowLabel(r), BookFont(style: .headline, weight: .bold), ink: .accent, placeholder: "Row")
                        cellLines(rows[r].cells.first ?? "", row: r, col: 0)
                    }
                    .bookCard(palette)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func comparisonGrid(_ corner: String?, _ columns: [String], _ rows: [ComparisonRow]) -> some View {
        let grid = Grid(alignment: .topLeading, horizontalSpacing: Theme.Spacing.md, verticalSpacing: Theme.Spacing.sm) {
            GridRow {
                if isEditing {
                    rich(corner ?? "", .corner, BookFont(style: .caption, weight: .bold), ink: .accent, placeholder: "Corner")
                        .frame(minWidth: 60, alignment: .leading)
                } else {
                    Text(verbatim: corner ?? "")
                        .font(palette.font(.caption, weight: .bold))
                        .foregroundStyle(palette.accent)
                }
                ForEach(columns.indices, id: \.self) { c in
                    rich(columns[c], .column(c), BookFont(style: .caption, weight: .bold), ink: .accent, placeholder: "Column")
                        .frame(minWidth: isEditing ? 120 : 0, alignment: .leading)
                }
            }
            Divider()
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    rich(rows[r].label, .rowLabel(r), BookFont(style: .subheadline, weight: .bold), placeholder: "Row")
                    ForEach(rows[r].cells.indices, id: \.self) { c in
                        cellLines(rows[r].cells[c], row: r, col: c).frame(minWidth: 120, alignment: .leading)
                    }
                }
                Divider()
            }
        }
        if columns.count > 2 {
            ScrollView(.horizontal, showsIndicators: false) { grid }
        } else {
            grid
        }
    }

    /// A table cell; line breaks in the lesson text become bullet points.
    private func cellLines(_ cell: String, row: Int, col: Int) -> some View {
        let lines = cell.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs + 2) {
            ForEach(lines.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    if lines.count > 1 {
                        Text(verbatim: "•").foregroundStyle(palette.accent)
                    }
                    rich(lines[i], .cell(row: row, col: col, line: i), BookFont(style: .callout), placeholder: "Cell")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: Cause and effect

    private func causeEffect(_ title: String?, _ stages: [FlowStage]) -> some View {
        VStack(spacing: 0) {
            if title != nil || isEditing {
                titleView(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, Theme.Spacing.sm)
            }
            ForEach(stages.indices, id: \.self) { s in
                if s > 0 {
                    Image(systemName: "arrow.down")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.vertical, Theme.Spacing.sm)
                        .accessibilityHidden(true)
                }
                stageView(stages[s], s, isLast: s == stages.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stageView(_ stage: FlowStage, _ s: Int, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if stage.label != nil || isEditing {
                rich(stage.label ?? "", .stageLabel(s), BookFont(style: .caption, weight: .bold), ink: .accent, placeholder: "Group (optional)")
            }
            ForEach(stage.nodes.indices, id: \.self) { n in
                rich(stage.nodes[n], .stageNode(stage: s, node: n), BookFont(style: .callout, weight: isLast ? .bold : .regular), placeholder: "Item")
                    .bookCard(palette, emphasized: isLast)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Definitions

    private func definitions(_ title: String?, _ items: [DefinitionItem]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm + 4) {
            titleView(title)
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    rich(items[i].term, .term(i), BookFont(style: .headline, weight: .bold), ink: .accent, placeholder: "Term")
                    rich(items[i].definition, .definition(i), BookFont(style: .body), placeholder: "Definition")
                }
                .bookCard(palette)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Images

    private func imagePanel(_ panel: ImagePanel) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if let image = UIImage(named: panel.name) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(shape)
                    .overlay(shape.stroke(palette.rule, lineWidth: panel.style == "map" ? 2 : 1))
                    .accessibilityLabel(Text(verbatim: panel.alt))
            } else {
                VStack(spacing: Theme.Spacing.xs) {
                    Label("Image not found", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: panel.name).font(.caption)
                }
                .foregroundStyle(palette.inkSecondary)
                .bookCard(palette)
            }
            if panel.caption != nil || isEditing {
                rich(panel.caption ?? "", .caption, BookFont(style: .footnote), ink: .secondary, placeholder: "Caption (optional)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unsupported: some View {
        Label("This content needs a newer version of Palabra.", systemImage: "arrow.down.app")
            .font(.footnote)
            .foregroundStyle(palette.inkSecondary)
            .bookCard(palette)
    }
}
