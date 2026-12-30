import XCTest
import AppKit
@testable import LucerneKit

/// Changes to text in a font this Mac doesn't have. The page shows a substitute then,
/// and the file has to get both: the name of the missing font and the change.
final class MissingFontTests: XCTestCase {

    private let missing = "LucerneNoSuchFont-XYZ"

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func editor(_ run: Run, style: ParagraphStyleDef? = nil) throws -> (EditorController, PageTextView) {
        var styles = DefaultDocuments.defaultStyles()
        if let style { styles["body"] = style }
        let editor = EditorController(model: LucerneDocumentModel(
            page: .a4, styles: styles,
            body: [Paragraph(id: "p1", style: "body", runs: [run])], objects: []))
        let view = try XCTUnwrap(editor.layoutManager.textContainers.first?.textView as? PageTextView)
        view.setSelectedRange(NSRange(location: 0, length: view.string.count))
        return (editor, view)
    }

    private func saved(_ editor: EditorController) throws -> Run {
        let runs = editor.snapshotModel().body[0].runs
        XCTAssertEqual(runs.count, 1)
        return try XCTUnwrap(runs.first)
    }

    func testBoldAndItalicAreSaved() throws {
        let (editor, _) = try editor(Run(text: "hello", font: missing))
        editor.toggleBold()
        XCTAssertEqual(try saved(editor), Run(text: "hello", bold: true, font: missing))
        editor.toggleItalic()
        XCTAssertEqual(try saved(editor), Run(text: "hello", bold: true, italic: true, font: missing))
        editor.toggleBold()
        XCTAssertEqual(try saved(editor), Run(text: "hello", italic: true, font: missing))
        editor.toggleItalic()
        XCTAssertEqual(try saved(editor), Run(text: "hello", font: missing))
    }

    func testAnotherFamilyIsSaved() throws {
        let (editor, _) = try editor(Run(text: "hello", bold: true, font: missing))
        editor.setFontFamily("Georgia")
        XCTAssertEqual(try saved(editor), Run(text: "hello", bold: true, font: "Georgia"))
    }

    func testAnotherSizeIsSavedWithTheName() throws {
        let (editor, _) = try editor(Run(text: "hello", font: missing))
        editor.setFontSize(20)
        XCTAssertEqual(try saved(editor), Run(text: "hello", font: missing, size: 20))
    }

    func testAChoiceInTheFontPanelIsSaved() throws {
        let (editor, view) = try editor(Run(text: "hello", font: missing))
        // All that the text view does then.
        let georgia = FontResolver.font(family: "Georgia", size: 12, bold: false, italic: true)
        view.textStorage?.addAttribute(.font, value: georgia, range: view.selectedRange())
        XCTAssertEqual(try saved(editor), Run(text: "hello", italic: true, font: "Georgia"))
    }

    func testTextTypedAfterChoosingBoldIsSaved() throws {
        let (editor, view) = try editor(Run(text: "hello", font: missing))
        view.setSelectedRange(NSRange(location: 5, length: 0))
        editor.toggleBold()
        view.insertText("!", replacementRange: view.selectedRange())
        XCTAssertEqual(editor.snapshotModel().body[0].runs,
                       [Run(text: "hello", font: missing), Run(text: "!", bold: true, font: missing)])
    }

    /// A document can also name a single face. Its family has another name, so it is
    /// remembered like a missing font.
    func testTheNameOfAFaceStaysOnlyWhileItFits() throws {
        let (light, _) = try editor(Run(text: "hello", font: "Helvetica-Light"))
        XCTAssertEqual(try saved(light), Run(text: "hello", font: "Helvetica-Light"))
        light.toggleBold()
        XCTAssertEqual(try saved(light), Run(text: "hello", bold: true, font: "Helvetica-Light"))

        let (heavy, _) = try editor(Run(text: "hello", font: "Georgia-Bold"))
        XCTAssertEqual(try saved(heavy), Run(text: "hello", font: "Georgia-Bold"))
        heavy.toggleBold()
        XCTAssertEqual(try saved(heavy), Run(text: "hello", font: "Georgia"))
    }

    func testRedefiningAStyleKeepsTheName() throws {
        let style = ParagraphStyleDef(name: "Body", font: missing, size: 12, bold: false, markdown: "p")
        let (editor, _) = try editor(Run(text: "hello"), style: style)
        editor.toggleBold()
        editor.redefineCurrentStyleFromSelection()
        let redefined = try XCTUnwrap(editor.snapshotModel().styles["body"])
        XCTAssertEqual(redefined.font, missing)
        XCTAssertEqual(redefined.bold, true)
    }

    /// Someone notices that a font is missing, installs it and saves.
    func testTheNameStaysWhenTheFontIsInstalledMeanwhile() throws {
        let shown: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black,
            .lucerneStyleRole: "body", .lucerneParagraphID: "p1",
            .lucerneIntendedFont: FontIntent.encode(family: "Georgia", bold: false, italic: false)
        ]
        let paragraphs = AttributedStringReader.paragraphs(
            from: NSAttributedString(string: "hello", attributes: shown), styles: DefaultDocuments.defaultStyles())
        XCTAssertEqual(paragraphs.first?.runs, [Run(text: "hello", font: "Georgia")])
    }
}
