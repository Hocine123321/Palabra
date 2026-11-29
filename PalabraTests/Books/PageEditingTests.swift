import XCTest
import UIKit
@testable import Palabra

@MainActor
final class PageEditingTests: XCTestCase {
    private func page(_ blocks: [Block]) -> BookPage {
        BookPage(
            id: "l/p1", number: 1, chapterID: "c", lessonID: "l", lessonTitle: "Lesson",
            page: LessonPage(id: "p1", title: "Page", blocks: blocks), glossary: [:]
        )
    }

    private func session(_ blocks: [Block]) -> PageEditSession { PageEditSession(page: page(blocks)) }

    private func key(_ session: PageEditSession, _ at: Int, _ field: BlockField) -> FieldKey {
        FieldKey(block: session.blocks[at].id, field: field)
    }

    private var style: RichTextStyle {
        RichTextStyle(font: .systemFont(ofSize: 17), color: .black, accent: .red)
    }

    // MARK: Fields

    private var everyKind: [Block] {
        BlockDraft.Kind.allCases.map { Block.blank($0) } + [
            .image(ImagePanel(name: "x", caption: nil, alt: "alt", style: nil)),
            .comparison(title: "T", corner: "C", columns: ["a", "b"], rows: [ComparisonRow(label: "r", cells: ["one\ntwo", "x"])])
        ]
    }

    func testEveryFieldOfEveryBlockCanBeReadAndWritten() {
        for block in everyKind {
            for field in block.fields {
                XCTAssertNotNil(block.value(of: field), "\(block) \(field)")
                let changed = block.setting(field, to: "X")
                XCTAssertEqual(changed.value(of: field), "X", "\(block) \(field)")
            }
        }
    }

    func testClearingAnOptionalFieldRemovesIt() {
        let block = Block.quote(text: "t", source: "src")
        XCTAssertEqual(block.setting(.quoteSource, to: ""), .quote(text: "t", source: nil))
        XCTAssertEqual(Block.paragraph("a").setting(.item(3), to: "x"), .paragraph("a"))
    }

    func testTableCellLinesAreSeparateFields() {
        let block = Block.comparison(title: nil, corner: nil, columns: ["a", "b"], rows: [ComparisonRow(label: "r", cells: ["one\ntwo", "x"])])
        XCTAssertEqual(block.value(of: .cell(row: 0, col: 0, line: 1)), "two")
        let changed = block.setting(.cell(row: 0, col: 0, line: 1), to: "2")
        XCTAssertEqual(changed.value(of: .cell(row: 0, col: 0, line: 0)), "one")
        XCTAssertEqual(changed.value(of: .cell(row: 0, col: 0, line: 1)), "2")
    }

    func testRecallSlotsKeepTheirOldNames() {
        XCTAssertEqual(BlockField.paragraph.slot, "p")
        XCTAssertEqual(BlockField.eventDate(2).slot, "e2d")
        XCTAssertEqual(BlockField.cell(row: 1, col: 2, line: 0).slot, "r1c2n0")
        XCTAssertEqual(BlockField.stageNode(stage: 1, node: 3).slot, "s1n3")
        XCTAssertEqual(BlockField.definition(4).slot, "d4x")
    }

    func testRowsCanBeAddedAndRemoved() throws {
        let timeline = Block.blank(.timeline)
        let added = try XCTUnwrap(timeline.addingRow())
        XCTAssertEqual(added.focus, .eventDate(1))
        XCTAssertEqual(added.block.removingLastRow(), timeline)
        XCTAssertNil(timeline.removingLastRow(), "a block keeps one row")
        XCTAssertNil(Block.paragraph("x").addingRow())
        let flow = Block.blank(.causeEffect)
        XCTAssertNil(flow.removingLastRow(), "a flow keeps two stages")
    }

    func testRestylingListsAndText() {
        let list = Block.list(title: nil, items: ["a", "b"], ordered: false)
        XCTAssertEqual(list.restyled(.body), [.paragraph("a"), .paragraph("b")])
        XCTAssertEqual(Block.paragraph("a").restyled(.numbered), [.list(title: nil, items: ["a"], ordered: true)])
        XCTAssertEqual(Block.paragraph("a").restyled(.title), [.heading(text: "a", level: 1)])
        XCTAssertNil(Block.blank(.timeline).restyled(.body))
    }

    // MARK: Markup <-> styled text

    func testMarkupSurvivesAnEditingRoundTrip() {
        let sources = [
            "plain text",
            "a **bold** word",
            "{{Napoleon|napoleon}} lost in [[1815|e]]",
            "[[one|k]]**two**[[three|i]]",
            ""
        ]
        for source in sources {
            let styled = RichTextCodec.attributed(source, style: style)
            XCTAssertEqual(RichTextCodec.source(from: styled), source)
            XCTAssertEqual(styled.string, InlineMarkup.plainText(source))
        }
    }

    func testStylingARangeWritesMarkup() {
        let text = RichTextCodec.attributed("hello big world", style: style)
        RichTextCodec.setStyle(RichTextCodec.bold, on: text, range: NSRange(location: 6, length: 3), style: style)
        XCTAssertEqual(RichTextCodec.source(from: text), "hello **big** world")
        XCTAssertTrue(RichTextCodec.isEntirely(RichTextCodec.bold, in: text, range: NSRange(location: 6, length: 3)))
        RichTextCodec.setStyle(RichTextCodec.recall(.essential), on: text, range: NSRange(location: 0, length: 5), style: style)
        XCTAssertEqual(RichTextCodec.source(from: text), "[[hello|e]] **big** world")
        RichTextCodec.setStyle(nil, on: text, range: NSRange(location: 0, length: text.length), style: style)
        XCTAssertEqual(RichTextCodec.source(from: text), "hello big world")
    }

    func testPlainFieldsNeverGetMarkup() {
        let text = RichTextCodec.attributed("a **b**", style: style, markup: false)
        XCTAssertEqual(text.string, "a **b**")
        XCTAssertEqual(RichTextCodec.source(from: text, markup: false), "a **b**")
    }

    // MARK: Return and Backspace

    func testReturnSplitsAParagraphAndMovesTheCaret() {
        let s = session([.paragraph("hello world")])
        s.returnPressed(in: key(s, 0, .paragraph), head: "hello", tail: " world")
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("hello"), .paragraph(" world")])
        XCTAssertEqual(s.focusRequest?.key, key(s, 1, .paragraph))
        XCTAssertEqual(s.focusRequest?.caret, 0)
        XCTAssertTrue(s.isDirty)
    }

    func testReturnInAHeadingStartsAParagraph() {
        let s = session([.heading(text: "Title", level: 2)])
        s.returnPressed(in: key(s, 0, .heading), head: "Title", tail: "")
        XCTAssertEqual(s.blocks.map(\.block), [.heading(text: "Title", level: 2), .paragraph("")])
    }

    func testReturnInAListAddsAnItemAndAnEmptyLastItemEndsTheList() {
        let s = session([.list(title: nil, items: ["a", "b"], ordered: false)])
        s.returnPressed(in: key(s, 0, .item(1)), head: "b", tail: "")
        XCTAssertEqual(s.blocks[0].block, .list(title: nil, items: ["a", "b", ""], ordered: false))
        s.returnPressed(in: key(s, 0, .item(2)), head: "", tail: "")
        XCTAssertEqual(s.blocks.map(\.block), [.list(title: nil, items: ["a", "b"], ordered: false), .paragraph("")])
    }

    func testBackspaceAtTheStartMergesIntoThePreviousParagraph() {
        let s = session([.paragraph("one"), .paragraph("two")])
        XCTAssertTrue(s.backspaceAtStart(in: key(s, 1, .paragraph)))
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("onetwo")])
        XCTAssertEqual(s.focusRequest?.caret, 3)
    }

    func testBackspaceAtTheStartOfTheFirstParagraphDoesNothing() {
        let s = session([.paragraph("one")])
        XCTAssertFalse(s.backspaceAtStart(in: key(s, 0, .paragraph)))
        XCTAssertFalse(s.isDirty)
    }

    func testBackspaceFirstTakesTheStyleOff() {
        let s = session([.heading(text: "Title", level: 1)])
        XCTAssertTrue(s.backspaceAtStart(in: key(s, 0, .heading)))
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("Title")])
    }

    func testBackspaceInAListMergesItemsAndTheFirstItemLeavesTheList() {
        let s = session([.list(title: nil, items: ["a", "b", "c"], ordered: false)])
        XCTAssertTrue(s.backspaceAtStart(in: key(s, 0, .item(1))))
        XCTAssertEqual(s.blocks[0].block, .list(title: nil, items: ["ab", "c"], ordered: false))
        XCTAssertTrue(s.backspaceAtStart(in: key(s, 0, .item(0))))
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("ab"), .list(title: nil, items: ["c"], ordered: false)])
    }

    func testRestyleKeepsTheBlockIdentityOfTheFirstBlock() {
        let s = session([.list(title: nil, items: ["a", "b"], ordered: false)])
        let id = s.blocks[0].id
        s.restyle(id, to: .body)
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("a"), .paragraph("b")])
        XCTAssertEqual(s.blocks[0].id, id)
    }

    func testTypingChangesTheDraftAndTheHeader() {
        let s = session([.paragraph("a")])
        s.setText(key(s, 0, .paragraph), "abc")
        s.setText(FieldKey(block: nil, field: .pageTitle), "New title")
        XCTAssertEqual(s.blocks[0].block, .paragraph("abc"))
        XCTAssertEqual(s.pageTitle, "New title")
    }

    func testBlocksCanBeMovedAndTheLastOneStays() {
        let s = session([.paragraph("a"), .paragraph("b")])
        s.moveBlock(s.blocks[1].id, by: -1)
        XCTAssertEqual(s.blocks.map(\.block), [.paragraph("b"), .paragraph("a")])
        s.deleteBlock(s.blocks[0].id)
        s.deleteBlock(s.blocks[0].id)
        XCTAssertEqual(s.blocks.count, 1)
    }

    // MARK: Saving

    func testBlankBlocksAreLeftOutOfTheSavedPage() {
        let s = session([.paragraph("keep"), .paragraph(""), .list(title: nil, items: ["x", ""], ordered: false)])
        XCTAssertEqual(s.savedBlocks(final: false), [.paragraph("keep"), .list(title: nil, items: ["x"], ordered: false)])
    }

    func testAnEmptiedPageIsOnlySavedWhenTheyLeaveIt() {
        let s = session([.paragraph("")])
        XCTAssertNil(s.savedBlocks(final: false))
        XCTAssertEqual(s.savedBlocks(final: true), [.paragraph("…")])
    }

    func testFlushSavesOnceAndOnlyWhenChanged() {
        let s = session([.paragraph("a")])
        var saves = 0
        s.saveHandler = { _, _ in saves += 1; return true }
        s.flush()
        XCTAssertEqual(saves, 0)
        s.setText(key(s, 0, .paragraph), "b")
        s.flush()
        s.flush()
        XCTAssertEqual(saves, 1)
        XCTAssertFalse(s.isDirty)
    }

    func testAFailedSaveStaysDirty() {
        let s = session([.paragraph("a")])
        s.saveHandler = { _, _ in false }
        s.setText(key(s, 0, .paragraph), "b")
        s.flush()
        XCTAssertTrue(s.isDirty)
    }

    func testLessonEditorReplacesAPagesBlocks() {
        let lesson = Lesson(id: "l", title: "L", pages: [LessonPage(id: "p1", title: "P", blocks: [.paragraph("a")])])
        let changed = LessonEditor.replaceBlocks(lesson, pageID: "p1", with: [.paragraph("b"), .paragraph("c")])
        XCTAssertEqual(changed.pages[0].blocks, [.paragraph("b"), .paragraph("c")])
        XCTAssertEqual(LessonEditor.replaceBlocks(lesson, pageID: "p1", with: []), lesson)
        XCTAssertEqual(LessonEditor.replaceBlocks(lesson, pageID: "missing", with: [.paragraph("z")]), lesson)
    }
}
