import LucerneCore
import AppKit

// Model → NSAttributedString. Produces the text storage contents for the layout
// engine. Paragraphs are joined by "\n" (the separator carries the preceding
// paragraph's attributes). Each character carries:
//   • font / foregroundColor / underline   — from the run, over the style
//   • paragraphStyle                        — alignment, indents, spacing, tabs
//   • .lucerneStyleRole / .lucerneParagraphID — so structure survives round-trips
public enum AttributedStringBuilder {

    /// A zero-width layout carrier for a final empty page-break paragraph. Without
    /// one, TextKit has no glyph to push onto the requested new page.
    static let pageBreakSentinel = "\u{200B}"

    public static func attributedString(for model: LucerneDocumentModel) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var pageBreakRanges: [NSRange] = []
        let tables = buildTables(for: model)
        for (index, paragraph) in model.body.enumerated() {
            let style = model.resolvedStyle(for: paragraph.style)
            let paragraphStyle = makeParagraphStyle(paragraph, style: style,
                                                    tableBlock: tableBlock(for: paragraph, tables: tables))
            let start = out.length
            appendRuns(of: paragraph, style: style, paragraphStyle: paragraphStyle, into: out)
            if index < model.body.count - 1 {
                let sep = runAttributes(Run(text: "\n"), style: style,
                                        paragraphStyle: paragraphStyle,
                                        role: paragraph.style, paragraphID: paragraph.id,
                                        list: paragraph.list)
                out.append(NSAttributedString(string: "\n", attributes: sep))
            }
            if paragraph.pageBreakBefore == true, start == out.length,
               index == model.body.count - 1, paragraph.plainText.isEmpty {
                var attributes = runAttributes(
                    Run(text: Self.pageBreakSentinel), style: style,
                    paragraphStyle: paragraphStyle, role: paragraph.style,
                    paragraphID: paragraph.id, list: paragraph.list)
                attributes[.lucernePageBreakSentinel] = true
                out.append(NSAttributedString(string: Self.pageBreakSentinel,
                                              attributes: attributes))
            }
            if paragraph.pageBreakBefore == true, start < out.length {
                pageBreakRanges.append(NSRange(location: start, length: out.length - start))
            }
        }
        // Structural metadata must not live on one editable character. Stamp the
        // entire paragraph, including its terminator, so deleting or replacing its
        // leading text leaves a carrier for the reader.
        for range in pageBreakRanges where range.length > 0 {
            // One token spans the paragraph. If Return splits that range, the
            // reader recognizes the inherited token and assigns the break only
            // to its first paragraph instead of creating two forced breaks.
            out.addAttribute(.lucernePageBreakBefore, value: true, range: range)
            out.addAttribute(.lucernePageBreakMarker,
                             value: IDGenerator.next("page-break"), range: range)
        }
        // A trailing empty paragraph contributes no characters, so its identity and
        // formatting have nowhere to live: the terminating "\n" belongs to the
        // preceding paragraph. Stamp inert copies there so the reader can rebuild the
        // empty paragraph without misinterpreting the newline's real attributes.
        if let last = model.body.last, last.plainText.isEmpty, out.length > 0,
           (out.string as NSString).character(at: out.length - 1) == 0x0A {
            let terminator = NSRange(location: out.length - 1, length: 1)
            out.addAttribute(.lucerneTrailingParagraphID, value: last.id, range: terminator)
            out.addAttribute(.lucerneTrailingStyleRole, value: last.style, range: terminator)
            let style = model.resolvedStyle(for: last.style)
            let paragraphStyle = makeParagraphStyle(
                last, style: style,
                tableBlock: tableBlock(for: last, tables: tables))
            out.addAttribute(.lucerneTrailingParagraphStyle, value: paragraphStyle,
                             range: terminator)
            if let list = last.list, let encoded = ListItemCodec.encode(list) {
                out.addAttribute(.lucerneTrailingList, value: encoded, range: terminator)
            }
        }
        return out
    }

    /// Attributes a brand-new typed character should inherit for a given role —
    /// used as the text view's typing attributes so new text picks up the style.
    /// `list` (when non-nil) makes the typed paragraph a list item, so a fresh list
    /// begun by clicking the button, or continued past a Return, keeps its marker.
    public static func typingAttributes(role: String, in model: LucerneDocumentModel,
                                        paragraphID: String,
                                        list: ListItemModel? = nil) -> [NSAttributedString.Key: Any] {
        typingAttributes(for: Paragraph(id: paragraphID, style: role, list: list, runs: []), in: model)
    }

    static func typingAttributes(for paragraph: Paragraph, in model: LucerneDocumentModel)
        -> [NSAttributedString.Key: Any] {
        let style = model.resolvedStyle(for: paragraph.style)
        let ps = makeParagraphStyle(paragraph, style: style)
        return runAttributes(Run(text: ""), style: style, paragraphStyle: ps,
                             role: paragraph.style, paragraphID: paragraph.id, list: paragraph.list)
    }

    // MARK: - Runs

    private static func appendRuns(of paragraph: Paragraph,
                                   style: ParagraphStyleDef,
                                   paragraphStyle: NSParagraphStyle,
                                   into out: NSMutableAttributedString) {
        // An empty paragraph contributes no characters; its formatting still lives
        // on the separator "\n" (or, for the last paragraph, on the typing
        // attributes once the user starts typing).
        for run in paragraph.runs where !run.text.isEmpty {
            let attrs = runAttributes(run, style: style, paragraphStyle: paragraphStyle,
                                      role: paragraph.style, paragraphID: paragraph.id,
                                      list: paragraph.list)
            out.append(NSAttributedString(string: run.text, attributes: attrs))
        }
    }

    private static func runAttributes(_ run: Run,
                                      style: ParagraphStyleDef,
                                      paragraphStyle: NSParagraphStyle,
                                      role: String,
                                      paragraphID: String,
                                      list: ListItemModel? = nil) -> [NSAttributedString.Key: Any] {
        let bold = run.bold ?? style.bold ?? false
        let italic = run.italic ?? style.italic ?? false
        let family = run.font ?? style.font ?? "Helvetica"
        let size = CGFloat(run.size ?? style.size ?? 12)
        let font = FontResolver.font(family: family, size: size, bold: bold, italic: italic)

        let colorHex = run.color ?? style.color
        let color = colorHex.flatMap { NSColor(hexString: $0) } ?? .black

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle,
            .lucerneStyleRole: role,
            .lucerneParagraphID: paragraphID
        ]
        if run.underline ?? style.underline ?? false {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if let list, let encoded = ListItemCodec.encode(list) {
            attrs[.lucerneList] = encoded
        }
        // If the font system substituted (missing family → fallback), preserve the
        // *requested* identity so the reader persists it instead of the substitute —
        // otherwise saving on a Mac without the font destroys its name (review 1.3).
        if font.familyName != family {
            attrs[.lucerneIntendedFont] = FontIntent.encode(family: family, bold: bold, italic: italic)
        }
        return attrs
    }

    // MARK: - Tables (NSTextTable)

    /// One shared `NSTextTable` per distinct `cell.table` id in the body. Its column
    /// count is derived from the cells (max column + span), so the model stays a flat
    /// paragraph list. TextKit lays the cells out into the grid and paginates them.
    private static func buildTables(for model: LucerneDocumentModel) -> [String: NSTextTable] {
        var columns: [String: Int] = [:]
        for paragraph in model.body {
            guard let cell = paragraph.cell else { continue }
            columns[cell.table] = max(columns[cell.table] ?? 0, cell.column + max(1, cell.columnSpan))
        }
        return columns.mapValues { makeTextTable(columns: $0) }
    }

    private static func tableBlock(for paragraph: Paragraph, tables: [String: NSTextTable]) -> NSTextTableBlock? {
        guard let cell = paragraph.cell, let table = tables[cell.table] else { return nil }
        // A column-spanning cell gets no explicit width: NSTextTable derives it from
        // the columns it covers (whose widths come from the 1×1 cells). Forcing a
        // summed width on it misaligns the column boundaries.
        let width: CGFloat? = cell.columnSpan > 1
            ? nil
            : CGFloat(cell.width ?? (100.0 / Double(max(1, table.numberOfColumns))))
        return makeTableBlock(table: table, row: cell.row, column: cell.column,
                              rowSpan: cell.rowSpan, columnSpan: cell.columnSpan, widthPercent: width)
    }

    /// A table with `columns` equal-width columns. Public so the editor's "Insert
    /// Table" builds cells with the same geometry the load path produces.
    public static func makeTextTable(columns: Int) -> NSTextTable {
        let table = NSTextTable()
        table.numberOfColumns = max(1, columns)
        return table
    }

    /// A bordered, padded cell block for `table`. `widthPercent` sets the cell's width
    /// (percent of the table); pass nil to set no width — used for column-spanning
    /// cells, whose width NSTextTable derives from the columns they cover.
    public static func makeTableBlock(table: NSTextTable, row: Int, column: Int,
                                      rowSpan: Int, columnSpan: Int,
                                      widthPercent: CGFloat? = nil) -> NSTextTableBlock {
        let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: max(1, rowSpan),
                                     startingColumn: column, columnSpan: max(1, columnSpan))
        if let widthPercent {
            block.setValue(widthPercent, type: .percentageValueType, for: .width)
        }
        block.setBorderColor(NSColor(calibratedWhite: 0.6, alpha: 1))
        block.setWidth(1, type: .absoluteValueType, for: .border)
        block.setWidth(5, type: .absoluteValueType, for: .padding)
        return block
    }

    // MARK: - Paragraph style

    static func makeParagraphStyle(_ paragraph: Paragraph, style: ParagraphStyleDef,
                                   tableBlock: NSTextTableBlock? = nil) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.alignment = alignment(from: paragraph.align ?? style.alignment)
        if let tableBlock { ps.textBlocks = [tableBlock] }

        if let mult = paragraph.lineSpacing ?? style.lineSpacing { ps.lineHeightMultiple = CGFloat(mult) }
        ps.paragraphSpacing = CGFloat(paragraph.spaceAfter ?? style.spaceAfter ?? 0)
        ps.paragraphSpacingBefore = CGFloat(paragraph.spaceBefore ?? style.spaceBefore ?? 0)

        let left = CGFloat(paragraph.indent?.left ?? style.leftIndent ?? 0)
        let firstExtra = CGFloat(paragraph.indent?.firstLine ?? style.firstLineIndent ?? 0)
        let right = CGFloat(paragraph.indent?.right ?? style.rightIndent ?? 0)
        ps.headIndent = left
        ps.firstLineHeadIndent = left + firstExtra
        ps.tailIndent = right > 0 ? -right : 0      // negative == inset from the right edge

        // Always set the tab array explicitly (empty when the paragraph has no
        // custom tabs) so the reader can treat "empty" as "no custom tabs" instead
        // of inheriting NSParagraphStyle's built-in default stops.
        ps.tabStops = (paragraph.tabStops?.map(makeTab)) ?? []
        ps.defaultTabInterval = 36

        // A list item's hanging indent is derived from its nesting level and wins
        // over the style's / paragraph's own left indent (the list owns that gutter,
        // which is where the marker is drawn). The right indent still applies.
        if let list = paragraph.list {
            applyListIndent(to: ps, level: list.level)
        }
        return ps
    }

    /// Sets a list item's hanging indent for `level`: both the first line and the
    /// wrapped lines start at the content indent, leaving the gutter to its left for
    /// the marker (which the layout manager draws). Shared with the editor so an
    /// apply/indent command produces the exact geometry the load path does.
    public static func applyListIndent(to ps: NSMutableParagraphStyle, level: Int) {
        let indent = CGFloat(ListGeometry.contentIndent(level: level))
        ps.headIndent = indent
        ps.firstLineHeadIndent = indent
    }

    static func alignment(from string: String?) -> NSTextAlignment {
        switch string {
        case "center": return .center
        case "right": return .right
        case "justified": return .justified
        case "left": return .left
        default: return .natural
        }
    }

    static func alignmentString(from alignment: NSTextAlignment) -> String? {
        switch alignment {
        case .center: return "center"
        case .right: return "right"
        case .justified: return "justified"
        case .left: return "left"
        default: return nil               // .natural → omit (use the style default)
        }
    }

    private static func makeTab(_ tab: TabStopModel) -> NSTextTab {
        let loc = CGFloat(tab.pos)
        switch tab.kind {
        case .left:   return NSTextTab(textAlignment: .left, location: loc)
        case .center: return NSTextTab(textAlignment: .center, location: loc)
        case .right:  return NSTextTab(textAlignment: .right, location: loc)
        case .decimal:
            let sep = Locale.current.decimalSeparator ?? "."
            let terminators = CharacterSet(charactersIn: sep)
            return NSTextTab(textAlignment: .right, location: loc,
                             options: [.columnTerminators: terminators])
        }
    }
}
