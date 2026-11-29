import SwiftUI

/// One numbered page of a book: a title block, the lesson's blocks, and the page number at the foot.
struct BookPageView: View {
    let page: BookPage
    /// Set while the reader is in Edit mode: the page is typed into where it is drawn, and gets a menu.
    var editing: PageEditing? = nil
    /// The draft the person is typing into (set together with `editing`).
    var session: PageEditSession? = nil

    @Environment(\.bookPalette) private var palette
    @Environment(\.locale) private var locale

    var body: some View {
        let scope = PageScope(page: page)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                header
                if let editing, let session { PageEditMenu(session: session, editing: editing) }
                if let session {
                    ForEach(Array(session.blocks.enumerated()), id: \.element.id) { entry in
                        BlockView(block: entry.element.block, scope: scope, index: entry.offset, editID: entry.element.id)
                            .overlay(alignment: .topTrailing) {
                                BlockEditMenu(session: session, id: entry.element.id, block: entry.element.block, isFirst: entry.offset == 0, isLast: entry.offset == session.blocks.count - 1)
                                    .padding(.trailing, -Theme.Spacing.lg)
                            }
                    }
                } else {
                    ForEach(Array(page.page.blocks.enumerated()), id: \.offset) { entry in
                        BlockView(block: entry.element, scope: scope, index: entry.offset)
                    }
                }
                Text(verbatim: "— \(page.number) —")
                    .font(palette.font(.footnote))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Spacing.md)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.top, Theme.Spacing.md)
            // Room for the reading controls floating over the bottom of the page.
            .padding(.bottom, 170)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.pageEditSession, session)
        .overlay(alignment: .leading) {
            // The spine: a soft shade down the binding edge (the right edge in a right-to-left book).
            LinearGradient(colors: [palette.ink.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 14)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("bookPage.\(page.number)")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs + 2) {
            headerLine(page.lessonTitle, .lessonTitle, BookFont(style: .caption, weight: .semibold), ink: .secondary, placeholder: "Lesson title")
            headerLine(page.page.title, .pageTitle, BookFont(style: .title, weight: .bold), ink: .ink, placeholder: "Page title")
                .accessibilityAddTraits(.isHeader)
            if page.page.dateLabel != nil || session != nil {
                headerLine(page.page.dateLabel ?? "", .dateLabel, BookFont(style: .caption), ink: .secondary, placeholder: "Line under the title (optional)")
            }
            VStack(spacing: 2) {
                Rectangle().fill(palette.accent).frame(height: 2)
                Rectangle().fill(palette.rule).frame(height: 1)
            }
            .padding(.top, Theme.Spacing.xs)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func headerLine(_ text: String, _ field: BlockField, _ font: BookFont, ink: BookInk, placeholder: String) -> some View {
        if let session {
            InlineTextEditor(session: session, key: FieldKey(block: nil, field: field), font: font, ink: ink, placeholder: locale.appString(placeholder))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(verbatim: text)
                .font(palette.font(font))
                .foregroundStyle(ink.color(palette))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
