import XCTest
import AppKit
@testable import LucerneKit

/// The pictures of a saved document have to be on the page when it is opened again.
final class OpenedPicturesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func letter() throws -> Data {
        try LuceArchive.write(model: DefaultDocuments.sampleLetter(),
                              images: DefaultDocuments.sampleLetterImages())
    }

    private func imageViews(in view: NSView) -> [FloatingImageView] {
        view.subviews.flatMap { subview in
            (subview as? FloatingImageView).map { [$0] } ?? imageViews(in: subview)
        }
    }

    private func assertPicturesShow(_ document: LucerneDocument, line: UInt = #line) throws {
        let views = imageViews(in: try XCTUnwrap(document.editor).canvasView)
        XCTAssertFalse(views.isEmpty, line: line)
        for view in views { XCTAssertNotNil(view.image, view.placeholderLabel, line: line) }
    }

    func testPicturesShowWhenADocumentIsOpened() throws {
        let document = LucerneDocument()
        try document.read(from: letter(), ofType: LucerneUTI.document)
        document.makeWindowControllers()
        defer { document.close() }
        try assertPicturesShow(document)
    }

    func testPicturesShowAfterRevertingToTheSavedVersion() throws {
        let document = LucerneDocument()
        document.makeWindowControllers()
        defer { document.close() }
        try document.read(from: letter(), ofType: LucerneUTI.document)
        try assertPicturesShow(document)
    }
}
