import XCTest
import AppKit
@testable import LucerneKit

final class StyleCaretTests: XCTestCase {
    private final class Document: EditorControllerDocument {
        let editorUndoManager: UndoManager? = UndoManager()
        func editorDidChange() {}
    }

    private func editorAtEnd() throws -> (EditorController, PageTextView) {
        var styles = DefaultDocuments.defaultStyles()
        styles["inset"] = ParagraphStyleDef(name: "Inset", leftIndent: 24, markdown: "p")
        let paragraph = Paragraph(id: "p1", style: "inset", runs: [Run(text: "Last")])
        let editor = EditorController(model: LucerneDocumentModel(
            page: .a4, styles: styles, body: [paragraph], objects: []))
        let view = try XCTUnwrap(editor.layoutManager.textContainers.first?.textView as? PageTextView)
        editor.textViewBecameActive(view)
        view.setSelectedRange(NSRange(location: editor.textStorage.length, length: 0))
        return (editor, view)
    }

    func testRichPasteImmediatelyAfterChangingStyleAtEnd() throws {
        let (editor, view) = try editorAtEnd()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = editor.canvasView
        XCTAssertTrue(window.makeFirstResponder(view))
        view.setSelectedRange(NSRange(location: editor.textStorage.length, length: 0))

        editor.applyStyleRole("body")
        let text = NSAttributedString(string: "X\n")
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.rtf], owner: nil)
        XCTAssertTrue(board.setData(data, forType: .rtf))
        XCTAssertTrue(view.readSelection(from: board, type: .rtf))

        let body = editor.snapshotModel().body
        XCTAssertEqual(body.map(\.plainText), ["LastX", ""])
        XCTAssertEqual(body.map(\.style), ["body", "body"])
        XCTAssertNil(body.last?.indent)
    }

    func testStylePreviewKeepsPendingUnderlineAndCancelsCleanly() throws {
        let (editor, view) = try editorAtEnd()
        editor.toggleUnderline()
        editor.beginFormatPreview()
        editor.applyStyleRole("body")
        XCTAssertEqual(editor.currentStyleRole(), "body")
        XCTAssertEqual(view.typingAttributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(view.typingAttributes[.lucerneParagraphID] as? String, "p1")

        editor.endFormatPreview(commit: false, actionName: "Apply Style")
        XCTAssertEqual(editor.currentStyleRole(), "inset")
        XCTAssertEqual(view.typingAttributes[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertEqual(editor.snapshotModel().body.first?.style, "inset")
    }

    func testTypingStyleFollowsUndoAndRedoWithoutMovingCaret() throws {
        let (editor, view) = try editorAtEnd()
        let document = Document()
        editor.document = document
        let undo = try XCTUnwrap(document.editorUndoManager)
        func check(_ role: String, _ indent: CGFloat, line: UInt = #line) throws {
            XCTAssertEqual(view.typingAttributes[.lucerneStyleRole] as? String, role, line: line)
            let style = try XCTUnwrap(view.typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            XCTAssertEqual(style.headIndent, indent, line: line)
            XCTAssertEqual(editor.snapshotModel().body.first?.style, role, line: line)
        }
        try check("inset", 24)
        editor.applyStyleRole("body")
        try check("body", 0)
        undo.undo()
        try check("inset", 24)
        undo.redo()
        try check("body", 0)
    }
}
