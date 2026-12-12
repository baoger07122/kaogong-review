import Foundation

@main
enum NativeRichTextNoteBehavior {
    static func main() throws {
        verifyInlineHTMLRoundTripKeepsMixedStyles()
        verifyInlineHTMLTextEscapingAndColor()
        verifyAppExportedNoteRemainsEditable()
        verifyCSSDerivedBoldAndMissingCSSSafety()
        try verifyTableCellBoldRangesRoundTrip()
        verifyTableStructureEditsRemapFormatting()
        try verifyWholeCellTransferAndDirectionalInsertion()
        verifyCellSelectionAndFormatting()
        try verifyCellRangeTransfer()
        verifyExternalTableRowPaste()
        verifyTableWidthFavorsBodyText()
        try verifyManualTableWidthsSurviveStructuralEdits()
        try verifyAutomaticTableNumbering()
        verifyLinkPasteInput()
        verifyWrongQuestionLinkLabels()
        try verifyFlowchartRoundTrip()
        verifyDefaultAndExplicitParagraphSpacing()
        verifyParagraphIndentRoundTripMetadata()
        verifyVersionedParagraphLayoutMetadata()
        verifyNoteBlockMetadataRoundTrip()
        verifyPastedParagraphSpacingPolicy()
        verifyExactParagraphPairing()
        verifyListHTMLRecovery()
        verifyLegacyAutomaticSpacingCleanup()
    }

    private static func verifyCellSelectionAndFormatting() {
        let first = RichTextTable.Cell(row: 0, column: 0)
        let linked = RichTextTable.Cell(row: 1, column: 1)
        let outside = RichTextTable.Cell(row: 1, column: 2)
        var table = RichTextTable(cells: [["甲", "乙", "丙"], ["丁", "错题🙂\n\n说明", "链接"]])
        table.setManualWidth(180, for: 1)
        table.cellLinks = [
            .init(row: 1, column: 1, location: 0, length: 2, recordID: "inside"),
            .init(row: 1, column: 2, location: 0, length: 2, recordID: "outside")
        ]
        let emoji = NSRange(location: 2, length: 2)
        let link = NSRange(location: 0, length: 2)
        precondition(table.toggleBold(at: linked, selection: emoji))
        precondition(table.toggleBold(at: linked, selection: link))
        precondition(table.toggleBold(at: linked, selection: emoji))
        let formatted = table.contents(at: linked)!
        precondition(formatted.boldRanges.count == 1 && formatted.boldRanges.first?.length == 2)
        precondition(formatted.links.first?.location == 0)
        let numbered = table.numberedContents(at: linked, selection: NSRange(location: 0, length: 0))!
        precondition(numbered.text == "1. 错题🙂\n\n2. 说明")
        precondition(numbered.boldRanges.first?.location == 3 && numbered.links.first?.location == 3)
        precondition(table.replaceContents(at: linked, with: numbered))
        precondition(table.numberedContents(at: linked, selection: NSRange(location: 0, length: 0)) == formatted)

        let selection = RichTextTable.CellSelection(anchor: linked, end: first)
        precondition(selection.isMultiple && selection.contains(first) && !selection.contains(outside))
        precondition(table.clear(selection))
        precondition(table.cells == [["", "", "丙"], ["", "", "链接"]])
        precondition(table.manualWidth(for: 1) == 180)
        precondition(table.cellBoldRanges?.isEmpty == true)
        precondition(table.cellLinks?.map(\.recordID) == ["outside"])
        precondition(!table.clear(selection))
        precondition(table.clear(.init(anchor: outside, end: outside)))
        precondition(table.contents(at: outside)?.text == "" && table.cellLinks == nil)
    }

    private static func verifyCellRangeTransfer() throws {
        let top = RichTextTable.Cell(row: 0, column: 0)
        let bottom = RichTextTable.Cell(row: 1, column: 1)
        let reversed = RichTextTable.CellSelection(anchor: bottom, end: top)
        var source = RichTextTable(cells: [["甲🙂\n\"乙\"", "", "保留"], ["下", "右", "保留"]])
        source.cellBoldRanges = [.init(row: 0, column: 0, location: 0, length: 3)]
        source.cellLinks = [.init(row: 0, column: 0, location: 0, length: 3, recordID: "error-range")]
        let block = source.contents(in: reversed)!
        precondition(block.rows.map { $0.map(\.text) } == [["甲🙂\n\"乙\"", ""], ["下", "右"]])
        precondition(block.plainText == "\"甲🙂\n\"\"乙\"\"\"\t\n下\t右")
        let decoded = try JSONDecoder().decode(RichTextTable.CellBlock.self, from: JSONEncoder().encode(block))
        precondition(source.clear(reversed))
        precondition(source.cells == [["", "", "保留"], ["", "", "保留"]])
        precondition(source.cellBoldRanges?.isEmpty == true && source.cellLinks == nil)

        var destination = RichTextTable(cells: Array(repeating: Array(repeating: "旧", count: 3), count: 3))
        destination.setManualWidth(160, for: 1)
        precondition(destination.replaceContents(in: .init(anchor: bottom, end: bottom), with: decoded))
        precondition(destination.cells == [["旧", "旧", "旧"], ["旧", "甲🙂\n\"乙\"", ""], ["旧", "下", "右"]])
        let pasted = destination.contents(at: bottom)!
        precondition(pasted.boldRanges.first?.row == 1 && pasted.boldRanges.first?.column == 1)
        precondition(pasted.links.first?.row == 1 && pasted.links.first?.column == 1)
        precondition(pasted.links.first?.recordID == "error-range")
        precondition(destination.manualWidth(for: 1) == 160)

        let saved = destination
        let edge = RichTextTable.Cell(row: 2, column: 2)
        precondition(!destination.replaceContents(in: .init(anchor: edge, end: edge), with: decoded))
        let mismatched = RichTextTable.CellSelection(anchor: top, end: .init(row: 2, column: 1))
        precondition(!destination.replaceContents(in: mismatched, with: decoded))
        let tooLong = RichTextTable.CellContents(text: String(repeating: "甲", count: RichTextTable.maximumCellBytes))
        let invalid = RichTextTable.CellBlock(rows: [[.init(text: "应保留原值"), tooLong]])
        precondition(!destination.replaceContents(in: .init(anchor: top, end: top), with: invalid))
        precondition(destination == saved)
        precondition(destination.replaceContents(in: reversed, with: decoded))
        precondition(destination.cells[0][0] == decoded.rows[0][0].text && destination.cells[0][1].isEmpty)
    }

    private static func verifyExternalTableRowPaste() {
        var table = RichTextTable(cells: [
            ["序号", "易错问题", "简单描述", "实际错误表现", "作答提醒", "错题链接"],
            ["04", "原问题", "", "", "", ""],
            ["05", "", "", "", "", "原链接"]
        ])
        table.cellLinks = [.init(row: 2, column: 5, location: 0, length: 3, recordID: "existing")]
        let target = RichTextTable.Cell(row: 2, column: 1)
        let text = "跨图表找数错误\t解读  数据\t\"首行\n次行，含\"\"引号\"\"\"\t核对数据名称"
        guard case let .block(block, column)? = table.externalRowPaste(html: nil, text: text) else {
            preconditionFailure("four TSV fields must form one row")
        }
        precondition(column == nil)
        precondition(table.replaceContents(in: .init(anchor: target, end: target), with: block))
        precondition(table.cells[1][1] == "原问题")
        precondition(table.cells[2] == ["05", "跨图表找数错误", "解读  数据", "首行\n次行，含\"引号\"", "核对数据名称", "原链接"])
        precondition(table.cellLinks?.first?.recordID == "existing")

        let headedTSV = "序号\t易错问题\t简单描述\t实际错误表现\t作答提醒\r\n05\t跨图表找数错误\t描述\t表现\t\r\n"
        guard case let .block(headed, alignedColumn)? = table.externalRowPaste(html: nil, text: headedTSV) else {
            preconditionFailure("a matching pasted header is used for alignment")
        }
        precondition(alignedColumn == 0 && headed.rows.count == 1 && headed.rows[0].count == 5)
        precondition(headed.rows[0].last?.text == "")
        _ = table.applyNumbering(.useColumn(0), at: target)
        let firstCell = RichTextTable.Cell(row: 2, column: 0)
        precondition(table.replaceContents(in: .init(anchor: firstCell, end: firstCell), with: headed))
        precondition(table.contents(at: firstCell)?.text == "02" && table.cells[2][0] == "05")
        precondition(table.cellLinks?.first?.recordID == "existing")

        let html = "<table><tr><th>易错问题</th><th>简单描述</th></tr><tr><td><b>重点</b></td><td>正文</td></tr></table>"
        guard case let .block(fromHTML, htmlColumn)? = table.externalRowPaste(html: html, text: nil) else {
            preconditionFailure("HTML headers and cell formatting must survive parsing")
        }
        precondition(htmlColumn == 1 && fromHTML.rows[0][0].text == "重点")
        precondition(fromHTML.rows[0][0].boldRanges.first?.length == 2)
        let htmlRow = "<table><tr><td>左</td><td>右</td></tr></table>"
        precondition(table.externalRowPaste(html: htmlRow, text: nil) == .block(
            .init(rows: [[.init(text: "左"), .init(text: "右")]]), startingColumn: nil
        ))
        let markdown = "| 易错问题 | 简单描述 |\n| --- | --- |\n| **重点** | 正文 |"
        precondition(table.externalRowPaste(html: nil, text: markdown) == .block(fromHTML, startingColumn: 1))
        precondition(table.externalRowPaste(html: nil, text: "甲\t乙\n丙\t丁") == .unsupported)
        precondition(table.externalRowPaste(html: nil, text: "普通文字\n另一个段落") == nil)
        let before = table
        let lastCell = RichTextTable.Cell(row: 2, column: 5)
        precondition(!table.replaceContents(in: .init(anchor: lastCell, end: lastCell), with: block))
        precondition(table == before)
    }

    private static func verifyLinkPasteInput() {
        let first = NativeRichTextWrongQuestionURL.make(for: "legacy/甲")!.absoluteString
        let second = NativeRichTextWrongQuestionURL.make(for: "error-42")!.absoluteString
        precondition(NativeRichTextLinkInput.wrongQuestionIDs("  \(first)\r\n\(second)\n\(first)  ") == ["legacy/甲", "error-42"])
        precondition(NativeRichTextLinkInput.wrongQuestionIDs("\(first)\nhttps://example.com") == nil)
        precondition(NativeRichTextLinkInput.wrongQuestionIDs("\(first)?extra=1") == nil)
        let overflow = Array(repeating: second, count: NativeRichTextLinkInput.maximumWrongQuestionLinks + 1)
        precondition(NativeRichTextLinkInput.wrongQuestionIDs(overflow.joined(separator: "\n")) == nil)
        let longAddress = "https://example.com/" + String(repeating: "x", count: NativeRichTextLinkInput.maximumPasteBytes)
        precondition(NativeRichTextLinkInput.url(longAddress) == nil)
        precondition(NativeRichTextLinkInput.url("https://") == nil)
        precondition(NativeRichTextLinkInput.url("https://example.com/\nhttps://example.org") == nil)
        precondition(NativeRichTextLinkInput.url("javascript:alert(1)") == nil)
        precondition(NativeRichTextLinkInput.url("  https://example.com/?q=4%2F5 \n")?.host == "example.com")
        precondition(NativeRichTextLinkInput.url(first)?.scheme == "kaogong-review")
    }

    private static func verifyWrongQuestionLinkLabels() {
        let prefix = String(repeating: "甲", count: 13) + "👩‍💻"
        let long = RichTextWrongQuestionLink(id: "error-long", title: prefix + "余下题干")
        let exact = RichTextWrongQuestionLink(id: "error-exact", title: prefix)
        let short = RichTextWrongQuestionLink(id: "error-short", title: "查看错题")
        let labels = [prefix + "…", prefix, short.title]
        let links = [long, exact, short]
        let offset = "已有🙂".utf16.count
        let insertion = RichTextWrongQuestionInsertion(links: links, source: "已有🙂后文", offset: offset)!
        precondition(insertion.text == "\n" + labels.joined(separator: "\n") + "\n")
        precondition(insertion.spans.map { (insertion.text as NSString).substring(with: $0.range) } == labels)
        precondition(insertion.spans.map { $0.link.id } == links.map(\.id))

        var table = RichTextTable(cells: [["已有🙂后文"]])
        let cell = RichTextTable.Cell(row: 0, column: 0)
        let caret = table.insertWrongQuestionLinks(links, at: cell, offset: offset)
        let contents = table.contents(at: cell)!
        precondition(contents.text == "已有🙂" + insertion.text + "后文")
        precondition(caret == offset + insertion.text.utf16.count - 1)
        precondition(contents.links.map(\.recordID) == links.map(\.id))
        precondition(contents.links.map {
            (contents.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length))
        } == labels)
    }

    private static func verifyWholeCellTransferAndDirectionalInsertion() throws {
        let source = RichTextTable.Cell(row: 0, column: 0)
        let destination = RichTextTable.Cell(row: 0, column: 1)
        let text = "第一行🙂\n错题"
        var table = RichTextTable(cells: [[text, "旧内容"], ["第二行", "普通文字"]])
        table.cellBoldRanges = [.init(row: 0, column: 0, location: 0, length: 3)]
        table.cellLinks = [.init(row: 0, column: 0, location: "第一行🙂\n".utf16.count, length: 2, recordID: "error-42")]
        let clipboard = try JSONEncoder().encode(table.contents(at: source)!)
        let restored = try JSONDecoder().decode(RichTextTable.CellContents.self, from: clipboard)
        precondition(table.replaceContents(at: destination, with: restored))
        precondition(table.contents(at: destination)?.text == text)
        precondition(table.contents(at: destination)?.boldRanges.first?.column == 1)
        precondition(table.contents(at: destination)?.links.first?.recordID == "error-42")
        precondition(!table.replaceContents(at: destination, with: .init(text: String(repeating: "字", count: 200))))
        precondition(table.contents(at: destination)?.text == text)
        precondition(table.replaceContents(at: source, with: .init(text: "")))
        precondition(table.contents(at: source) == RichTextTable.CellContents(text: ""))

        precondition(table.apply(.addRowAbove, at: destination) == destination)
        let below = RichTextTable.Cell(row: 1, column: 1)
        precondition(table.apply(.addColumnLeft, at: below) == below)
        let moved = RichTextTable.Cell(row: 1, column: 2)
        precondition(table.apply(.addRow, at: moved) == RichTextTable.Cell(row: 2, column: 2))
        precondition(table.apply(.addColumn, at: moved) == RichTextTable.Cell(row: 1, column: 3))
        precondition(table.contents(at: moved)?.text == text)
        precondition(table.contents(at: moved)?.boldRanges == [.init(row: 1, column: 2, location: 0, length: 3)])
        precondition(table.contents(at: moved)?.links == [.init(row: 1, column: 2, location: 6, length: 2, recordID: "error-42")])
        precondition(table.contents(at: below)?.text == "")
        precondition(!RichTextTable.flowchart().canApply(.addRowAbove, at: source))
        precondition(!RichTextTable.flowchart().canApply(.addColumnLeft, at: source))
    }

    private static func verifyTableWidthFavorsBodyText() {
        let note: [[CGFloat]] = [[42, 21, 21], [70, 111, 170, 174], [70, 281, 338, 395], [42, 0, 0]]
        let windowWidths: [CGFloat] = [160, 324, 740]
        for width in windowWidths {
            let columns = RichTextTableColumnSizing.widths(measuredColumns: note, availableWidth: width)
            precondition(columns[0] == columns[3] && columns[0] == 48)
            precondition(columns[2] >= columns[1] && columns[1] > columns[0])
            let maximum = width > 480 ? min(384, width / 2) : 240
            precondition(columns.allSatisfy { $0 >= 48 && $0 <= maximum })
            let total = columns.reduce(0, +)
            precondition(total <= width + min(160, width * 0.3) + 0.01)
            if width < 400 { precondition(total > width) }
        }
        let uneven: [[CGFloat]] = [[36, 59, 63, 64, 300], [48, 150, 160, 170, 180]]
        let columns = RichTextTableColumnSizing.widths(measuredColumns: uneven, availableWidth: 480)
        precondition(columns[1] > columns[0], "one unusually long cell should not outweigh a text-heavy column")
        precondition(RichTextTableColumnSizing.widths(measuredColumns: [[0], [0]], availableWidth: 240) == [120, 120])
        let narrowWindow = RichTextTableColumnSizing.widths(measuredColumns: [[0], [240], [240]], availableWidth: 160,
                                                           manualWidths: [nil, 320, 140])
        precondition(narrowWindow == [48, 320, 140], "manual widths and the automatic minimum survive a narrow window")
        let numerousColumns = RichTextTableColumnSizing.widths(measuredColumns: Array(repeating: [0], count: 8), availableWidth: 240)
        precondition(numerousColumns == Array(repeating: 48, count: 8))
    }

    private static func verifyManualTableWidthsSurviveStructuralEdits() throws {
        let original = Data(#"{"id":"8AF57E69-6B01-4499-A460-0B8B059E3228","cells":[["序号","说明"],["1","正文"]]}"#.utf8)
        var table = try JSONDecoder().decode(RichTextTable.self, from: original)
        precondition(table.manualColumnWidths == nil)
        table.setManualWidth(90, for: 0)
        table.setManualWidth(RichTextTableColumnWidthAction.widen.width(from: 220), for: 1)
        table = try JSONDecoder().decode(RichTextTable.self, from: JSONEncoder().encode(table))
        precondition(table.manualWidth(for: 0) == 90 && table.manualWidth(for: 1) == 244)

        let content = RichTextTable.Cell(row: 1, column: 1)
        precondition(table.apply(.addColumnLeft, at: content) == content)
        precondition(table.manualWidth(for: 1) == nil && table.manualWidth(for: 2) == 244)
        precondition(table.cells[1][2] == "正文")
        precondition(table.apply(.addRowAbove, at: content) == content)
        precondition(table.manualWidth(for: 2) == 244)
        precondition(table.apply(.removeColumn, at: .init(row: 0, column: 0)) != nil)
        precondition(table.manualWidth(for: 0) == nil && table.manualWidth(for: 1) == 244)

        let reset = RichTextTableColumnWidthAction.automatic
        table.setManualWidth(reset.width(from: 244), for: 1)
        precondition(table.manualColumnWidths == nil)
        precondition(!reset.canApply(displayedWidth: 244, manualWidth: nil))
        precondition(RichTextTableColumnWidthAction.narrow.width(from: 57) == 56)
        precondition(RichTextTableColumnWidthAction.widen.width(from: 380) == 384)
    }

    private static func verifyReadableErrorNoteSpacing() {
        let policy = NativeRichTextNoteParagraphHTMLPolicy.self
        precondition(policy.readableLineSpacing(1) == 3)
        precondition(policy.readableLineSpacing(6) == 6)
        precondition(policy.readableLineSpacing(30) == 7)
        precondition(policy.readableGap(after: .body, before: .body, sourceAfter: 0, sourceBefore: 4) == 13)
        precondition(policy.readableGap(after: .body, before: .body, sourceAfter: 16, sourceBefore: 0) == 14)
        precondition(policy.readableGap(after: .body, before: .heading, sourceAfter: 17, sourceBefore: 9) == 17)
        precondition(policy.readableGap(after: .heading, before: .body, sourceAfter: 0, sourceBefore: 0) == 10)
        precondition(policy.readableGap(after: .table, before: .body, sourceAfter: 0, sourceBefore: 0) == 12)
        precondition(policy.readableGap(after: .list, before: .list, sourceAfter: 6, sourceBefore: 0) == 6)
        precondition(policy.readableGap(after: .list, before: .body, sourceAfter: 6, sourceBefore: 0) == 12)
        precondition(policy.readableGap(after: .body, before: .quote, sourceAfter: 16, sourceBefore: 12) == 8)
        precondition(policy.readableGap(after: .quote, before: .quote, sourceAfter: 16, sourceBefore: 2) == 6)
        precondition(policy.readableGap(after: .body, before: .callout, sourceAfter: 16, sourceBefore: 32) == 14)
        precondition(policy.readableGap(after: .callout, before: .callout, sourceAfter: 32, sourceBefore: 32) == 22)
        precondition(policy.readableGap(after: .blank, before: .callout, sourceAfter: 16, sourceBefore: 32) == 0)
        precondition(policy.readableGap(after: .body, before: .blank, sourceAfter: 18, sourceBefore: 9) == 0)
        precondition(policy.readableGap(after: .protectedBlock, before: .body, sourceAfter: 32, sourceBefore: 0) == nil)
        precondition(policy.readableGap(after: .body, before: .body, sourceAfter: 42, sourceBefore: 12) == 14)

        let html = #"<p style="line-height: 32px">A</p><p style="line-height: 1.5">B</p><p style="line-height: 150%">C</p>"#
        let heights = policy.metadata(in: html).map(\.cssLineHeight)
        precondition(heights == [.points(24), .multiplier(1.5), .multiplier(1.5)])
        precondition(heights[0]?.extraSpacing(fontSize: 16, fontLineHeight: 19) == 5)
    }

    private static func verifyInlineHTMLRoundTripKeepsMixedStyles() {
        let html = NativeRichTextNoteInlineHTMLPolicy.applying(
            NativeRichTextNoteInlineHTMLStyle(bold: true, italic: true, underlined: true, fontSize: 18, link: "https://example.com/a?x=1&y=2"),
            to: "加粗文字"
        )
        precondition(html.contains("<strong>"), "bold runs must have a self-contained strong tag")
        precondition(html.contains("<em>"), "italic runs must remain explicit")
        precondition(html.contains("<u>"), "underline runs must remain explicit")
        precondition(html.contains("font-size: 18.0pt"), "heading-sized runs must preserve their point size")
        precondition(html.contains("&amp;"), "link attributes must be escaped safely")

        let linkedHTML = NativeRichTextNoteInlineHTMLPolicy.applying(
            NativeRichTextNoteInlineHTMLStyle(bold: true, link: "https://example.com/a?x=1&y=2"),
            to: "链接粗体"
        )
        precondition(linkedHTML.contains("href=\"https://example.com/a?x=1&amp;y=2\""))
        guard let linkedRuns = NativeRichTextFallbackParser.parseForEditing(linkedHTML),
              case let .styledText(_, linkedStyle)? = linkedRuns.first else {
            preconditionFailure("the editor's HTTPS links must remain editable")
        }
        precondition(linkedStyle.link?.absoluteString == "https://example.com/a?x=1&y=2")
        precondition(linkedStyle.contains(.bold))
        precondition(NativeRichTextFallbackParser.parseForEditing("<a href=\"javascript:alert(1)\">链接</a>") == nil)

        let unlinkedHTML = NativeRichTextNoteInlineHTMLPolicy.applying(
            NativeRichTextNoteInlineHTMLStyle(bold: true, italic: true, underlined: true, fontSize: 18),
            to: "加粗文字"
        )
        guard let runs = NativeRichTextFallbackParser.parseForEditing(unlinkedHTML),
              let styled = runs.compactMap({ run -> (String, NativeRichTextFallbackTextStyle)? in
                  if case .styledText(let value, let style) = run { return (value, style) }
                  return nil
              }).first(where: { $0.0 == "加粗文字" }) else {
            preconditionFailure("a self-contained mixed-style note fragment should remain editable")
        }
        precondition(styled.1.contains(.bold), "re-decoded note text must keep bold")
        precondition(styled.1.contains(.italic), "re-decoded note text must keep italic")
        precondition(styled.1.contains(.underline), "re-decoded note text must keep underline")
        precondition(styled.1.contains(.heading2), "re-decoded note text must keep heading-scale size")
    }

    private static func verifyAppExportedNoteRemainsEditable() {
        let inline = NativeRichTextNoteInlineHTMLPolicy.applying(
            NativeRichTextNoteInlineHTMLStyle(bold: true, fontSize: 18, colorHex: "#2A7BCD"),
            to: "理由<br>补充"
        )
        let paragraph = NativeRichTextNoteParagraphHTMLPolicy.applying(
            NativeRichTextNoteParagraphHTMLStyle(
                spacingBefore: 4, spacingAfter: 8, lineSpacing: 3, fontSize: 18,
                firstLineHeadIndent: 18, headIndent: 12
            ),
            to: "<p>\(inline)</p>"
        )
        let html = paragraph + "<p><br></p><p>下一段</p>"
        guard let runs = NativeRichTextFallbackParser.parseForEditing(html),
              case let .styledText(styled, style)? = runs.first else {
            preconditionFailure("a note using the app's paragraph and inline styles must remain editable")
        }
        precondition(styled == "理由\u{2028}补充")
        precondition(style.pointSize == 18 && style.color == 0x2A7BCD && style.contains(.bold))
        let text = runs.compactMap { run -> String? in
            switch run {
            case .text(let value), .styledText(let value, _): value
            default: nil
            }
        }.joined()
        precondition(text == "理由\u{2028}补充\n\n下一段\n")
    }

    private static func verifyCSSDerivedBoldAndMissingCSSSafety() {
        let cssStyled = "<html><head><style>.p.p1{font-weight:bold}</style></head><body><p class=\"p p1\">旧样式粗体</p></body></html>"
        guard let runs = NativeRichTextFallbackParser.parseForEditing(cssStyled),
              runs.contains(where: { run in
                  if case .styledText(let value, let style) = run {
                      return value.contains("旧样式粗体") && style.contains(.bold)
                  }
                  return false
              }) else {
            preconditionFailure("recognized CSS class bold should remain visible and losslessly editable")
        }

        let missingStyle = "<p class=\"p1\">无样式声明的旧内容</p>"
        precondition(NativeRichTextFallbackParser.parseForEditing(missingStyle) == nil, "unknown CSS classes must stay read-only instead of losing an unobservable style")
        let missingStylePreview = NativeRichTextFallbackParser.parse(missingStyle)
        precondition(!missingStylePreview.contains(where: { run in
            if case .styledText(_, let style) = run { return style.contains(.bold) }
            return false
        }), "legacy bold must not be guessed when its style declaration is absent")

        let unsupportedClass = "<style>.p1{font-weight:bold;color:red}</style><p class=\"p1\">安全回退</p>"
        precondition(NativeRichTextFallbackParser.parseForEditing(unsupportedClass) == nil, "unsupported CSS decoration must keep the original document read-only")
    }

    private static func verifyInlineHTMLTextEscapingAndColor() {
        let escaped = NativeRichTextNoteInlineHTMLPolicy.escapingText(" 设计 <方式>  ", preservingSpaces: true)
        precondition(escaped == "&nbsp;设计 &lt;方式&gt;&nbsp;&nbsp;", "inline serialization must preserve edge spaces while escaping text")
        let softBreak = NativeRichTextNoteInlineHTMLPolicy.escapingText("前\u{2028}后")
        precondition(softBreak == "前<br>后", "a soft line break must remain inside its paragraph")

        let colored = NativeRichTextNoteInlineHTMLPolicy.applying(
            NativeRichTextNoteInlineHTMLStyle(bold: true, colorHex: "#2A7BCD"),
            to: "设计方式"
        )
        precondition(colored == "<strong><span style=\"color: #2A7BCD;\">设计方式</span></strong>", "foreground color and bold must remain inline")
        precondition(!colored.contains("<p"), "inline styling must not introduce a nested paragraph block")
    }

    private static func verifyTableCellBoldRangesRoundTrip() throws {
        let range = NativeRichTextPastedBoldRange(row: 0, column: 1, location: 1, length: 2)
        var table = RichTextTable(
            cells: [["普通", "混合加粗"], ["另一格", "保留"]],
            cellBoldRanges: [range]
        )
        table.normalizeBoldRanges()
        let encoded = try JSONEncoder().encode(table)
        let decoded = try JSONDecoder().decode(RichTextTable.self, from: encoded)
        precondition(decoded.cellBoldRanges == [range], "table bold ranges must remain attached to the same cell after save and reload")
    }

    private static func verifyTableStructureEditsRemapFormatting() {
        var table = RichTextTable(
            cells: [["项目", "解释"], ["一", "正文加粗"], ["二", "释义"]],
            cellBoldRanges: [
                NativeRichTextPastedBoldRange(row: 1, column: 1, location: 2, length: 2),
                NativeRichTextPastedBoldRange(row: 2, column: 1, location: 0, length: 2)
            ]
        )
        table.replaceText(at: .init(row: 1, column: 1), with: "改后的加粗")
        precondition(table.cellBoldRanges?.first?.location == 3, "edited prefix must move the unchanged bold suffix")
        let inserted = table.apply(.addRow, at: .init(row: 1, column: 1))
        precondition(inserted == RichTextTable.Cell(row: 2, column: 1) && table.cells[2] == ["", ""])
        _ = table.apply(.removeColumn, at: .init(row: 3, column: 0))
        precondition(table.cells == [["解释"], ["改后的加粗"], [""], ["释义"]])
        precondition(table.cellBoldRanges?.map(\.row) == [1, 3] && table.cellBoldRanges?.map(\.column) == [0, 0],
                     "inserting in the middle and deleting the first column must retain the bold cell identities")
        precondition(table.apply(.removeColumn, at: .init(row: 2, column: 0)) == nil,
                     "a table must retain its last column")
        precondition(!table.isFlowchart)
    }

    private static func verifyAutomaticTableNumbering() throws {
        var table = RichTextTable(cells: [
            ["序号", "知识点"], ["05", "基期"], ["", "补充"], ["10", "增长量"]
        ])
        table.cellLinks = [.init(row: 2, column: 1, location: 0, length: 2, recordID: "note")]
        let last = RichTextTable.Cell(row: 3, column: 0)
        let continuation = RichTextTable.Cell(row: 2, column: 0)
        let first = RichTextTable.Cell(row: 0, column: 0)
        precondition(!table.canUseNumberingColumn(1))
        precondition(table.applyNumbering(.useColumn(0), at: continuation) == continuation)
        precondition(table.plainText() == "序号\t知识点\n01\t基期\n\t补充\n02\t增长量")
        precondition(table.cells[1][0] == "05")
        _ = table.applyNumbering(.style(.parentheses), at: last)
        precondition(table.contents(at: last)?.text == "（2）")
        _ = table.applyNumbering(.style(.circled), at: last)
        precondition(table.contents(at: last)?.text == "②")
        _ = table.applyNumbering(.style(.decimal), at: last)
        _ = table.applyNumbering(.toggleFirstRow, at: first)
        precondition(table.contents(at: first)?.text == "1" && table.contents(at: last)?.text == "3")
        _ = table.applyNumbering(.toggleFirstRow, at: first)
        precondition(table.contents(at: first)?.text == "序号")
        precondition(!table.canApply(.moveDown, at: first))
        precondition(table.apply(.moveDown, at: continuation) == last)
        precondition(table.numbering?.skippedRows == [3] && table.cellLinks?.first?.row == 3)
        precondition(table.contents(at: continuation)?.text == "2" && table.contents(at: last)?.text == "")
        _ = table.applyNumbering(.toggleRow, at: last)
        precondition(table.contents(at: last)?.text == "3")
        _ = table.apply(.addRowAbove, at: continuation)
        precondition(table.contents(at: last)?.text == "3")
        _ = table.apply(.removeRow, at: continuation)
        precondition(table.contents(at: last)?.text == "3")

        let selection = RichTextTable.CellSelection(anchor: .init(row: 1, column: 0), end: .init(row: 1, column: 1))
        let replacement = RichTextTable.CellBlock(rows: [[.init(text: "99"), .init(text: "替换正文")]])
        precondition(table.replaceContents(in: selection, with: replacement))
        precondition(table.contents(in: selection)?.plainText == "1\t替换正文" && table.cells[1][0] == "05")
        precondition(table.clear(selection) && table.contents(in: selection)?.plainText == "1\t")

        let encoded = try JSONEncoder().encode(table)
        let restored = try JSONDecoder().decode(RichTextTable.self, from: encoded)
        precondition(restored == table)
        _ = table.applyNumbering(.remove, at: first)
        precondition(table.contents(at: .init(row: 1, column: 0))?.text == "05")
        precondition(table.applyNumbering(.addColumn, at: last) == .init(row: 3, column: 1))
        precondition(table.contents(at: first)?.text == "序号" && table.contents(at: last)?.text == "03")
        precondition(table.cellLinks?.first?.column == 2)
        _ = table.apply(.addColumnLeft, at: first)
        precondition(table.numbering?.column == 1)
        _ = table.apply(.removeColumn, at: .init(row: 0, column: 1))
        precondition(table.numbering == nil)
    }

    private static func verifyFlowchartRoundTrip() throws {
        var block = RichTextTable.flowchart()
        block.replaceText(at: .init(row: 0, column: 0), with: "阅读材料")
        block.replaceText(at: .init(row: 0, column: 1), with: "圈画关键信息")
        block.replaceText(at: .init(row: 1, column: 0), with: "梳理层次")
        let moved = block.apply(.moveUp, at: .init(row: 1, column: 0))
        precondition(moved == RichTextTable.Cell(row: 0, column: 0))
        let data = try JSONEncoder().encode(block)
        let marker = "[[NATIVE_TABLE:\(data.base64EncodedString())]]"
        let parsed = NativeRichTextFallbackParser.parseForEditing("<p>复盘</p><p>\(marker)</p><p>总结</p>")
        guard let runs = parsed,
              let attachment = runs.first(where: { if case .tableWithMarker = $0 { return true }
                  return false }),
              case let .tableWithMarker(encoded, originalMarker) = attachment,
              let recovered = Data(base64Encoded: encoded) else {
            preconditionFailure("mixed notes must retain the flowchart marker in the safe parser")
        }
        let decoded = try JSONDecoder().decode(RichTextTable.self, from: recovered)
        precondition(originalMarker == marker && decoded == block && decoded.isFlowchart)
        precondition(decoded.plainText() == "梳理层次\n\n阅读材料\n圈画关键信息")
        precondition(!decoded.canApply(.addColumn, at: .init(row: 0, column: 0)))
        let oldTable = RichTextTable()
        let oldData = try JSONEncoder().encode(oldTable)
        let decodedOldTable = try JSONDecoder().decode(RichTextTable.self, from: oldData)
        precondition(decodedOldTable == oldTable && !decodedOldTable.isFlowchart,
                     "a table without a presentation field must still decode as a table")
    }

    private static func verifyDefaultAndExplicitParagraphSpacing() {
        let ordinary = "<p>普通段落</p>"
        let defaultHTML = NativeRichTextNoteParagraphHTMLPolicy.applying(
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 0, fontSize: 16),
            to: ordinary
        )
        precondition(
            defaultHTML == "<p data-note-layout-version=\"1\" data-note-spacing-before=\"0.0\" data-note-spacing-after=\"0.0\" data-note-line-spacing=\"0.0\">普通段落</p>",
            "ordinary paragraphs must export explicit zero-valued layout metadata without injecting visual spacing"
        )

        let pasted = NativeRichTextNoteParagraphHTMLPolicy.applying(
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 4, lineSpacing: 2, fontSize: 16),
            to: ordinary
        )
        precondition(
            pasted == "<p style=\"margin-bottom: 4.0pt\" data-note-layout-version=\"1\" data-note-spacing-before=\"0.0\" data-note-spacing-after=\"4.0\" data-note-line-spacing=\"2.0\">普通段落</p>",
            "pasted paragraph spacing and line spacing must use app metadata instead of fixed CSS line height"
        )
    }

    private static func verifyVersionedParagraphLayoutMetadata() {
        let style = NativeRichTextNoteParagraphHTMLStyle(
            spacingBefore: 0,
            spacingAfter: 4,
            lineSpacing: 2,
            fontSize: 16,
            firstLineHeadIndent: 24,
            headIndent: 12,
            tailIndent: -8
        )
        let html = NativeRichTextNoteParagraphHTMLPolicy.applying(style, to: "<p>冷读段落</p>")
        let metadata = NativeRichTextNoteParagraphHTMLPolicy.metadata(in: html)
        precondition(metadata.count == 1, "each saved paragraph must have one metadata row")
        guard let restored = metadata[0].versionedLayout else {
            preconditionFailure("new paragraph metadata must decode")
        }
        precondition(restored == style, "cold reads must recover zero and nonzero paragraph spacing exactly")
        precondition(metadata[0].hasExplicitSpacing, "versioned zero values count as explicit spacing")
        precondition(!html.contains("line-height:"), "saved line spacing must not depend on a fixed CSS height")

        let external = NativeRichTextNoteParagraphHTMLPolicy.metadata(in: "<p style=\"margin-top: 2pt; margin-bottom: 5px\">来源段落</p>")
        precondition(external.count == 1 && external[0].hasExplicitSpacing, "inline HTML margins must be recognized as explicit spacing")
        precondition(external[0].cssSpacing == .some(NativeRichTextNoteParagraphHTMLSpacing(before: 2, after: 3.75)), "CSS pt and px margins must map to point spacing")
    }

    private static func verifyNoteBlockMetadataRoundTrip() {
        let style = NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 8, spacingAfter: 8, lineSpacing: 0, fontSize: 16)
        let kinds: [NativeRichTextNoteBlockKind?] = [nil, .quote, .callout, .calloutQuote, .divider]
        let html = kinds.enumerated().map { index, kind in
            NativeRichTextNoteParagraphHTMLPolicy.applying(
                style, to: "<p>\(index)</p>", blockKind: kind, isListItem: index == 0
            )
        }.joined()
        let metadata = NativeRichTextNoteParagraphHTMLPolicy.metadata(in: html)
        precondition(metadata.map(\.blockKind) == kinds)
        precondition(metadata.map(\.isListItem) == [true, false, false, false, false])
        precondition(metadata.allSatisfy { $0.versionedLayout == style })
        let legacy = NativeRichTextNoteParagraphHTMLPolicy.metadata(in: "<blockquote><p>旧引用</p></blockquote>")
        precondition(legacy.count == 1 && legacy[0].blockKind == nil && legacy[0].isListItem == nil)
    }

    private static func verifyPastedParagraphSpacingPolicy() {
        let defaults = [
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 0, fontSize: 16),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 0, fontSize: 16)
        ]
        let emptyMetadata: [NativeRichTextNoteParagraphHTMLMetadata?] = [nil, nil]
        let ordinary = NativeRichTextNoteParagraphHTMLPolicy.normalizingPastedStyles(
            defaults,
            hasContent: [true, true],
            isQuoted: [false, false],
            isList: [false, false],
            preservesParagraphLayout: [false, false],
            metadata: emptyMetadata,
            hasStructuredParagraphs: true
        )
        precondition(ordinary.map(\.spacingAfter) == [4, 0], "adjacent ordinary paragraphs must receive one 4 pt gap")
        precondition(ordinary.map(\.spacingBefore) == [0, 0], "the inter-paragraph gap must be applied only once")
        precondition(ordinary.map(\.lineSpacing) == [1, 1], "structured rich paragraphs must use 1 pt extra line spacing by default")

        let explicit = [
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 2, lineSpacing: 3, fontSize: 16),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 3, spacingAfter: 0, lineSpacing: 0, fontSize: 16)
        ]
        let explicitMetadata = [
            NativeRichTextNoteParagraphHTMLMetadata(tagName: "p", headingLevel: nil, versionedLayout: nil, hasExplicitSpacing: true),
            NativeRichTextNoteParagraphHTMLMetadata(tagName: "p", headingLevel: nil, versionedLayout: nil, hasExplicitSpacing: true)
        ]
        let merged = NativeRichTextNoteParagraphHTMLPolicy.normalizingPastedStyles(
            explicit,
            hasContent: [true, true],
            isQuoted: [false, false],
            isList: [false, false],
            preservesParagraphLayout: [false, false],
            metadata: explicitMetadata,
            hasStructuredParagraphs: true
        )
        precondition(merged.map(\.spacingAfter) == [4, 0], "source spacing on both sides must merge and cap at 4 pt")
        precondition(merged.map(\.lineSpacing) == [1, 1], "source extra line spacing must be clamped to 0–1 pt")

        let withBlank = [defaults[0], defaults[0], defaults[0]]
        let blank = NativeRichTextNoteParagraphHTMLPolicy.normalizingPastedStyles(
            withBlank,
            hasContent: [true, false, true],
            isQuoted: [false, false, false],
            isList: [false, false, false],
            preservesParagraphLayout: [false, false, false],
            metadata: [nil, nil, nil],
            hasStructuredParagraphs: true
        )
        precondition(blank[0].spacingAfter == 0 && blank[2].spacingBefore == 0, "a user-inserted blank paragraph must suppress automatic spacing on its sides")
        precondition(blank[1] == withBlank[1], "the explicit blank paragraph's own layout must remain untouched")

        let special = [
            defaults[0],
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 1, fontSize: 12),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 0, fontSize: 16),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 2, spacingAfter: 3, lineSpacing: 3, fontSize: 16)
        ]
        let protected = NativeRichTextNoteParagraphHTMLPolicy.normalizingPastedStyles(
            special,
            hasContent: [true, true, true, true],
            isQuoted: [false, true, false, false],
            isList: [false, false, true, false],
            preservesParagraphLayout: [false, false, false, true],
            metadata: [nil, nil, nil, nil],
            hasStructuredParagraphs: true
        )
        precondition(protected[1].spacingAfter == 5, "quotes must retain the app's 5 pt spacing")
        precondition(protected[2].lineSpacing == 0 && protected[2].spacingAfter == 0, "list items must keep their compact spacing")
        precondition(protected[3] == special[3], "table and attachment paragraph layout must remain unchanged")

        let savedStyle = defaults[0]
        let savedMetadata = NativeRichTextNoteParagraphHTMLMetadata(
            tagName: "p",
            headingLevel: nil,
            versionedLayout: savedStyle,
            hasExplicitSpacing: true
        )
        let saved = NativeRichTextNoteParagraphHTMLPolicy.normalizingPastedStyles(
            [savedStyle, savedStyle],
            hasContent: [true, true],
            isQuoted: [false, false],
            isList: [false, false],
            preservesParagraphLayout: [false, false],
            metadata: [savedMetadata, savedMetadata],
            hasStructuredParagraphs: true
        )
        precondition(saved.map(\.spacingAfter) == [0, 0], "versioned explicit zero spacing must not be mistaken for missing source spacing")
        precondition(saved.map(\.lineSpacing) == [0, 0], "saved metadata must bypass paste defaults and legacy cleanup")
    }

    private static func verifyExactParagraphPairing() {
        precondition(
            NativeRichTextNoteParagraphHTMLPolicy.paragraphsMatch(["第一段", "重复", "重复"], ["第一段", "重复", "重复"]),
            "same-format companion text must pair paragraph by paragraph in order"
        )
        precondition(
            !NativeRichTextNoteParagraphHTMLPolicy.paragraphsMatch(["第一段", "重复", "重复"], ["第一段", "重复"]),
            "missing paragraphs must not be filled by length or duplicate-name matching"
        )
        precondition(
            !NativeRichTextNoteParagraphHTMLPolicy.paragraphsMatch(["第一段", "第二段"], ["第二段", "第一段"]),
            "reordered source paragraphs must not transfer formatting onto different content"
        )
    }

    private static func verifyParagraphIndentRoundTripMetadata() {
        let source = "<p>首行和续行缩进</p>"
        let style = NativeRichTextNoteParagraphHTMLStyle(
            spacingBefore: 0,
            spacingAfter: 0,
            lineSpacing: 0,
            fontSize: 16,
            firstLineHeadIndent: 36,
            headIndent: 18,
            tailIndent: -12
        )
        let html = NativeRichTextNoteParagraphHTMLPolicy.applying(style, to: source)
        let indents = NativeRichTextNoteParagraphHTMLPolicy.indents(in: html)
        precondition(indents == [NativeRichTextNoteParagraphHTMLIndent(firstLineHeadIndent: 36, headIndent: 18, tailIndent: -12)], "saved paragraph indentation metadata must restore all three UIKit values")
        precondition(html.contains("margin-left: 18.0pt"), "hanging continuation indentation must have a readable HTML representation")
        precondition(html.contains("text-indent: 18.0pt"), "first-line indentation must have a readable HTML representation")
        precondition(html.contains("margin-right: 12.0pt"), "tail indentation must have a readable HTML representation")
        precondition(NativeRichTextNoteParagraphHTMLPolicy.indents(in: "<p>legacy</p>") == [nil], "old paragraphs without explicit metadata must remain unchanged")
    }

    private static func verifyListHTMLRecovery() {
        let unordered = NativeRichTextNoteListHTMLPolicy.items(in: "<ul><li><strong>比比皆是</strong>：到处都是</li><li>巍然挺立：高大直立</li></ul>")
        precondition(unordered.map(\.marker) == ["• ", "• "], "unordered list items must recover one visible marker each")
        precondition(unordered.map(\.contentHTML) == ["<strong>比比皆是</strong>：到处都是", "巍然挺立：高大直立"], "inline formatting must stay inside each list item")
        precondition(unordered.map(\.headIndent) == [18.0, 18.0], "wrapped list lines must share the text continuation indent")

        let nestedOrdered = NativeRichTextNoteListHTMLPolicy.items(in: "<ol type=\"A\" start=\"3\"><li>父项<ul><li>子项</li></ul></li><li>下一项</li></ol>")
        precondition(nestedOrdered.map(\.marker) == ["C. ", "• ", "D. "], "ordered and nested markers must preserve numbering and order")
        precondition(nestedOrdered.map(\.level) == [0, 1, 0], "nested list depth must be retained")
        precondition(nestedOrdered.map(\.contentHTML) == ["父项", "子项", "下一项"], "nested content must not be folded into its parent item")
    }

    private static func verifyLegacyAutomaticSpacingCleanup() {
        let legacy = [
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 5, lineSpacing: 2, fontSize: 16),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 2, fontSize: 16)
        ]
        let cleaned = NativeRichTextNoteParagraphHTMLPolicy.removingLegacyInjectedSpacing(
            from: legacy,
            isQuoted: [false, false],
            hasContent: [true, true]
        )
        precondition(cleaned.allSatisfy { $0.spacingAfter == 0 && $0.lineSpacing == 0 },
                     "a note-wide 2 pt line-spacing pattern with legacy 5 pt inter-paragraph spacing must be cleaned in memory")

        let ambiguousSingleParagraph = [
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 2, fontSize: 16)
        ]
        let preserved = NativeRichTextNoteParagraphHTMLPolicy.removingLegacyInjectedSpacing(
            from: ambiguousSingleParagraph,
            isQuoted: [false],
            hasContent: [true]
        )
        precondition(preserved == ambiguousSingleParagraph,
                     "an isolated 2 pt style without evidence of automatic injection must remain intact")

        let explicitPasted = [
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 4, lineSpacing: 3, fontSize: 16),
            NativeRichTextNoteParagraphHTMLStyle(spacingBefore: 0, spacingAfter: 0, lineSpacing: 0, fontSize: 16)
        ]
        precondition(
            NativeRichTextNoteParagraphHTMLPolicy.removingLegacyInjectedSpacing(
                from: explicitPasted,
                isQuoted: [false, false],
                hasContent: [true, true]
            ) == explicitPasted,
            "explicit pasted spacing at or below the 4 pt cap must be preserved"
        )
    }
}
