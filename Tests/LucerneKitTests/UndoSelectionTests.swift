import XCTest
import AppKit
@testable import LucerneKit

/// Undoing a command replaces the whole text. The user has to find the caret or the
/// selection where it was, and the next letter has to belong to that paragraph.
final class UndoSelectionTests: XCTestCase {
    private final class Document: EditorControllerDocument {
        let editorUndoManager: UndoManager? = UndoManager()
        func editorDidChange() {}
    }
    private let document = Document()
    private var window: NSWindow!
    private var undo: UndoManager { document.editorUndoManager! }

    private func editor(_ texts: [String], style: String = "body", list: ListItemModel? = nil,
                        select range: NSRange) throws -> (EditorController, PageTextView) {
        let body = texts.enumerated().map { index, text in
            Paragraph(id: "p\(index)", style: style, list: list, runs: text.isEmpty ? [] : [Run(text: text)])
        }
        let editor = EditorController(model: LucerneDocumentModel(
            page: .a4, styles: DefaultDocuments.defaultStyles(), body: body, objects: []))
        editor.document = document
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.canvasView
        let view = try XCTUnwrap(editor.layoutManager.textContainers.first?.textView as? PageTextView)
        XCTAssertTrue(window.makeFirstResponder(view))
        view.setSelectedRange(range)
        return (editor, view)
    }

    private func longDocument(select range: NSRange) throws -> (EditorController, NSScrollView) {
        let (editor, _) = try editor((1...200).map { "Line \($0) of a long document" }, select: range)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = scroll
        scroll.documentView = editor.canvasView
        editor.canvasView.layoutPages()
        try click(range.location, in: editor)
        editor.activeTextView?.setSelectedRange(range)
        return (editor, scroll)
    }

    /// The page and the line with the letter at `location`.
    private func line(at location: Int, in editor: EditorController) throws -> (PageTextView, NSRect) {
        let layout = editor.layoutManager
        let glyph = layout.glyphIndexForCharacter(at: location)
        let container = try XCTUnwrap(layout.textContainer(forGlyphAt: glyph, effectiveRange: nil))
        let page = try XCTUnwrap(container.textView as? PageTextView)
        return (page, layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil))
    }

    private func click(_ location: Int, in editor: EditorController) throws {
        let (page, line) = try line(at: location, in: editor)
        page.scrollToVisible(line)
        XCTAssertTrue(window.makeFirstResponder(page))
        page.setSelectedRange(NSRange(location: location, length: 0))
    }

    private func isInSight(_ location: Int, in editor: EditorController) throws -> Bool {
        let (page, line) = try line(at: location, in: editor)
        let clip = try XCTUnwrap(editor.canvasView.enclosingScrollView).documentVisibleRect
        return clip.contains(page.convert(NSPoint(x: line.midX, y: line.midY), to: editor.canvasView))
    }

    private func type(_ text: String, in editor: EditorController) throws {
        let view = try XCTUnwrap(editor.activeTextView)
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func texts(_ editor: EditorController) -> [String] {
        editor.snapshotModel().body.map { ($0.list == nil ? "" : "* ") + $0.plainText }
    }

    func testSelectionStaysThroughUndoAndRedo() throws {
        let word = NSRange(location: 4, length: 3)
        let (editor, view) = try editor(["One two three", "Four"], select: word)
        let commands: [(String, () -> Void)] = [
            ("bold", { editor.toggleBold() }),
            ("underline", { editor.toggleUnderline() }),
            ("size", { editor.setFontSize(30) }),
            ("alignment", { editor.setAlignment(.center) }),
            ("style", { editor.applyStyleRole("heading1") }),
            ("list", { editor.toggleBulletedList() }),
        ]
        for (name, command) in commands {
            command()
            undo.undo()
            XCTAssertEqual(view.selectedRange(), word, name)
            undo.redo()
            XCTAssertEqual(view.selectedRange(), word, name)
            undo.undo()
        }
    }

    func testTypingGoesOnWhereACommandWasUndone() throws {
        let (editor, _) = try editor(["One", "", "Two"], select: NSRange(location: 4, length: 0))
        editor.toggleBulletedList()
        XCTAssertEqual(texts(editor), ["One", "* ", "Two"])
        undo.undo()
        try type("New", in: editor)
        XCTAssertEqual(texts(editor), ["One", "New", "Two"])
    }

    func testTypingStaysInTheListAfterUndoingItsRemoval() throws {
        let item = ListItemModel(list: "l1", ordered: false, marker: "disc")
        let (editor, _) = try editor(["One", "", "Two"], list: item, select: NSRange(location: 4, length: 0))
        editor.toggleBulletedList()
        XCTAssertEqual(texts(editor), ["* One", "", "* Two"])
        undo.undo()
        try type("New", in: editor)
        XCTAssertEqual(texts(editor), ["* One", "* New", "* Two"])
    }

    func testRedoBringsBackHowTheNextLetterLooks() throws {
        let (editor, view) = try editor(["One", "", "Two"], select: NSRange(location: 4, length: 0))
        let tabs = [NSTextTab(textAlignment: .left, location: 100)]
        editor.setTabStops(tabs)
        undo.undo()
        XCTAssertNotEqual((view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.tabStops, tabs)
        undo.redo()
        XCTAssertEqual((view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.tabStops, tabs)

        editor.toggleBulletedList()
        undo.undo()
        undo.redo()
        try type("New", in: editor)
        XCTAssertEqual(texts(editor), ["One", "* New", "Two"])
    }

    func testUnderlineSwitchedOnBeforeAStyleSurvivesItsUndo() throws {
        let (editor, view) = try editor(["One", ""], select: NSRange(location: 4, length: 0))
        editor.toggleUnderline()
        editor.applyStyleRole("heading1")
        undo.undo()
        XCTAssertEqual(editor.currentStyleRole(), "body")
        XCTAssertEqual(view.typingAttributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
    }

    func testCaretReturnsFromTheTableOrPageThatIsUndone() throws {
        let caret = NSRange(location: 3, length: 0)
        let (editor, _) = try editor(["One two", "Three"], select: caret)
        for insert in [{ editor.insertTable(rows: 2, columns: 2) }, { editor.insertPageBreak() }] {
            insert()
            XCTAssertNotEqual(editor.activeTextView?.selectedRange(), caret)
            undo.undo()
            XCTAssertEqual(editor.activeTextView?.selectedRange(), caret)
            XCTAssertEqual(texts(editor), ["One two", "Three"])
        }
        XCTAssertEqual(editor.pageCount, 1)
        try type("!", in: editor)
        XCTAssertEqual(texts(editor), ["One! two", "Three"])
    }

    func testUndoAndRedoShowAChangeOnAnotherPage() throws {
        let word = NSRange(location: 5, length: 4)
        let (editor, _) = try longDocument(select: word)
        editor.toggleBold()
        let end = editor.textStorage.length - 1
        for (name, step) in [("undo", { self.undo.undo() }), ("redo", { self.undo.redo() })] {
            try click(end, in: editor)
            XCTAssertFalse(try isInSight(word.location, in: editor))
            step()
            XCTAssertEqual(editor.activeTextView?.selectedRange(), word, name)
            XCTAssertTrue(try isInSight(word.location, in: editor), name)
        }

        try click(end, in: editor)
        editor.applyStyleRole("heading1")
        try click(0, in: editor)
        undo.undo()
        XCTAssertEqual(editor.activeTextView?.selectedRange(), NSRange(location: end, length: 0))
        XCTAssertTrue(try isInSight(end, in: editor))
    }

    func testUndoDoesNotScrollAwayFromTheSelection() throws {
        let (editor, scroll) = try longDocument(select: NSRange(location: 0, length: 0))
        let middle = editor.textStorage.length / 2
        try click(middle, in: editor)
        editor.activeTextView?.selectAll(nil)
        editor.toggleBold()
        let place = scroll.documentVisibleRect
        undo.undo()
        XCTAssertEqual(scroll.documentVisibleRect, place)
        undo.redo()
        XCTAssertEqual(scroll.documentVisibleRect, place)
    }

    func testTypingGoesOnWhenUndoRemovesThePageWithTheCaret() throws {
        let (editor, view) = try editor(["One", "Two"], select: NSRange(location: 3, length: 0))
        editor.insertPageBreak()
        XCTAssertEqual(editor.pageCount, 2)
        try click(5, in: editor)
        undo.undo()
        XCTAssertEqual(editor.pageCount, 1)
        XCTAssertTrue(window.firstResponder === view)
        try type("!", in: editor)
        XCTAssertEqual(texts(editor), ["One!", "Two"])
    }

    func testSelectionStaysWhenAFontPreviewIsCancelled() throws {
        let word = NSRange(location: 4, length: 3)
        let (editor, view) = try editor(["One two three"], select: word)
        editor.beginFormatPreview()
        editor.setFontSize(30)
        editor.endFormatPreview(commit: false, actionName: "Font")
        XCTAssertEqual(view.selectedRange(), word)
        XCTAssertFalse(undo.canUndo)

        editor.beginFormatPreview()
        editor.setFontSize(30)
        editor.endFormatPreview(commit: true, actionName: "Font")
        undo.undo()
        XCTAssertEqual(view.selectedRange(), word)
    }

    func testSelectionStaysWhenADeletedStyleComesBack() throws {
        let word = NSRange(location: 4, length: 3)
        let (editor, view) = try editor(["One two three", "Four"], style: "heading1", select: word)
        editor.deleteStyle("heading1")
        XCTAssertEqual(editor.currentStyleRole(), "body")
        undo.undo()
        XCTAssertEqual(view.selectedRange(), word)
        XCTAssertEqual(editor.currentStyleRole(), "heading1")
    }
}
