import Foundation

enum RichTextTableColumnSizing {
    static let manualLimits = 56...384
    private static let minimum: CGFloat = 48
    private static let automaticMaximum: CGFloat = 240

    /// Cell measurements are in row order, with horizontal padding included.
    static func widths(
        measuredColumns: [[CGFloat]], availableWidth: CGFloat, manualWidths: [Int?]? = nil
    ) -> [CGFloat] {
        guard !measuredColumns.isEmpty, availableWidth.isFinite, availableWidth > 0 else { return [] }
        let preferred = measuredColumns.map { cells -> CGFloat in
            let body = cells.dropFirst().filter { $0.isFinite && $0 > 0 }.sorted()
            let header = cells.first.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
            let usualWidth = body.isEmpty ? header : max(header, body[(body.count - 1) * 2 / 3])
            let peak = max(usualWidth, body.last ?? 0)
            // A single long cell can wrap without taking the whole table width.
            return min(automaticMaximum, max(minimum, usualWidth + (peak - usualWidth) * 0.28))
        }
        let manual = preferred.indices.map { index -> CGFloat? in
            guard let manualWidths, manualWidths.indices.contains(index), let value = manualWidths[index] else { return nil }
            return CGFloat(clamp(value))
        }
        let widths = preferred.indices.map { manual[$0] ?? preferred[$0] }
        let total = widths.reduce(0, +)
        let automatic = widths.indices.filter { manual[$0] == nil }
        if total > availableWidth {
            let overflowAllowance = min(160, availableWidth * 0.30)
            let flexible = automatic.reduce(0) { $0 + widths[$1] - minimum }
            guard flexible > 0 else { return widths }
            let reduction = min(1, max(0, total - availableWidth - overflowAllowance) / flexible)
            return widths.indices.map { manual[$0] ?? (widths[$0] - (widths[$0] - minimum) * reduction) }
        }

        let weights = preferred.map { max(0, $0 - minimum - 8) }
        let weight = automatic.reduce(0) { $0 + weights[$1] }
        let extra = availableWidth - total
        let fillLimit = max(automaticMaximum, min(CGFloat(manualLimits.upperBound), availableWidth / 2))
        return widths.indices.map { index in
            if let fixed = manual[index] { return fixed }
            let share = weight > 0 ? weights[index] / weight : 1 / CGFloat(automatic.count)
            return min(fillLimit, widths[index] + extra * share)
        }
    }

    static func clamp(_ width: Int) -> Int { min(manualLimits.upperBound, max(manualLimits.lowerBound, width)) }
}

enum RichTextTableColumnWidthAction: CaseIterable {
    case widen, narrow, automatic

    func canApply(displayedWidth: CGFloat, manualWidth: Int?) -> Bool {
        switch self {
        case .widen: displayedWidth < CGFloat(RichTextTableColumnSizing.manualLimits.upperBound)
        case .narrow: displayedWidth > CGFloat(RichTextTableColumnSizing.manualLimits.lowerBound)
        case .automatic: manualWidth != nil
        }
    }

    func width(from displayedWidth: CGFloat) -> Int? {
        switch self {
        case .widen: RichTextTableColumnSizing.clamp(Int(displayedWidth.rounded()) + 24)
        case .narrow: RichTextTableColumnSizing.clamp(Int(displayedWidth.rounded()) - 24)
        case .automatic: nil
        }
    }
}

struct RichTextWrongQuestionLink: Equatable, Identifiable {
    let id: String
    let title: String

    var url: URL? { NativeRichTextWrongQuestionURL.make(for: id) }
}

struct RichTextWrongQuestionInsertion {
    private static let titleCharacterLimit = 14

    struct Span {
        let link: RichTextWrongQuestionLink
        let range: NSRange
    }

    let text: String
    let spans: [Span]
    let caret: Int

    init?(links: [RichTextWrongQuestionLink], source: String, offset: Int) {
        guard offset >= 0, offset <= source.utf16.count,
              Range(NSRange(location: offset, length: 0), in: source) != nil else { return nil }
        var seen: Set<String> = []
        let links = links.filter { !$0.title.isEmpty && $0.url != nil && seen.insert($0.id).inserted }
        guard !links.isEmpty else { return nil }
        let source = source as NSString
        var text = offset > 0 && source.character(at: offset - 1) != 10 ? "\n" : ""
        var spans: [Span] = []
        for (index, link) in links.enumerated() {
            if index > 0 { text += "\n" }
            let prefix = link.title.prefix(Self.titleCharacterLimit)
            let label = prefix.endIndex == link.title.endIndex ? link.title : String(prefix) + "…"
            spans.append(Span(link: link, range: NSRange(location: text.utf16.count, length: label.utf16.count)))
            text += label
        }
        caret = offset + text.utf16.count
        if offset < source.length, source.character(at: offset) != 10 { text += "\n" }
        self.text = text
        self.spans = spans
    }
}

struct RichTextTable: Codable, Equatable, Identifiable {
    enum Presentation: String, Codable { case flow }
    enum StructureAction: Equatable {
        case addRowAbove, addRow, removeRow, addColumnLeft, addColumn, removeColumn, moveUp, moveDown
    }

    struct Cell: Equatable {
        let row: Int
        let column: Int
    }

    struct CellSelection {
        let anchor: Cell
        var end: Cell

        var isMultiple: Bool { anchor != end }
        var rows: ClosedRange<Int> { min(anchor.row, end.row)...max(anchor.row, end.row) }
        var columns: ClosedRange<Int> { min(anchor.column, end.column)...max(anchor.column, end.column) }

        func contains(_ cell: Cell) -> Bool {
            rows.contains(cell.row) && columns.contains(cell.column)
        }
    }

    struct CellLink: Codable, Equatable {
        var row: Int
        var column: Int
        var location: Int
        let length: Int
        let recordID: String
    }

    struct CellContents: Codable, Equatable {
        let text: String
        var boldRanges: [NativeRichTextPastedBoldRange] = []
        var links: [CellLink] = []
    }

    struct CellBlock: Codable, Equatable {
        let rows: [[CellContents]]

        var plainText: String {
            if rows.count == 1, let onlyRow = rows.first, onlyRow.count == 1 {
                return onlyRow[0].text
            }
            return rows.map { row in
                row.map { cell in
                    let text = cell.text
                    guard text.contains(where: { $0.isNewline || $0 == "\t" || $0 == "\"" }) else { return text }
                    return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }.joined(separator: "\t")
            }.joined(separator: "\n")
        }
    }

    enum CellPaste: Equatable {
        case block(CellBlock, startingColumn: Int?)
        case unsupported
    }

    func externalRowPaste(html: String?, text: String?) -> CellPaste? {
        guard !isFlowchart else { return nil }
        let hasHTMLTable = html.map(NativeRichTextTablePasteParser.containsHTMLTable) == true
        if hasHTMLTable, let html,
           let tables = NativeRichTextTablePasteParser.htmlTables(in: html, allowingSingleRow: true) {
            guard tables.count == 1, let table = tables.first else { return .unsupported }
            return externalRowPaste(from: table)
        }
        if let text {
            let source = NativeRichTextTablePasteParser.normalizeLineEndings(text)
            let tables = NativeRichTextTablePasteParser.markdownTables(in: source)
            if !tables.isEmpty {
                guard tables.count == 1, let table = tables.first,
                      (source as NSString).replacingCharacters(in: table.range, with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unsupported }
                return externalRowPaste(from: table)
            }
            if let rows = NativeRichTextTablePasteParser.tabSeparatedRows(in: source) {
                return externalRowPaste(from: .init(range: NSRange(), cells: rows, boldRanges: []))
            }
            if let row = NativeRichTextTablePasteParser.singleMarkdownRow(in: source) {
                return externalRowPaste(from: row)
            }
        }
        return hasHTMLTable ? .unsupported : nil
    }

    private func externalRowPaste(from source: NativeRichTextPastedTable) -> CellPaste {
        guard let firstRow = source.cells.first else { return .unsupported }
        let matchingColumn = source.cells.count > 1 ? matchingHeaderColumn(firstRow) : nil
        let dataRow = source.hasHeader || matchingColumn != nil ? 1 : 0
        guard source.cells.count == dataRow + 1 else { return .unsupported }
        let values = source.cells[dataRow]
        guard (2...Self.maximumColumns).contains(values.count),
              values.allSatisfy({ $0.utf8.count <= Self.maximumCellBytes }) else { return .unsupported }
        let fields = values.enumerated().map { column, text in
            CellContents(text: text, boldRanges: source.boldRanges.filter { $0.row == dataRow && $0.column == column })
        }
        return .block(CellBlock(rows: [fields]), startingColumn: matchingColumn)
    }

    private func matchingHeaderColumn(_ source: [String]) -> Int? {
        guard let header = cells.first, source.count <= header.count else { return nil }
        let names = source.map { $0.filter { !$0.isWhitespace } }
        guard names.filter({ !$0.isEmpty }).count >= 2 else { return nil }
        let candidates = (0...(header.count - names.count)).filter { start in
            names.enumerated().allSatisfy { offset, name in
                header[start + offset].filter { !$0.isWhitespace } == name
            }
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    static let maximumRows = 16
    static let maximumColumns = 8
    static let maximumCellBytes = 512

    var id = UUID()
    var cells: [[String]] = Array(repeating: Array(repeating: "", count: 2), count: 2)
    var cellBoldRanges: [NativeRichTextPastedBoldRange]? = nil
    var cellLinks: [CellLink]? = nil
    var manualColumnWidths: [Int?]? = nil

    var presentation: Presentation? = nil
    var numbering: Numbering? = nil

    enum NumberingStyle: String, CaseIterable, Codable, Hashable {
        case decimal, parentheses, circled, padded

        func label(for number: Int) -> String {
            switch self {
            case .decimal: String(number)
            case .parentheses: "（\(number)）"
            case .circled:
                (1...20).contains(number)
                    ? (UnicodeScalar(0x245F + number).map { String($0) } ?? String(number))
                    : "（\(number)）"
            case .padded: number < 10 ? "0\(number)" : String(number)
            }
        }

        var preview: String { (1...3).map(label(for:)).joined(separator: self == .parentheses ? "" : "  ") }
    }

    struct Numbering: Codable, Equatable {
        var column: Int
        var style: NumberingStyle = .padded
        var skipsFirstRow = true
        var skippedRows: [Int] = []
    }

    enum NumberingAction {
        case useColumn(Int), addColumn, style(NumberingStyle), toggleFirstRow, toggleRow, remove
    }

    static func flowchart() -> RichTextTable {
        RichTextTable(presentation: .flow)
    }

    var isFlowchart: Bool { presentation == .flow }
    var rowCount: Int { cells.count }
    var columnCount: Int { cells.first?.count ?? 0 }

    func manualWidth(for column: Int) -> Int? {
        guard !isFlowchart, let manualColumnWidths, manualColumnWidths.indices.contains(column) else { return nil }
        return manualColumnWidths[column].map(RichTextTableColumnSizing.clamp)
    }

    mutating func setManualWidth(_ width: Int?, for column: Int) {
        guard !isFlowchart, (0..<columnCount).contains(column) else { return }
        var widths = (0..<columnCount).map(manualWidth(for:))
        widths[column] = width.map(RichTextTableColumnSizing.clamp)
        manualColumnWidths = widths.allSatisfy { $0 == nil } ? nil : widths
    }

    func contains(_ cell: Cell) -> Bool {
        cells.indices.contains(cell.row) && cells[cell.row].indices.contains(cell.column)
    }

    func automaticNumber(at cell: Cell) -> String? {
        guard contains(cell), !isFlowchart, let numbering, numbering.column == cell.column,
              !numbering.skipsFirstRow || cell.row != 0 else { return nil }
        guard !numbering.skippedRows.contains(cell.row) else { return "" }
        let first = numbering.skipsFirstRow ? 1 : 0
        let number = (first...cell.row).filter { !numbering.skippedRows.contains($0) }.count
        return numbering.style.label(for: number)
    }

    func canUseNumberingColumn(_ column: Int) -> Bool {
        guard !isFlowchart, (0..<columnCount).contains(column) else { return false }
        if numbering?.column == column { return true }
        let first = numbering?.skipsFirstRow == false ? 0 : 1
        return cells.indices.dropFirst(first).allSatisfy { row in
            guard let contents = contents(at: .init(row: row, column: column)), contents.links.isEmpty else { return false }
            let text = contents.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text.range(
                of: #"^(?:[0-9]+|（[0-9]+）|\([0-9]+\)|[①-⑳])$"#, options: .regularExpression
            ) != nil
        }
    }

    @discardableResult
    mutating func applyNumbering(_ action: NumberingAction, at cell: Cell) -> Cell? {
        guard !isFlowchart, contains(cell) else { return nil }
        switch action {
        case .useColumn(let column):
            guard canUseNumberingColumn(column), numbering?.column != column else { return nil }
            if numbering == nil {
                let bodyRows = cells.indices.dropFirst()
                let blanks = bodyRows.filter { cells[$0][column].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                numbering = Numbering(column: column, skippedRows: blanks.count < bodyRows.count ? blanks : [])
            } else {
                numbering?.column = column
            }
        case .addColumn:
            let previous = numbering
            guard apply(.addColumnLeft, at: .init(row: cell.row, column: 0)) != nil else { return nil }
            cells[0][0] = "序号"
            numbering = Numbering(
                column: 0, style: previous?.style ?? .padded,
                skipsFirstRow: previous?.skipsFirstRow ?? true, skippedRows: previous?.skippedRows ?? []
            )
            return Cell(row: cell.row, column: cell.column + 1)
        case .style(let style):
            guard let numbering, numbering.style != style else { return nil }
            self.numbering?.style = style
        case .toggleFirstRow:
            guard numbering != nil else { return nil }
            numbering?.skipsFirstRow.toggle()
        case .toggleRow:
            guard var numbering, cell.row != 0 || !numbering.skipsFirstRow else { return nil }
            if let index = numbering.skippedRows.firstIndex(of: cell.row) {
                numbering.skippedRows.remove(at: index)
            } else {
                numbering.skippedRows.append(cell.row)
                numbering.skippedRows.sort()
            }
            self.numbering = numbering
        case .remove:
            guard numbering != nil else { return nil }
            numbering = nil
        }
        return cell
    }

    func contents(at cell: Cell) -> CellContents? {
        guard contains(cell) else { return nil }
        if let number = automaticNumber(at: cell) { return CellContents(text: number) }
        return CellContents(
            text: cells[cell.row][cell.column],
            boldRanges: (cellBoldRanges ?? []).filter { $0.row == cell.row && $0.column == cell.column },
            links: (cellLinks ?? []).filter { $0.row == cell.row && $0.column == cell.column }
        )
    }

    @discardableResult
    mutating func replaceContents(at cell: Cell, with contents: CellContents) -> Bool {
        guard assignContents(at: cell, with: contents) else { return false }
        normalizeBoldRanges()
        normalizeCellLinks()
        return true
    }

    private mutating func assignContents(at cell: Cell, with contents: CellContents) -> Bool {
        guard contains(cell), automaticNumber(at: cell) == nil,
              contents.text.utf8.count <= Self.maximumCellBytes else { return false }
        cells[cell.row][cell.column] = contents.text
        cellBoldRanges = (cellBoldRanges ?? []).filter { $0.row != cell.row || $0.column != cell.column }
            + contents.boldRanges.map {
                NativeRichTextPastedBoldRange(row: cell.row, column: cell.column, location: $0.location, length: $0.length)
            }
        cellLinks = (cellLinks ?? []).filter { $0.row != cell.row || $0.column != cell.column }
            + contents.links.map {
                CellLink(row: cell.row, column: cell.column, location: $0.location, length: $0.length, recordID: $0.recordID)
            }
        return true
    }

    func contents(in selection: CellSelection) -> CellBlock? {
        guard !isFlowchart, contains(selection.anchor), contains(selection.end) else { return nil }
        var result: [[CellContents]] = []
        for row in selection.rows {
            var fields: [CellContents] = []
            for column in selection.columns {
                guard let contents = contents(at: Cell(row: row, column: column)) else { return nil }
                fields.append(contents)
            }
            result.append(fields)
        }
        return CellBlock(rows: result)
    }

    mutating func replaceContents(in selection: CellSelection, with block: CellBlock) -> Bool {
        let rowCount = block.rows.count
        guard !isFlowchart, contains(selection.anchor), contains(selection.end),
              let columnCount = block.rows.first?.count,
              (1...Self.maximumRows).contains(rowCount), (1...Self.maximumColumns).contains(columnCount),
              !selection.isMultiple || (rowCount == selection.rows.count && columnCount == selection.columns.count) else {
            return false
        }
        var updated = self
        var wroteContents = false
        for (row, contents) in block.rows.enumerated() {
            guard contents.count == columnCount else { return false }
            for (column, value) in contents.enumerated() {
                let destination = Cell(row: selection.rows.lowerBound + row, column: selection.columns.lowerBound + column)
                guard updated.contains(destination) else { return false }
                if updated.automaticNumber(at: destination) != nil { continue }
                guard updated.assignContents(at: destination, with: value) else { return false }
                wroteContents = true
            }
        }
        guard wroteContents else { return false }
        updated.normalizeBoldRanges()
        updated.normalizeCellLinks()
        self = updated
        return true
    }

    @discardableResult
    mutating func clear(_ selection: CellSelection) -> Bool {
        guard !isFlowchart, contains(selection.anchor), contains(selection.end) else { return false }
        var changed = false
        for row in cells.indices {
            for column in cells[row].indices where selection.contains(Cell(row: row, column: column)) {
                guard automaticNumber(at: .init(row: row, column: column)) == nil,
                      !cells[row][column].isEmpty else { continue }
                cells[row][column] = ""
                changed = true
            }
        }
        guard changed else { return false }
        normalizeBoldRanges()
        normalizeCellLinks()
        return true
    }

    mutating func toggleBold(at cell: Cell, selection: NSRange) -> Bool {
        guard !isFlowchart, var contents = contents(at: cell) else { return false }
        let length = contents.text.utf16.count
        let range = selection.length == 0 ? NSRange(location: 0, length: length) : selection
        guard range.length > 0, Range(range, in: contents.text) != nil else { return false }
        let indices = IndexSet(integersIn: range.location..<NSMaxRange(range))
        var bold = IndexSet()
        for span in contents.boldRanges {
            bold.insert(integersIn: span.location..<(span.location + span.length))
        }
        if bold.isSuperset(of: indices) {
            bold.subtract(indices)
        } else {
            bold.formUnion(indices)
        }
        contents.boldRanges = bold.rangeView.map {
            NativeRichTextPastedBoldRange(row: cell.row, column: cell.column, location: $0.lowerBound, length: $0.count)
        }
        return replaceContents(at: cell, with: contents)
    }

    func numberedContents(at cell: Cell, selection: NSRange) -> CellContents? {
        guard !isFlowchart, let contents = contents(at: cell), !contents.text.isEmpty else { return nil }
        let source = contents.text as NSString
        var prefixes: [NSRange] = []
        var location = 0
        while location < source.length {
            let line = source.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            guard selection.length == 0 || NSIntersectionRange(selection, line).length > 0 else { continue }
            let text = source.substring(with: line) as NSString
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let prefix = text.range(of: "^[0-9]+[.、][ \t]+", options: .regularExpression)
            prefixes.append(NSRange(location: line.location, length: prefix.location == 0 ? prefix.length : 0))
        }
        guard !prefixes.isEmpty else { return nil }
        let removesNumbers = prefixes.allSatisfy { $0.length > 0 }
        let boldKey = NSAttributedString.Key("CellBold")
        let linkKey = NSAttributedString.Key("CellLinkIndex")
        let value = NSMutableAttributedString(string: contents.text)
        for bold in contents.boldRanges {
            value.addAttribute(boldKey, value: true, range: NSRange(location: bold.location, length: bold.length))
        }
        for (index, link) in contents.links.enumerated() {
            value.addAttribute(linkKey, value: index, range: NSRange(location: link.location, length: link.length))
        }
        for (index, prefix) in prefixes.enumerated().reversed() {
            let number = removesNumbers ? "" : "\(index + 1). "
            value.replaceCharacters(in: prefix, with: NSAttributedString(string: number))
        }

        let all = NSRange(location: 0, length: value.length)
        var result = CellContents(text: value.string)
        value.enumerateAttribute(boldKey, in: all) { attribute, range, _ in
            guard attribute != nil else { return }
            result.boldRanges.append(.init(row: cell.row, column: cell.column, location: range.location, length: range.length))
        }
        value.enumerateAttribute(linkKey, in: all) { attribute, range, _ in
            guard let index = attribute as? Int, contents.links.indices.contains(index) else { return }
            result.links.append(.init(row: cell.row, column: cell.column, location: range.location, length: range.length,
                                      recordID: contents.links[index].recordID))
        }
        return result
    }

    func plainText() -> String {
        if isFlowchart {
            return cells.enumerated().map { index, row in
                let title = row.first.flatMap { $0.isEmpty ? nil : $0 } ?? "步骤 \(index + 1)"
                let detail = row.dropFirst().first ?? ""
                return detail.isEmpty ? title : title + "\n" + detail
            }.joined(separator: "\n\n")
        }
        return cells.enumerated().map { row, fields in
            fields.enumerated().map { column, text in
                automaticNumber(at: .init(row: row, column: column)) ?? text
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    mutating func replaceText(at cell: Cell, with text: String) {
        guard contains(cell), automaticNumber(at: cell) == nil, cells[cell.row][cell.column] != text else { return }
        let old = cells[cell.row][cell.column] as NSString
        let new = text as NSString
        var prefix = 0
        let common = min(old.length, new.length)
        while prefix < common, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < common - prefix,
              old.character(at: old.length - suffix - 1) == new.character(at: new.length - suffix - 1) { suffix += 1 }
        cells[cell.row][cell.column] = text
        cellBoldRanges = cellBoldRanges?.compactMap { range in
            guard range.row == cell.row, range.column == cell.column else { return range }
            if range.location <= prefix, range.length <= prefix - range.location { return range }
            if range.location >= old.length - suffix {
                return NativeRichTextPastedBoldRange(
                    row: range.row, column: range.column,
                    location: range.location + new.length - old.length, length: range.length
                )
            }
            return nil
        }
        cellLinks = Self.remappedLinks(
            cellLinks,
            in: cell,
            replacing: NSRange(location: prefix, length: old.length - prefix - suffix),
            delta: new.length - old.length
        )
        normalizeBoldRanges()
        normalizeCellLinks()
    }

    mutating func insertWrongQuestionLinks(
        _ links: [RichTextWrongQuestionLink], at cell: Cell, offset: Int
    ) -> Int? {
        guard contains(cell), !isFlowchart, automaticNumber(at: cell) == nil else { return nil }
        let text = cells[cell.row][cell.column]
        let previousLinks = cellLinks
        let existing = previousLinks?.first {
            $0.row == cell.row && $0.column == cell.column
                && $0.location < offset && offset - $0.location < $0.length
        }
        let insertionOffset = existing.map { $0.location + $0.length } ?? offset
        guard let insertion = RichTextWrongQuestionInsertion(links: links, source: text, offset: insertionOffset) else { return nil }
        let range = NSRange(location: insertionOffset, length: 0)
        let updated = (text as NSString).replacingCharacters(in: range, with: insertion.text)
        guard updated.utf8.count <= Self.maximumCellBytes else { return nil }
        replaceText(at: cell, with: updated)
        cellLinks = (Self.remappedLinks(previousLinks, in: cell, replacing: range, delta: insertion.text.utf16.count) ?? [])
            + insertion.spans.map { span in
                CellLink(row: cell.row, column: cell.column, location: insertionOffset + span.range.location,
                         length: span.range.length, recordID: span.link.id)
            }
        normalizeCellLinks()
        return insertion.caret
    }

    private static func remappedLinks(
        _ links: [CellLink]?, in cell: Cell, replacing range: NSRange, delta: Int
    ) -> [CellLink]? {
        let updated = links?.compactMap { link -> CellLink? in
            guard link.row == cell.row, link.column == cell.column else { return link }
            if link.location <= range.location, link.length <= range.location - link.location { return link }
            guard link.location >= NSMaxRange(range) else { return nil }
            var shifted = link
            shifted.location += delta
            return shifted
        }
        return updated?.isEmpty == true ? nil : updated
    }

    func canApply(_ action: StructureAction, at cell: Cell) -> Bool {
        guard contains(cell) else { return false }
        switch action {
        case .addRowAbove: return !isFlowchart && rowCount < Self.maximumRows
        case .addRow: return rowCount < Self.maximumRows
        case .removeRow: return rowCount > 1
        case .addColumnLeft, .addColumn: return !isFlowchart && columnCount < Self.maximumColumns
        case .removeColumn: return !isFlowchart && columnCount > 1
        case .moveUp: return cell.row > (numbering?.skipsFirstRow == true ? 1 : 0)
        case .moveDown: return cell.row + 1 < rowCount && (cell.row > 0 || numbering?.skipsFirstRow != true)
        }
    }

    mutating func apply(_ action: StructureAction, at cell: Cell) -> Cell? {
        guard canApply(action, at: cell) else { return nil }
        var rows = cells.indices.map(Optional.some)
        var columns = (0..<columnCount).map(Optional.some)
        var row = cell.row
        var column = cell.column
        switch action {
        case .addRowAbove: rows.insert(nil, at: row)
        case .addRow: row += 1; rows.insert(nil, at: row)
        case .removeRow: rows.remove(at: row); row = min(row, rows.count - 1)
        case .addColumnLeft: columns.insert(nil, at: column)
        case .addColumn: column += 1; columns.insert(nil, at: column)
        case .removeColumn: columns.remove(at: column); column = min(column, columns.count - 1)
        case .moveUp: row -= 1; rows.swapAt(cell.row, row)
        case .moveDown: row += 1; rows.swapAt(cell.row, row)
        }

        let previousCells = cells
        let widths = columns.map { $0.flatMap(manualWidth(for:)) }
        manualColumnWidths = widths.allSatisfy { $0 == nil } ? nil : widths
        if var numbering {
            if let column = columns.firstIndex(of: numbering.column) {
                numbering.column = column
                let skippedRows = numbering.skippedRows
                numbering.skippedRows = rows.enumerated().compactMap { newRow, oldRow in
                    guard let oldRow, skippedRows.contains(oldRow) else { return nil }
                    return newRow
                }
                self.numbering = numbering
            } else {
                self.numbering = nil
            }
        }
        cells = rows.map { oldRow in
            columns.map { oldColumn in
                guard let oldRow, let oldColumn, previousCells[oldRow].indices.contains(oldColumn) else { return "" }
                return previousCells[oldRow][oldColumn]
            }
        }
        cellBoldRanges = cellBoldRanges?.compactMap { range in
            guard let row = rows.firstIndex(of: range.row),
                  let column = columns.firstIndex(of: range.column) else { return nil }
            return NativeRichTextPastedBoldRange(row: row, column: column, location: range.location, length: range.length)
        }
        cellLinks = cellLinks?.compactMap { link in
            guard let row = rows.firstIndex(of: link.row),
                  let column = columns.firstIndex(of: link.column) else { return nil }
            return CellLink(row: row, column: column, location: link.location, length: link.length, recordID: link.recordID)
        }
        normalizeCellLinks()
        return Cell(row: row, column: column)
    }

    mutating func normalizeCellLinks() {
        guard let cellLinks else { return }
        let valid = cellLinks.filter { link in
            let cell = Cell(row: link.row, column: link.column)
            guard contains(cell), link.location >= 0, link.length > 0,
                  NativeRichTextWrongQuestionURL.make(for: link.recordID) != nil else { return false }
            let text = cells[cell.row][cell.column]
            guard link.location <= text.utf16.count,
                  link.length <= text.utf16.count - link.location else { return false }
            return Range(NSRange(location: link.location, length: link.length), in: text) != nil
        }
        self.cellLinks = valid.isEmpty ? nil : valid
    }

    mutating func normalizeBoldRanges() {
        let source = cellBoldRanges ?? []
        cellBoldRanges = source.filter { range in
            guard cells.indices.contains(range.row), cells[range.row].indices.contains(range.column), range.length > 0 else { return false }
            let cell = cells[range.row][range.column] as NSString
            guard range.location >= 0,
                  range.location <= cell.length,
                  range.length <= cell.length - range.location else { return false }
            let end = range.location + range.length
            if range.location > 0, range.location < cell.length,
               (0xDC00...0xDFFF).contains(cell.character(at: range.location)),
               (0xD800...0xDBFF).contains(cell.character(at: range.location - 1)) { return false }
            if end > 0, end < cell.length,
               (0xDC00...0xDFFF).contains(cell.character(at: end)),
               (0xD800...0xDBFF).contains(cell.character(at: end - 1)) { return false }
            return true
        }
    }
}
