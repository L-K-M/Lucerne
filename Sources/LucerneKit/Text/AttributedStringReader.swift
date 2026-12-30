import LucerneCore
import AppKit

// NSAttributedString → [Paragraph]. The inverse of AttributedStringBuilder, run on
// save to fold the live text storage back into the canonical model. It reads each
// paragraph's style *role* from `.lucerneStyleRole` (so structure is known, not
// guessed) and stores only the run/paragraph attributes that *differ* from that
// role's defaults — keeping document.json small and intent-revealing.
public enum AttributedStringReader {

    private static let eps = 0.01

    /// Returns an interchange-safe copy without Lucerne's invisible layout
    /// carriers. Only tagged U+200B characters are removed, so genuine zero-width
    /// spaces authored by the user remain intact.
    static func removingPageBreakSentinels(from attributed: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: attributed)
        var sentinelRanges: [NSRange] = []
        result.enumerateAttribute(
            .lucernePageBreakSentinel,
            in: NSRange(location: 0, length: result.length), options: []
        ) { value, range, _ in
            guard (value as? Bool) == true else { return }
            let string = result.string as NSString
            for location in range.location ..< NSMaxRange(range)
            where string.character(at: location) == 0x200B {
                sentinelRanges.append(NSRange(location: location, length: 1))
            }
        }
        for range in sentinelRanges.reversed() { result.deleteCharacters(in: range) }
        return result
    }

    public static func paragraphs(from attr: NSAttributedString,
                                  styles: [String: ParagraphStyleDef]) -> [Paragraph] {
        let model = StyleLookup(styles: styles)
        let ns = attr.string as NSString
        let length = ns.length
        if length == 0 { return [emptyParagraph(role: defaultRole(in: styles))] }

        var paragraphs: [Paragraph] = []
        var location = 0
        // Distinct NSTextTable instances → stable ids, so cells of one table group.
        var tableIDs: [ObjectIdentifier: String] = [:]
        // A page-break token can span two paragraphs after Return inherits the
        // original attributes. Only a repeat in the *immediately preceding*
        // paragraph is the same break; the same token reappearing later belongs
        // to a copied paragraph that keeps its own forced break.
        var previousMarkers: Set<String> = []
        while location < length {
            var start = 0, end = 0, contentsEnd = 0
            ns.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd,
                                 for: NSRange(location: location, length: 0))
            let contentRange = NSRange(location: start, length: contentsEnd - start)
            let paragraphRange = NSRange(location: start, length: end - start)
            var markers: Set<String> = []
            paragraphs.append(buildParagraph(from: attr, contentRange: contentRange,
                                             paragraphRange: paragraphRange,
                                             styles: model, tableIDs: &tableIDs,
                                             previousMarkers: previousMarkers,
                                             markers: &markers))
            previousMarkers = markers
            if end == location { break }              // guard against non-advancing ranges
            location = end
        }

        // A text storage ending in a newline shows a trailing empty paragraph the
        // loop above stops short of; reconstruct it, inheriting the final newline's
        // role so "press return at the end" persists.
        let last = ns.character(at: length - 1)
        if last == 0x0A || last == 0x0D {
            if let trailingRole = attr.attribute(.lucerneTrailingStyleRole,
                                                 at: length - 1, effectiveRange: nil) as? String {
                // The builder stamped inert copies of the trailing empty paragraph's
                // identity and style on the terminator. Its normal paragraphStyle
                // belongs to the preceding paragraph and must not be read here.
                let ps = attr.attribute(.lucerneTrailingParagraphStyle,
                                        at: length - 1, effectiveRange: nil) as? NSParagraphStyle
                var trailing = emptyParagraph(role: trailingRole, paragraphStyle: ps,
                                              styleDef: model.resolved(trailingRole))
                if let id = attr.attribute(.lucerneTrailingParagraphID,
                                           at: length - 1, effectiveRange: nil) as? String {
                    trailing.id = id
                }
                trailing.cell = tableCell(from: ps, tableIDs: &tableIDs)
                trailing.list = ListItemCodec.decode(attr.attribute(.lucerneTrailingList,
                                                                     at: length - 1, effectiveRange: nil))
                stripDerivedListIndent(&trailing)
                paragraphs.append(trailing)
            } else {
                // Fallback (storage without the trailing keys): inherit the final
                // newline's role and formatting, minting a fresh id. It deliberately
                // does NOT inherit list membership — the newline's `.lucerneList`
                // belongs to the *preceding* paragraph, so copying it would conjure a
                // spurious extra list item. A genuine trailing empty list item always
                // carries `.lucerneTrailingList` and takes the branch above.
                let role = (attr.attribute(.lucerneStyleRole, at: length - 1, effectiveRange: nil) as? String)
                    ?? defaultRole(in: styles)
                let ps = attr.attribute(.paragraphStyle, at: length - 1, effectiveRange: nil) as? NSParagraphStyle
                paragraphs.append(emptyParagraph(role: role, paragraphStyle: ps, styleDef: model.resolved(role)))
            }
        }
        return paragraphs
    }

    // MARK: - Per-paragraph

    private static func buildParagraph(from attr: NSAttributedString,
                                       contentRange: NSRange,
                                       paragraphRange: NSRange,
                                       styles: StyleLookup,
                                       tableIDs: inout [ObjectIdentifier: String],
                                       previousMarkers: Set<String>,
                                       markers: inout Set<String>) -> Paragraph {
        let length = (attr.string as NSString).length
        let probe = contentRange.length > 0 ? contentRange.location
                                            : min(contentRange.location, max(0, length - 1))

        let role = (attr.attribute(.lucerneStyleRole, at: probe, effectiveRange: nil) as? String)
            ?? styles.defaultRole
        let id = (attr.attribute(.lucerneParagraphID, at: probe, effectiveRange: nil) as? String)
            ?? IDGenerator.next("p")
        let styleDef = styles.resolved(role)
        let ps = attr.attribute(.paragraphStyle, at: probe, effectiveRange: nil) as? NSParagraphStyle

        var paragraph = emptyParagraph(role: role, paragraphStyle: ps, styleDef: styleDef)
        paragraph.id = id
        paragraph.cell = tableCell(from: ps, tableIDs: &tableIDs)
        paragraph.list = ListItemCodec.decode(attr.attribute(.lucerneList, at: probe, effectiveRange: nil))
        stripDerivedListIndent(&paragraph)

        // A break belongs to the paragraph whose first character carries it. The
        // builder stamps the whole paragraph, so editing its first character keeps
        // the break, while text joined onto the end of another paragraph (Backspace
        // at a break paragraph's start) does not drag that paragraph to a new page.
        let first = paragraphRange.length > 0 ? paragraphRange.location : probe
        let hasPageBreakFlag = first < length
            && (attr.attribute(.lucernePageBreakBefore, at: first, effectiveRange: nil) as? Bool) == true
        markers = []
        if first < length,
           let marker = attr.attribute(.lucernePageBreakMarker, at: first,
                                       effectiveRange: nil) as? String {
            markers.insert(marker)
        }
        // The token is the durable structural carrier. Keep accepting the older
        // Boolean-only representation for attributed strings already in memory.
        var hasPageBreak = hasPageBreakFlag && markers.isEmpty
        for marker in markers where !previousMarkers.contains(marker) {
            hasPageBreak = true
        }
        if hasPageBreak {
            paragraph.pageBreakBefore = true
        }

        if contentRange.length > 0 {
            paragraph.runs = runs(from: attr, in: contentRange, styleDef: styleDef)
        }
        return paragraph
    }

    /// Reconstructs a paragraph's table-cell membership from its `NSTextTableBlock`,
    /// assigning a stable id per distinct `NSTextTable` instance so a table's cells
    /// share one id in the model.
    private static func tableCell(from ps: NSParagraphStyle?,
                                  tableIDs: inout [ObjectIdentifier: String]) -> TableCellModel? {
        guard let block = ps?.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first else { return nil }
        let key = ObjectIdentifier(block.table)
        let id: String
        if let existing = tableIDs[key] {
            id = existing
        } else {
            id = "table-\(tableIDs.count + 1)"
            tableIDs[key] = id
        }
        let widthValue = block.value(for: .width)
        let width: Double? = block.valueType(for: .width) == .percentageValueType && widthValue > 0
            ? Double(widthValue) : nil
        return TableCellModel(table: id, row: block.startingRow, column: block.startingColumn,
                              rowSpan: block.rowSpan, columnSpan: block.columnSpan, width: width)
    }

    /// A list item's left / first-line indent is *derived* from its nesting level by
    /// the builder, not authored — so drop it from the model. Keeping it would bloat
    /// the file and, worse, freeze a geometry that must track the list level. The
    /// right indent (a genuine override) is left intact.
    private static func stripDerivedListIndent(_ p: inout Paragraph) {
        guard p.list != nil, var indent = p.indent else { return }
        indent.left = nil
        indent.firstLine = nil
        p.indent = indent.right == nil ? nil : indent
    }

    /// With no characters or paragraph separator, only the caret carries formatting.
    static func emptyParagraph(typingAttributes attrs: [NSAttributedString.Key: Any],
                               in model: LucerneDocumentModel) -> Paragraph {
        let role = attrs[.lucerneStyleRole] as? String ?? defaultRole(in: model.styles)
        var paragraph = emptyParagraph(role: role,
                                       paragraphStyle: attrs[.paragraphStyle] as? NSParagraphStyle,
                                       styleDef: model.resolvedStyle(for: role))
        if let id = attrs[.lucerneParagraphID] as? String ?? model.body.first?.id {
            paragraph.id = id
        }
        paragraph.list = ListItemCodec.decode(attrs[.lucerneList])
        stripDerivedListIndent(&paragraph)
        return paragraph
    }

    private static func emptyParagraph(role: String,
                                       paragraphStyle ps: NSParagraphStyle? = nil,
                                       styleDef: ParagraphStyleDef? = nil) -> Paragraph {
        var p = Paragraph(id: IDGenerator.next("p"), style: role, runs: [Run(text: "")])
        if let ps, let styleDef {
            applyParagraphOverrides(from: ps, styleDef: styleDef, into: &p)
        }
        return p
    }

    // MARK: - Runs

    private static func runs(from attr: NSAttributedString,
                             in range: NSRange,
                             styleDef: ParagraphStyleDef) -> [Run] {
        var runs: [Run] = []
        attr.enumerateAttributes(in: range, options: []) { attrs, runRange, _ in
            var text = (attr.string as NSString).substring(with: runRange)
            if (attrs[.lucernePageBreakSentinel] as? Bool) == true {
                text = text.replacingOccurrences(of: AttributedStringBuilder.pageBreakSentinel,
                                                 with: "")
            }
            guard !text.isEmpty else { return }
            runs.append(makeRun(text: text, attrs: attrs, styleDef: styleDef))
        }
        return runs.isEmpty ? [Run(text: "")] : mergeAdjacent(runs)
    }

    private static func makeRun(text: String,
                                attrs: [NSAttributedString.Key: Any],
                                styleDef: ParagraphStyleDef) -> Run {
        var run = Run(text: text)

        let font = (attrs[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 12)
        // When the font system substituted, the builder stashed the *requested*
        // family + traits here; trust that over the resolved substitute so a save on
        // a Mac lacking the font doesn't rewrite the document's font names (1.3).
        let intent = FontIntent.decode(attrs[.lucerneIntendedFont])

        let isBold = intent?.bold ?? FontResolver.isBold(font)
        let isItalic = intent?.italic ?? FontResolver.isItalic(font)
        if isBold != (styleDef.bold ?? false) { run.bold = isBold }
        if isItalic != (styleDef.italic ?? false) { run.italic = isItalic }

        let family = intent?.family ?? (font.familyName ?? font.fontName)
        if family != (styleDef.font ?? "Helvetica") { run.font = family }

        let size = Double(font.pointSize)
        if abs(size - (styleDef.size ?? 12)) > eps { run.size = size }

        // Stored only when it differs from the style (style-level underline is an
        // additive field; for styles without it this is the old "true only" rule).
        let underlined = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        if underlined != (styleDef.underline ?? false) {
            run.underline = underlined
        }

        if let color = attrs[.foregroundColor] as? NSColor {
            let hex = color.lucerneHexString
            let styleHex = styleDef.color.flatMap { NSColor(hexString: $0)?.lucerneHexString } ?? "#000000"
            if hex.caseInsensitiveCompare(styleHex) != .orderedSame { run.color = hex }
        }
        return run
    }

    /// Coalesce neighbouring runs whose overrides are identical (the text system
    /// can split runs on attributes we don't model).
    private static func mergeAdjacent(_ runs: [Run]) -> [Run] {
        var merged: [Run] = []
        for run in runs {
            if var last = merged.last, sameFormatting(last, run) {
                last.text += run.text
                merged[merged.count - 1] = last
            } else {
                merged.append(run)
            }
        }
        return merged
    }

    private static func sameFormatting(_ a: Run, _ b: Run) -> Bool {
        a.bold == b.bold && a.italic == b.italic && a.underline == b.underline
            && a.font == b.font && a.size == b.size && a.color == b.color
    }

    // MARK: - Paragraph attribute overrides

    private static func applyParagraphOverrides(from ps: NSParagraphStyle,
                                                styleDef: ParagraphStyleDef,
                                                into p: inout Paragraph) {
        // Alignment
        if let alignString = AttributedStringBuilder.alignmentString(from: ps.alignment),
           alignString != styleDef.alignment {
            p.align = alignString
        }

        // Indents
        let left = Double(ps.headIndent)
        let firstExtra = Double(ps.firstLineHeadIndent - ps.headIndent)
        let right = ps.tailIndent < 0 ? Double(-ps.tailIndent) : 0
        let leftOverride = differs(left, styleDef.leftIndent ?? 0) ? left : nil
        let firstOverride = differs(firstExtra, styleDef.firstLineIndent ?? 0) ? firstExtra : nil
        let rightOverride = differs(right, styleDef.rightIndent ?? 0) ? right : nil
        if leftOverride != nil || firstOverride != nil || rightOverride != nil {
            p.indent = IndentModel(left: leftOverride, right: rightOverride, firstLine: firstOverride)
        }

        // Spacing
        if ps.lineHeightMultiple > 0,
           differs(Double(ps.lineHeightMultiple), styleDef.lineSpacing ?? 0) {
            p.lineSpacing = Double(ps.lineHeightMultiple)
        }
        if differs(Double(ps.paragraphSpacing), styleDef.spaceAfter ?? 0) {
            p.spaceAfter = Double(ps.paragraphSpacing)
        }
        if differs(Double(ps.paragraphSpacingBefore), styleDef.spaceBefore ?? 0) {
            p.spaceBefore = Double(ps.paragraphSpacingBefore)
        }

        // Tab stops (empty == none, by construction in the builder)
        let tabs = ps.tabStops.map(tabModel(from:))
        if !tabs.isEmpty { p.tabStops = tabs }
    }

    private static func tabModel(from tab: NSTextTab) -> TabStopModel {
        if tab.options[.columnTerminators] != nil {
            return TabStopModel(pos: Double(tab.location), type: "decimal")
        }
        switch tab.alignment {
        case .center: return TabStopModel(pos: Double(tab.location), type: "center")
        case .right:  return TabStopModel(pos: Double(tab.location), type: "right")
        default:      return TabStopModel(pos: Double(tab.location), type: "left")
        }
    }

    private static func differs(_ a: Double, _ b: Double) -> Bool { abs(a - b) > eps }

    private static func defaultRole(in styles: [String: ParagraphStyleDef]) -> String {
        styles[LucerneDocumentModel.defaultStyleRole] != nil
            ? LucerneDocumentModel.defaultStyleRole
            : (styles.keys.sorted().first ?? LucerneDocumentModel.defaultStyleRole)
    }

    // Small helper bundling the style table with its fallbacks.
    private struct StyleLookup {
        let styles: [String: ParagraphStyleDef]
        var defaultRole: String { AttributedStringReader.defaultRole(in: styles) }
        func resolved(_ role: String) -> ParagraphStyleDef {
            styles[role] ?? styles[LucerneDocumentModel.defaultStyleRole] ?? .fallbackBody
        }
    }
}
