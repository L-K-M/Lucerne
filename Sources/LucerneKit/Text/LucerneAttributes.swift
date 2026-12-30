import LucerneCore
import AppKit

// Custom attributed-string keys. The crucial one is `.lucerneStyleRole`: it pins a
// paragraph's named style role ("body", "heading1", …) onto its characters so the
// role survives the round-trip through NSTextStorage and back into the model. We
// therefore *know* a paragraph is a heading on save instead of guessing from
// "18pt bold" (see plan D3).
public extension NSAttributedString.Key {
    static let lucerneStyleRole = NSAttributedString.Key("ch.lkmc.lucerne.styleRole")
    static let lucerneParagraphID = NSAttributedString.Key("ch.lkmc.lucerne.paragraphID")
    /// Marks a paragraph that must start on a new page. The builder stamps the
    /// whole paragraph, including its terminator, so ordinary edits cannot erase
    /// the structural marker by replacing its first character.
    static let lucernePageBreakBefore = NSAttributedString.Key("ch.lkmc.lucerne.pageBreakBefore")
    /// Identifies one logical page-break marker across its attributed range. If a
    /// paragraph is split and both halves inherit the range, the reader uses this
    /// token to keep one break rather than duplicating it.
    static let lucernePageBreakMarker = NSAttributedString.Key("ch.lkmc.lucerne.pageBreakMarker")
    /// Marks the invisible layout carrier used only when the final paragraph is
    /// empty and starts on a new page. The reader removes this character from the
    /// model, so it never reaches saved document text.
    static let lucernePageBreakSentinel = NSAttributedString.Key("ch.lkmc.lucerne.pageBreakSentinel")
    /// The *requested* font identity (family + bold/italic), stashed when the font
    /// system had to substitute (a missing family, or a trait it couldn't add).
    /// Encoded by `FontIntent`. Inert for display; the reader persists it in place
    /// of the resolved substitute so a save on a Mac lacking the font doesn't
    /// rewrite the document's font names (review 1.3).
    static let lucerneIntendedFont = NSAttributedString.Key("ch.lkmc.lucerne.intendedFont")
    /// On a document whose final paragraph is empty, these stamp the terminating
    /// newline (which otherwise carries only the *preceding* paragraph's role) with
    /// the trailing paragraph's own id and role, so the reader reconstructs it
    /// faithfully instead of inheriting the previous paragraph's style and minting a
    /// fresh id every save (review 1.8).
    static let lucerneTrailingParagraphID = NSAttributedString.Key("ch.lkmc.lucerne.trailingParagraphID")
    static let lucerneTrailingStyleRole = NSAttributedString.Key("ch.lkmc.lucerne.trailingStyleRole")
    /// The paragraph style of a trailing empty paragraph. Its preceding newline
    /// belongs to the prior paragraph, so this inert copy is the only place its
    /// alignment, spacing, tabs, indents, and table block can live before typing.
    static let lucerneTrailingParagraphStyle = NSAttributedString.Key(
        "ch.lkmc.lucerne.trailingParagraphStyle")
    /// A list item's membership (its `ListItemModel`, JSON-encoded by `ListItemCodec`),
    /// stamped on every character of the paragraph — including its terminating newline
    /// — so the reader reconstructs the list and the layout manager knows where to draw
    /// a marker. The visible marker itself is derived at draw time, never stored.
    static let lucerneList = NSAttributedString.Key("ch.lkmc.lucerne.list")
    /// The list membership of a trailing *empty* list item, stamped on the document's
    /// final newline (which otherwise carries only the preceding paragraph's data) —
    /// the list counterpart to `.lucerneTrailingStyleRole`.
    static let lucerneTrailingList = NSAttributedString.Key("ch.lkmc.lucerne.trailingList")
}

/// Codec for the `.lucerneIntendedFont` value: the requested family plus its
/// bold/italic intent, in one string so the builder (write) and reader (read) agree
/// on the format. The two flags lead, so a family name that itself contains "|"
/// still parses (the family is everything after the second separator).
enum FontIntent {
    static func encode(family: String, bold: Bool, italic: Bool) -> String {
        "\(bold ? 1 : 0)|\(italic ? 1 : 0)|\(family)"
    }

    static func decode(_ value: Any?) -> (family: String, bold: Bool, italic: Bool)? {
        guard let string = value as? String else { return nil }
        let parts = string.components(separatedBy: "|")
        guard parts.count >= 3 else { return nil }
        let family = parts[2...].joined(separator: "|")
        guard !family.isEmpty else { return nil }
        return (family, parts[0] == "1", parts[1] == "1")
    }

    /// The font a run asks for: the stored one with what the user has changed since.
    /// Changing the font of a text only touches `.font`, whether that is the toolbar, a
    /// shortcut or the Font panel.
    static func requested(in attrs: [NSAttributedString.Key: Any])
        -> (family: String, bold: Bool, italic: Bool) {
        let font = (attrs[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 12)
        let family = font.familyName ?? font.fontName
        let bold = FontResolver.isBold(font), italic = FontResolver.isItalic(font)
        guard let intent = decode(attrs[.lucerneIntendedFont]) else { return (family, bold, italic) }

        func shows(bold: Bool, italic: Bool) -> Bool {
            FontResolver.font(family: intent.family, size: font.pointSize,
                              bold: bold, italic: italic).fontName == font.fontName
        }
        if shows(bold: intent.bold, italic: intent.italic) { return intent }
        // Changed. The name stays if it still leads to this font, and for the system
        // font: that stands in for a missing one, which may have been installed since.
        let keepsName = family == NSFont.systemFont(ofSize: 12).familyName
            || shows(bold: bold, italic: italic)
        return (keepsName ? intent.family : family, bold, italic)
    }
}
