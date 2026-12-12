import SwiftData
import UIKit
import XCTest
@testable import KaogongReviewNative

@MainActor
final class LibraryErrorEditAndNoteTests: XCTestCase {
    func testWrongQuestionLinksSurviveTableCodingAndStructuralEdits() throws {
        let first = RichTextWrongQuestionLink(id: "legacy/甲 ①", title: "第一题")
        let second = RichTextWrongQuestionLink(id: "error-2", title: "第二题")
        let cell = RichTextTable.Cell(row: 1, column: 1)
        var table = try JSONDecoder().decode(
            RichTextTable.self,
            from: Data(#"{"id":"8AF57E69-6B01-4499-A460-0B8B059E3228","cells":[["标题","说明"],["考点","原文🙂"]]}"#.utf8)
        )
        XCTAssertNil(table.cellLinks)
        let caret = table.insertWrongQuestionLinks([first, second, first], at: cell, offset: "原文🙂".utf16.count)
        XCTAssertEqual(table.cells[1][1], "原文🙂\n第一题\n第二题")
        XCTAssertEqual(caret, table.cells[1][1].utf16.count)
        XCTAssertEqual(table.cellLinks?.map(\.recordID), [first.id, second.id])
        let firstURL = try XCTUnwrap(first.url)
        XCTAssertEqual(NativeRichTextWrongQuestionURL.recordID(from: firstURL), first.id)
        let noteURL = try XCTUnwrap(URL(string: "kaogong-review://record/notes/not-an-error"))
        XCTAssertNil(NativeRichTextWrongQuestionURL.recordID(from: noteURL))
        XCTAssertTrue(NativeRichTextFallbackParser.parse("<a href=\"\(firstURL.absoluteString)\">第一题</a>").contains {
            if case let .styledText(_, style) = $0 { return style.link == firstURL }
            return false
        })

        table = try JSONDecoder().decode(RichTextTable.self, from: JSONEncoder().encode(table))
        table.replaceText(at: cell, with: "补充" + table.cells[1][1])
        XCTAssertEqual(table.cellLinks?.map(\.location), [7, 11])
        XCTAssertNotNil(table.apply(.addRow, at: .init(row: 0, column: 0)))
        XCTAssertNotNil(table.apply(.addColumn, at: .init(row: 0, column: 0)))
        XCTAssertEqual(table.cellLinks?.map(\.row), [2, 2])
        XCTAssertEqual(table.cellLinks?.map(\.column), [2, 2])
        XCTAssertNotNil(table.apply(.removeColumn, at: .init(row: 2, column: 2)))
        XCTAssertNil(table.cellLinks)
    }

    func testWrongQuestionPickerFiltersByNoteScopeAndMatchesLegacyModuleNames() {
        let scoped = RichTextWrongQuestionScope(subject: "判断推理", module: "论证推理")
        XCTAssertTrue(scoped.includes(subject: "判断推理", module: "二、逻辑判断"))
        XCTAssertTrue(scoped.includes(subject: "判断推理", module: "论证推理"))
        XCTAssertFalse(scoped.includes(subject: "判断推理", module: "形式逻辑"))
        XCTAssertFalse(scoped.includes(subject: "言语理解", module: "论证推理"))

        let subjectOnly = RichTextWrongQuestionScope(subject: "资料分析", module: "")
        XCTAssertTrue(subjectOnly.includes(subject: "资料分析", module: "综合题"))
        XCTAssertTrue(subjectOnly.includes(subject: "资料分析", module: nil))
        XCTAssertFalse(subjectOnly.includes(subject: "数量关系", module: nil))
        XCTAssertTrue(RichTextWrongQuestionScope().includes(subject: nil, module: nil))
    }

    func testNoteListSeparatesModulesAndKeepsLegacyNotesInSubjectOverview() {
        let logic = StoredRecord(
            collection: "notes", recordID: "logic", payload: Data(#"{"reviewSource":"mock"}"#.utf8),
            subject: "言语理解", module: "逻辑填空"
        )
        let comprehension = StoredRecord(
            collection: "notes", recordID: "comprehension",
            payload: Data(#"{"subject":"言语理解","module":"中心理解","reviewSource":"real"}"#.utf8)
        )
        let unassigned = StoredRecord(
            collection: "notes", recordID: "unassigned", payload: Data("{}".utf8), subject: "言语理解"
        )
        let quantity = StoredRecord(
            collection: "notes", recordID: "quantity", payload: Data("{}".utf8),
            subject: "数量关系", module: "工程问题"
        )
        let cache = LibraryRecordListCache()
        func notes(in scope: LibraryScope, quantityType: String = "") -> Set<String> {
            Set(cache.sortedScopedRecords(
                records: [logic, comprehension, unassigned, quantity], kind: .notes, scope: scope,
                selectedQuantityType: quantityType, errorTypeFilter: .all, validErrorTypeIDs: []
            ).map(\.recordID))
        }
        let logicScope = LibraryScope(subject: "言语理解", module: "逻辑填空")
        XCTAssertEqual(notes(in: logicScope), ["logic"])
        XCTAssertEqual(notes(in: LibraryScope(subject: "言语理解", module: "中心理解", reviewSource: .mock)), ["comprehension"])
        XCTAssertEqual(notes(in: LibraryScope(subject: "言语理解")), ["logic", "comprehension", "unassigned"])
        XCTAssertEqual(notes(in: LibraryScope(subject: "数量关系"), quantityType: "工程问题"), ["quantity"])
        XCTAssertEqual(notes(in: LibraryScope(subject: "数量关系"), quantityType: "几何问题"), [])
        XCTAssertEqual(LibraryRecordDraft(kind: .notes, scope: logicScope).module, "逻辑填空")
        XCTAssertEqual(LibraryRecordDraft(kind: .notes, scope: LibraryScope(subject: "言语理解")).module, "")
        XCTAssertEqual(LibraryRecordDraft(kind: .notes, scope: logicScope, record: unassigned).module, "")
    }

    func testNoteEditsKeepOneRecordAndPreserveLegacyBodyUntilItChanges() async throws {
        let container = try ModelContainer(for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let payload = Data(#"{"title":"旧标题","analysis":"旧正文","subject":"言语理解","module":"中心理解","linkedErrors":["question"],"custom":"keep"}"#.utf8)
        let record = StoredRecord(collection: "notes", recordID: "note", payload: payload)
        context.insert(record)
        try context.save()

        var draft = LibraryRecordDraft(kind: .notes, scope: LibraryScope(), record: record)
        XCTAssertEqual(draft.content, "旧正文")
        draft.title = "新标题"
        draft.module = "逻辑填空"
        _ = try await LibraryRecordRepository.save(kind: .notes, draft: draft, records: [record], context: context)
        XCTAssertNil(record.jsonObject?["content"])
        XCTAssertEqual(record.jsonObject?["analysis"] as? String, "旧正文")
        XCTAssertEqual(record.module, "逻辑填空")

        draft = LibraryRecordDraft(kind: .notes, scope: LibraryScope(), record: record)
        draft.content = "<p>更新的正文</p>"
        _ = try await LibraryRecordRepository.save(kind: .notes, draft: draft, records: [record], context: context)
        let notes = try context.fetch(FetchDescriptor<StoredRecord>())
        XCTAssertEqual(notes.map(\.recordID), ["note"])
        XCTAssertEqual(notes.first?.jsonObject?["content"] as? String, "<p>更新的正文</p>")
        XCTAssertEqual(notes.first?.jsonObject?["linkedErrors"] as? [String], ["question"])
        XCTAssertEqual(notes.first?.jsonObject?["custom"] as? String, "keep")
    }

    func testNotePagesSaveWithinOneRecordAndKeepTheirIDsAndHTML() async throws {
        let container = try ModelContainer(for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let payload = Data(#"{"title":"旧笔记","content":"<p>首页</p>","subject":"资料分析","linkedErrors":["question"]}"#.utf8)
        let record = StoredRecord(collection: "notes", recordID: "paginated", payload: payload)
        context.insert(record)
        try context.save()

        var draft = LibraryRecordDraft(kind: .notes, scope: LibraryScope(), record: record)
        XCTAssertEqual(draft.notePages, LibraryNotePages())
        let page2 = draft.notePages.appendBlank()
        let page3 = draft.notePages.appendBlank()
        XCTAssertEqual(draft.notePages.additional.map(\.title), ["页面 2", "页面 3"])
        draft.notePages.firstTitle = "常规问题"
        draft.notePages.additional[0].title = "表格阅读"
        draft.notePages.additional[0].content = "<p><b>第二页</b></p><table><tr><td>原位表格</td></tr></table>"
        XCTAssertEqual(draft.notePages.orderedPageIDs, [nil, page2, page3])
        draft.notePages.setOrder([page3, nil, page2])
        XCTAssertEqual(record.payload, payload)

        try await LibraryRecordRepository.save(kind: .notes, draft: draft, records: [record], context: context)
        var reopened = LibraryRecordDraft(kind: .notes, scope: LibraryScope(), record: record)
        XCTAssertEqual(reopened.content, "<p>首页</p>")
        XCTAssertEqual(reopened.notePages, draft.notePages)
        XCTAssertEqual(reopened.notePages.additional.map(\.id), [page2, page3])
        XCTAssertEqual(reopened.notePages.orderedPageIDs, [page3, nil, page2])
        XCTAssertEqual(reopened.notePages.title(for: nil), "常规问题")
        XCTAssertEqual(reopened.notePages.additional[0].content, draft.notePages.additional[0].content)
        XCTAssertEqual(reopened.notePages.additional.last?.content, "")
        var expanded = reopened.notePages
        let page4 = expanded.appendBlank()
        XCTAssertEqual(expanded.orderedPageIDs, [page3, nil, page2, page4])
        expanded.setOrder([nil, page2, page2, page4])
        XCTAssertEqual(expanded.orderedPageIDs, [page3, nil, page2, page4])
        XCTAssertEqual(record.jsonObject?["linkedErrors"] as? [String], ["question"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<StoredRecord>()).map(\.recordID), ["paginated"])

        reopened.title = "新标题"
        try await LibraryRecordRepository.save(kind: .notes, draft: reopened, records: [record], context: context)
        let renamed = LibraryRecordDraft(kind: .notes, scope: LibraryScope(), record: record)
        XCTAssertEqual(renamed.notePages, draft.notePages)
    }

    func testNoteTypeEditsApplyOnlyToNotesInTheManagedModule() async throws {
        let container = try ModelContainer(for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let module = LibraryScope(subject: "言语理解", module: "逻辑填空")
        let scope = NoteTypeScope(subject: "言语理解", module: "逻辑填空")
        let otherScope = NoteTypeScope(subject: "言语理解", module: "中心理解")
        let color = "#0066CC"
        func types(in scope: NoteTypeScope, includeDisabled: Bool = false) throws -> [String] {
            let catalog = try context.fetch(FetchDescriptor<StoredRecord>(predicate: NoteTypeRepository.catalogPredicate))
            return NoteTypeRepository.types(subject: scope.subject, module: scope.module, records: catalog,
                                            includeDisabled: includeDisabled).map(\.name)
        }

        try NoteTypeRepository.add("例题整理", color: color, scope: scope, context: context)
        try NoteTypeRepository.add("例题整理", color: color, scope: otherScope, context: context)
        XCTAssertTrue(try types(in: scope).contains("例题整理"))

        var draft = LibraryRecordDraft(kind: .notes, scope: module)
        draft.title = "复习方法"
        draft.content = "原正文"
        draft.type = "例题整理"
        let id = try await LibraryRecordRepository.save(kind: .notes, draft: draft, records: [], context: context)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<StoredRecord>()).first { $0.recordID == id })
        XCTAssertEqual(LibraryRecordDraft(kind: .notes, scope: module, record: saved).type, "例题整理")
        XCTAssertEqual(LibraryRecordSnapshot(record: saved).noteType, "例题整理")

        let legacy = StoredRecord(collection: "notes", recordID: "legacy", payload: Data(
            #"{"subject":"言语理解","module":"逻辑填空","tag":"例题整理","analysis":"旧正文"}"#.utf8
        ), precomputedIndexPayload: Data(#"{"subject":"言语理解","module":"逻辑填空"}"#.utf8))
        let other = StoredRecord(collection: "notes", recordID: "other", payload: Data(
            #"{"subject":"言语理解","module":"中心理解","type":"例题整理"}"#.utf8
        ))
        context.insert(legacy)
        context.insert(other)
        try context.save()
        XCTAssertEqual(LibraryRecordSnapshot(record: legacy).noteType, "例题整理")

        try NoteTypeRepository.setEnabled("例题整理", enabled: false, scope: scope, context: context)
        XCTAssertFalse(try types(in: scope).contains("例题整理"))
        XCTAssertTrue(try types(in: scope, includeDisabled: true).contains("例题整理"))
        XCTAssertEqual(LibraryRecordSnapshot(record: saved).noteType, "例题整理")

        try NoteTypeRepository.rename("例题整理", to: "例题复习", color: color, scope: scope, context: context)
        XCTAssertEqual(LibraryRecordSnapshot(record: legacy).noteType, "例题复习")
        XCTAssertEqual(LibraryRecordSnapshot(record: saved).noteType, "例题复习")
        try NoteTypeRepository.delete("例题复习", scope: scope, context: context)
        XCTAssertFalse(try types(in: scope, includeDisabled: true).contains("例题复习"))
        XCTAssertTrue(try types(in: otherScope).contains("例题整理"))
        XCTAssertEqual(LibraryRecordSnapshot(record: other).noteType, "例题整理")
        XCTAssertEqual(LibraryRecordSnapshot(record: legacy).noteType, "")
        XCTAssertEqual(LibraryRecordSnapshot(record: saved).noteType, "")
        XCTAssertEqual(saved.jsonObject?["content"] as? String, "原正文")
        XCTAssertEqual(legacy.jsonObject?["analysis"] as? String, "旧正文")
        let noteIDs = try context.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.collection == "notes" })).map(\.recordID)
        XCTAssertEqual(Set(noteIDs), Set([id, "legacy", "other"]))
    }

    func testAnalysisNoteTypeDeletionPersistsWhenOnlyLegacyModuleCatalogExists() throws {
        let container = try ModelContainer(for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let scope = NoteTypeScope(subject: "资料分析", module: "单题")
        let moduleKey = String(decoding: try JSONEncoder().encode(["资料分析", "单题"]), as: UTF8.self)
        let payload = try JSONSerialization.data(withJSONObject: [
            "value": ["contexts": [moduleKey: [["name": "公式总结", "color": "#0066CC"]]]]
        ])
        let catalog = StoredRecord(collection: "keyvalue", recordID: "legacy.noteTypes", payload: payload)
        context.insert(catalog)
        try context.save()

        XCTAssertEqual(NoteTypeRepository.types(subject: "资料分析", module: "", records: [catalog]).map(\.name), ["公式总结"])
        try NoteTypeRepository.delete("公式总结", scope: scope, context: context)
        XCTAssertTrue(NoteTypeRepository.types(subject: "资料分析", module: "单题", records: [catalog]).isEmpty)
    }

    func testReadableErrorNotePreviewKeepsTableBoundariesAndBlankParagraph() throws {
        let encoded = try JSONEncoder().encode(RichTextTable(cells: [["词语", "含义"], ["还原", "恢复原貌"]]))
            .base64EncodedString()
        let marker = "[[NATIVE_TABLE:\(encoded)]]"
        let html = "<p>引入</p><p>\(marker)</p><p>第一段</p><p>第二段</p><p><br></p><p>收尾</p>"
        let runs: [NativeRichTextFallbackRun] = [
            .text("引入\n"), .tableWithMarker(encoded: encoded, marker: marker),
            .text("\n第一段\n第二段\n\n收尾")
        ]
        let note = try XCTUnwrap(NativeRichTextDisplayRenderer.editableNoteSnapshot(
            from: runs, sourceHTML: html, tableAppearance: .libraryContent, readableNoteSpacing: true
        ))
        XCTAssertEqual(note.string, "引入\n\u{FFFC}\n第一段\n第二段\n\n收尾")
        let resized = NativeRichTextDisplayRenderer.applyingTableAppearance(
            to: note, appearance: .libraryContent, displayWidth: 310
        )
        let text = resized.string as NSString
        func style(_ token: String) throws -> NSParagraphStyle {
            let range = text.range(of: token)
            XCTAssertNotEqual(range.location, NSNotFound)
            guard range.location != NSNotFound else { throw CocoaError(.fileReadCorruptFile) }
            return try XCTUnwrap(resized.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)
        }
        XCTAssertEqual(try style("引入").paragraphSpacing, 12)
        XCTAssertEqual(try style("\u{FFFC}").paragraphSpacing, 12)
        XCTAssertEqual(try style("第一段").lineSpacing, 3)
        XCTAssertEqual(try style("第一段").paragraphSpacing, 13)
        XCTAssertEqual(try style("第二段").paragraphSpacing, 0)
        XCTAssertEqual(try style("收尾").paragraphSpacingBefore, 0)
    }

    func testMultilineTextPastedInsideAQuoteStaysInOneBlock() throws {
        let formatting = NativeRichTextNoteFormatting.self
        let note = NSMutableAttributedString(string: "上文\n原文\n下文")
        let source = note.string as NSString
        let body = source.range(of: "原文")
        let paragraph = source.paragraphRange(for: body)
        let paste = NSMutableAttributedString(string: "第一行\r\n\r\n末行\n")
        paste.addAttribute(.foregroundColor, value: UIColor.systemRed, range: NSRange(location: 0, length: 3))

        for block in [NativeRichTextNoteBlockKind.quote, .callout, .calloutQuote] {
            formatting.applyBlock(block, to: note, range: paragraph)
            let continuation = try XCTUnwrap(formatting.continuingTextBlock(with: paste, in: note, replacing: body))
            XCTAssertEqual(continuation.string, "第一行\u{2028}\u{2028}末行\u{2028}\u{200B}")
            let savedLines = NativeRichTextNoteInlineHTMLPolicy.escapingText(
                continuation.string.replacingOccurrences(of: formatting.placeholder, with: "")
            )
            XCTAssertEqual(savedLines, "第一行<br><br>末行<br>")
            XCTAssertEqual(continuation.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .systemRed)
            continuation.enumerateAttributes(in: NSRange(location: 0, length: continuation.length)) { attrs, _, _ in
                XCTAssertEqual(formatting.block(in: attrs), block)
            }
        }

        let selectionAcrossBlocks = NSRange(location: body.location, length: body.length + 1)
        XCTAssertNil(formatting.continuingTextBlock(with: paste, in: note, replacing: selectionAcrossBlocks))
        let list = NSAttributedString(string: "• 列表", attributes: [formatting.listKey: true])
        XCTAssertNil(formatting.continuingTextBlock(with: list, in: note, replacing: body))
        let plainCaret = NSRange(location: note.length, length: 0)
        XCTAssertNil(formatting.continuingTextBlock(with: paste, in: note, replacing: plainCaret))
    }

    func testNoteCardPreviewStartsWithProseWithoutDroppingSearchableSections() throws {
        let title = "具体事例的抽象概括"
        let content = """
        <head><style>p { color: black; }</style></head>
        <p>具体事例的抽象概括</p>
        <p><strong>一、考点理解</strong></p>
        <p>[[NATIVE_TABLE:eyJjZWxscyI6W119]]</p>
        <p>先看<strong>上下文</strong>，再判断作者强调的特点。</p>
        <h2>二、典型例题</h2>
        <p>下一节正文</p>
        """
        let payload = try JSONSerialization.data(withJSONObject: ["title": title, "content": content])
        let record = StoredRecord(collection: "notes", recordID: "preview", payload: payload)
        let snapshot = LibraryRecordSnapshot(record: record)
        XCTAssertEqual(snapshot.noteCardPreview, "先看上下文，再判断作者强调的特点。")
        XCTAssertTrue(snapshot.searchableText.contains("典型例题"))
        XCTAssertTrue(snapshot.searchableText.contains("下一节正文"))
        XCTAssertEqual(record.payload, payload)

        let attachmentOnly = try JSONSerialization.data(withJSONObject: [
            "title": title, "content": "<h1>具体事例的抽象概括</h1><p>[[NATIVE_IMAGE:aaaa]]</p>"
        ])
        let empty = StoredRecord(collection: "notes", recordID: "attachment", payload: attachmentOnly)
        XCTAssertEqual(LibraryRecordSnapshot(record: empty).noteCardPreview, "")
    }

    func testDataAnalysisSetSharesMaterialAndRoundTripsWithFiveOrderedQuestions() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        let request = FetchDescriptor<StoredRecord>()
        let legacyPayload = Data(#"{"id":"legacy","subject":"资料分析","module":"综合题","question":"旧题","dataAnalysisMaterialText":"原材料"}"#.utf8)
        let legacy = StoredRecord(collection: "errors", recordID: "legacy", payload: legacyPayload, subject: "资料分析")
        context.insert(legacy)
        try context.save()

        let questions = (1...5).map { LibraryDataAnalysisSetQuestionDraft(stem: "题干 \($0)") }
        let material = LibraryDataAnalysisSetMaterial(text: "材料正文", images: ["data:image/png;base64,AA=="])
        do {
            _ = try await LibraryDataAnalysisSetRepository.create(
                title: "第一套", material: material, source: .mock, questions: Array(questions.dropLast()), context: context
            )
            XCTFail("少一道题时保存应失败")
        } catch LibraryDataAnalysisSetRepository.SaveError.incomplete {}
        XCTAssertEqual(try context.fetchCount(request), 1)

        let id = try await LibraryDataAnalysisSetRepository.create(
            title: "第一套", material: material, source: .mock, questions: questions, context: context
        )
        let reader = ModelContext(container)
        let records = try reader.fetch(request)
        let group = try XCTUnwrap(records.first { $0.recordID == id })
        let initialPayload = group.payload
        let set = try XCTUnwrap(LibraryDataAnalysisSetRepository.decode(initialPayload))
        let members = try set.questionIDs.map { id in try XCTUnwrap(records.first { $0.recordID == id }) }
        XCTAssertEqual(records.count, 7)
        XCTAssertEqual(Set(set.questionIDs).count, 5)
        XCTAssertEqual(members.map(\.title), questions.map(\.stem))
        XCTAssertTrue(members.allSatisfy { $0.dataAnalysisSetID == id && $0.reviewSourceMetadata["reviewSource"] as? String == "mock" })
        XCTAssertTrue(members.allSatisfy { $0.jsonObject?["dataAnalysisMaterialText"] == nil && ($0.jsonObject?["images"] as? [String]) == [] })
        XCTAssertEqual(set.material.images, material.images)
        XCTAssertNil(group.indexObject?["material"])
        XCTAssertNil(legacy.dataAnalysisSetID)
        XCTAssertEqual(legacy.payload, legacyPayload)

        try await LibraryDataAnalysisSetRepository.update(
            set, title: "改名后", material: .init(text: "新材料", images: material.images),
            expectedPayload: initialPayload, context: context
        )
        do {
            try await LibraryDataAnalysisSetRepository.update(
                set, title: "旧草稿", material: material, expectedPayload: initialPayload, context: context
            )
            XCTFail("旧草稿不能覆盖另一窗口的保存")
        } catch LibraryDataAnalysisSetRepository.SaveError.recordChanged {}

        let backupContext = ModelContext(container)
        let updated = try backupContext.fetch(request)
        let backup = try LegacyBackupExporter.makeData(records: updated)
        let package = try LegacyBackupImporter.parse(data: backup)
        let restoredGroup = try XCTUnwrap(package.records.first { $0.recordID == id })
        let restored = try XCTUnwrap(LibraryDataAnalysisSetRepository.decode(restoredGroup.payload))
        XCTAssertEqual(restored.title, "改名后")
        XCTAssertEqual(restored.material.text, "新材料")
        XCTAssertEqual(restored.material.images, material.images)
        XCTAssertEqual(restored.questionIDs, set.questionIDs)
        for questionID in restored.questionIDs {
            let question = try XCTUnwrap(package.records.first { $0.recordID == questionID })
            let restoredQuestion = StoredRecord(collection: question.collection, recordID: questionID, payload: question.payload)
            XCTAssertEqual(restoredQuestion.dataAnalysisSetID, id)
        }
    }

    func testHomeWeeklyNewErrorsUseEntryDateAndLocalMonday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let iso = ISO8601DateFormatter()
        let now = try XCTUnwrap(iso.date(from: "2026-12-04T04:00:00Z"))
        let monday = try XCTUnwrap(iso.date(from: "2026-11-29T16:00:00Z"))
        let oldestIndex = try JSONSerialization.data(withJSONObject: ["title": "旧索引"])
        let legacyCreatedAt = monday.timeIntervalSince1970 * 1_000
        let legacyPayload = try JSONSerialization.data(withJSONObject: [
            "createdAt": legacyCreatedAt, "masteryStatus": "已掌握"
        ] as [String: Any])
        let records = [
            StoredRecord(collection: "errors", recordID: "legacy", payload: legacyPayload, precomputedIndexPayload: oldestIndex),
            StoredRecord(collection: "errors", recordID: "last-week", payload: Data("{}".utf8),
                         createdAt: monday.addingTimeInterval(-1), updatedAt: now),
            StoredRecord(collection: "errors", recordID: "now", payload: Data("{}".utf8), createdAt: now),
            StoredRecord(collection: "errors", recordID: "future", payload: Data("{}".utf8), createdAt: now.addingTimeInterval(1)),
            StoredRecord(collection: "errors", recordID: "undated", payload: Data("{}".utf8), updatedAt: now),
            StoredRecord(collection: "notes", recordID: "note", payload: Data("{}".utf8), createdAt: now)
        ]

        let stats = HomeErrorStatsRepository.calculate(from: records, now: now, calendar: calendar)
        XCTAssertEqual(stats.weekStart, monday)
        XCTAssertEqual(stats.weekNew, 2)
        XCTAssertEqual(stats.total, 5)
        XCTAssertEqual(stats.unmastered, 4)
    }

    func testHomeErrorStatsRebuildReplacesOldCacheAndPicksUpNewErrors() async throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let now = Date.now
        let legacy = StoredRecord(collection: "keyvalue", recordID: HomeErrorStatsRepository.recordID, payload: Data(
            #"{"key":"native.home.errorStats","value":{"total":99,"unmastered":40,"weekNew":0}}"#.utf8
        ))
        context.insert(legacy)
        try context.save()
        XCTAssertNil(HomeErrorStatsRepository.cached(from: [legacy])?.weekStart)
        XCTAssertEqual(HomeErrorStatsRepository.cached(from: [legacy])?.total, 99)
        XCTAssertEqual(HomeErrorStatsRepository.cached(from: [legacy])?.unmastered, 40)

        context.insert(StoredRecord(collection: "errors", recordID: "first", payload: Data("{}".utf8), createdAt: now))
        try context.save()
        let first = try await HomeErrorStatsRepository.rebuild(in: container, now: now)
        XCTAssertEqual(first.weekNew, 1)
        XCTAssertEqual(first.total, 1)

        context.insert(StoredRecord(collection: "errors", recordID: "second", payload: Data("{}".utf8), createdAt: now))
        try context.save()
        let refreshed = try await HomeErrorStatsRepository.rebuild(in: container, now: now)
        XCTAssertEqual(refreshed.weekNew, 2)
        XCTAssertEqual(refreshed.unmastered, 2)
        let reader = ModelContext(container)
        XCTAssertEqual(HomeErrorStatsRepository.cached(from: try reader.fetch(FetchDescriptor<StoredRecord>())), refreshed)
    }

    func testTagStarFollowsScopedRenameAndDelete() throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let subject = "言语理解"
        let module = "逻辑填空"
        let name = "忽略上下文"
        let first = LibraryTagStar(kind: .mistakeTag, subject: subject, module: module, typeID: "one", name: name)
        let second = LibraryTagStar(kind: .mistakeTag, subject: subject, module: module, typeID: "two", name: name)
        let renamed = LibraryTagStar(kind: .mistakeTag, subject: subject, module: module, typeID: "one", name: "忽略语境")
        let records = FetchDescriptor<StoredRecord>()

        try LibraryMistakeTagRepository.add(
            name, subject: subject, module: module, typeID: "one", records: [], context: context
        )
        try LibraryMistakeTagRepository.add(
            name, subject: subject, module: module, typeID: "two", records: context.fetch(records), context: context
        )
        try LibraryTagStarRepository.toggle(first, in: context)
        XCTAssertEqual(LibraryTagStarRepository.stars(in: try context.fetch(records)), [first])
        try LibraryTagStarRepository.toggle(second, in: context)

        _ = try LibraryMistakeTagRepository.rename(
            name, to: renamed.name, subject: subject, module: module, typeID: "one",
            records: context.fetch(records), context: context
        )
        let readContext = ModelContext(container)
        XCTAssertEqual(LibraryTagStarRepository.stars(in: try readContext.fetch(records)), [renamed, second])
        _ = try LibraryMistakeTagRepository.delete(
            renamed.name, subject: subject, module: module, typeID: "one", records: context.fetch(records), context: context
        )
        XCTAssertEqual(LibraryTagStarRepository.stars(in: try context.fetch(records)), [second])
        try LibraryTagStarRepository.toggle(second, in: context)
        XCTAssertTrue(LibraryTagStarRepository.stars(in: try context.fetch(records)).isEmpty)
    }

    func testLinkedNoteIDsAreIndexedAndOldIndexesRemainReadable() throws {
        let payload = try JSONSerialization.data(withJSONObject: [
            "title": "一道错题", "linkedNoteIds": ["first", "second", "first", ""]
        ] as [String: Any])
        let oldIndex = try JSONSerialization.data(withJSONObject: ["title": "一道错题"])
        let oldRecord = StoredRecord(collection: "errors", recordID: "old", payload: payload, precomputedIndexPayload: oldIndex)
        let newRecord = StoredRecord(collection: "errors", recordID: "new", payload: payload)
        XCTAssertNotNil(newRecord.indexObject?["linkedNoteIds"])
        XCTAssertEqual(LibraryRecordSnapshot(record: oldRecord).linkedNoteIDs, ["first", "second"])
        XCTAssertEqual(LibraryRecordSnapshot(record: newRecord).linkedNoteIDs, ["first", "second"])
    }

    func testCardTypeUsesCurrentTypeNameAndHidesOldAnalysisModule() throws {
        func record(_ subject: String, _ module: String, typeID: String? = nil) throws -> StoredRecord {
            var payload = ["subject": subject, "module": module, "title": "题干"]
            payload["errorTypeID"] = typeID
            return StoredRecord(
                collection: "errors", recordID: subject, payload: try JSONSerialization.data(withJSONObject: payload)
            )
        }
        let analysis = try record("资料分析", "综合题", typeID: "growth")
        let catalog = LibrarySnapshotCache()
        let original = LibraryErrorType(id: "growth", name: "增速", module: "综合题")
        let renamed = LibraryErrorType(id: "growth", name: "增长率", module: "综合题")
        for type in [original, renamed] {
            XCTAssertEqual(catalog.snapshot(
                record: analysis, linkedWordNamesByID: [:], includeImages: false, errorTypes: [type]
            ).cardQuestionType, type.name)
        }
        XCTAssertNil(catalog.snapshot(record: analysis, linkedWordNamesByID: [:], includeImages: false).cardQuestionType)
        XCTAssertEqual(LibraryRecordSnapshot(record: try record("判断推理", "逻辑判断")).cardQuestionType, "论证推理")
        XCTAssertEqual(LibraryRecordSnapshot(record: try record("数量关系", "工程问题")).cardQuestionType, "工程问题")
    }

    func testErrorCardUsesSourceNameWithoutQuestionNumber() throws {
        func snapshot(
            _ fields: [String: String], reviewSource: LibraryReviewSource = .real
        ) throws -> LibraryRecordSnapshot {
            let payload = try JSONSerialization.data(withJSONObject: fields)
            let record = StoredRecord(collection: "errors", recordID: "source-preview", payload: payload)
            return LibraryRecordSnapshot(
                record: record,
                sourceExamTitlesByID: ["paper": "2027国考模考大赛（第41季）"],
                reviewSource: reviewSource
            )
        }

        let real = try snapshot([
            "questionSource": "2027国考（地市）·第111题\n2026年国考·第103题", "questionNumber": "111"
        ])
        XCTAssertEqual(real.cardSourceTitle, "2027国考（地市）")
        XCTAssertEqual(real.questionNumber, "111")
        XCTAssertEqual(try snapshot(["source": "2027国考-111", "questionNumber": "第111题"]).cardSourceTitle, "2027国考")
        XCTAssertEqual(try snapshot(["questionSource": "2027国考精选100题"]).cardSourceTitle, "2027国考精选100题")
        XCTAssertEqual(try snapshot(["questionNumber": "99"]).cardSourceTitle, "")
        XCTAssertEqual(try snapshot(["source": "第99题"]).cardSourceTitle, "")
        XCTAssertEqual(try snapshot([
            "sourceExamId": "paper", "questionSource": "旧来源", "questionNumber": "105"
        ], reviewSource: .mock).cardSourceTitle, "2027国考模考大赛（第41季）")
    }

    func testAnalysisOptionImageWidthsSurviveDraftAndRecordSave() async throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let scope = LibraryScope(subject: "资料分析")
        var draft = LibraryRecordDraft(kind: .errors, scope: scope)
        draft.title = "图表题"
        draft.setOptionImage("image-a", at: 0)
        draft.setOptionImage("image-b", at: 1)
        XCTAssertEqual(draft.optionImageWidthFractions[0], 1)
        draft.setOptionImageWidth(0.45, at: 0)
        draft.setOptionImageWidth(0.70, at: 1)
        draft.setOptionImage("replacement-a", at: 0)
        XCTAssertEqual(draft.optionImageWidthFractions[0], 0.45, accuracy: 0.001)

        let encoded = try JSONEncoder().encode(LibraryDraftSnapshot(draft))
        var restored = LibraryRecordDraft(kind: .errors, scope: scope)
        try JSONDecoder().decode(LibraryDraftSnapshot.self, from: encoded).applying(to: &restored)
        XCTAssertEqual(restored.optionImageWidthFractions, draft.optionImageWidthFractions)

        let id = try await LibraryRecordRepository.save(kind: .errors, draft: restored, records: [], context: context)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<StoredRecord>()).first { $0.recordID == id })
        var reopened = LibraryRecordDraft(kind: .errors, scope: scope, record: record)
        XCTAssertEqual(reopened.optionImageWidthFractions, draft.optionImageWidthFractions)
        reopened.setOptionImage("", at: 1)
        reopened.setOptionImage("new-b", at: 1)
        XCTAssertEqual(reopened.optionImageWidthFractions[1], 1)
        XCTAssertEqual(reopened.optionImageWidthFractions[0], 0.45, accuracy: 0.001)
    }

    func testErrorSaveHandsOffOnlyTheCommittedVersion() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        let initialPayload = try JSONSerialization.data(withJSONObject: [
            "id": "edit-handoff",
            "title": "原题干",
            "reviewSource": "real",
            "subject": "判断推理",
            "module": "类比推理"
        ])
        let record = StoredRecord(collection: "errors", recordID: "edit-handoff", payload: initialPayload)
        context.insert(record)
        try context.save()

        let cache = LibraryErrorDetailWarmCache.committedEdit
        cache.reset()
        defer { cache.reset() }
        var draft = LibraryRecordDraft(kind: .errors, scope: LibraryScope(), record: record)
        draft.title = "新题干"
        let savedID = try await LibraryRecordRepository.save(kind: .errors, draft: draft, records: [record], context: context)

        let readContext = ModelContext(container)
        let reloaded = try XCTUnwrap(try readContext.fetch(FetchDescriptor<StoredRecord>()).first { $0.recordID == savedID })
        let prepared = try XCTUnwrap(cache.prepared(for: reloaded))
        XCTAssertEqual(prepared.key, LibraryDetailPayloadKey(record: reloaded))
        XCTAssertEqual(prepared.object["title"] as? String, "新题干")
        XCTAssertNotNil(prepared.object["updatedAt"])
        XCTAssertNil(prepared.object["createdAt"])
        XCTAssertNil(LibraryRecordSnapshot(record: reloaded).errorEntryDate)
        let nextPayload = try JSONSerialization.data(withJSONObject: ["title": "其他窗口修改"])
        reloaded.replacePayload(nextPayload)
        XCTAssertNil(cache.prepared(for: reloaded))

        do {
            _ = try await LibraryRecordRepository.save(kind: .errors, draft: draft, records: [record], context: context)
            XCTFail("The original editor draft must not overwrite a newer record.")
        } catch LibraryRecordSaveError.recordChanged(_) {
            XCTAssertEqual(record.jsonObject?["title"] as? String, "新题干")
        }
    }

    func testErrorEditUpdatesBothDirectionsWithoutReplacingRelatedContent() async throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let scope = LibraryScope(subject: "言语理解", module: "逻辑填空", reviewSource: .real)
        let error = StoredRecord(collection: "errors", recordID: "error", payload: try JSONSerialization.data(
            withJSONObject: ["title": "原题干", "subject": "言语理解", "module": "逻辑填空", "reviewSource": "real"]
        ))
        let note = StoredRecord(collection: "notes", recordID: "note", payload: try JSONSerialization.data(
            withJSONObject: ["title": "关联笔记", "content": "<p>笔记正文</p>", "linkedErrors": ["keep-note"]]
        ))
        let word = StoredRecord(collection: "words", recordID: "word", payload: try JSONSerialization.data(
            withJSONObject: ["title": "词条", "meaning": "词条释义", "relatedErrorIds": ["keep-word"]]
        ))
        let exam = StoredRecord(collection: "exams", recordID: "exam", payload: try JSONSerialization.data(
            withJSONObject: ["title": "套卷", "reviewSource": "real", "linkedErrorIds": ["keep-exam"]]
        ))
        let records = [error, note, word, exam]
        records.forEach { context.insert($0) }
        try context.save()
        XCTAssertEqual(word.wordLinkedErrorIDs, ["keep-word"])

        var draft = LibraryRecordDraft(kind: .errors, scope: scope, record: error)
        draft.title = "新题干"
        draft.linkedNoteIDs = [note.recordID]
        draft.linkedWordIDs = [word.recordID]
        draft.sourceExamID = exam.recordID
        try await LibraryRecordRepository.save(kind: .errors, draft: draft, records: records, context: context)

        let firstReadContext = ModelContext(container)
        let firstRead = try firstReadContext.fetch(FetchDescriptor<StoredRecord>())
        let savedError = try XCTUnwrap(firstRead.first { $0.collection == "errors" })
        let savedNote = try XCTUnwrap(firstRead.first { $0.collection == "notes" })
        let savedWord = try XCTUnwrap(firstRead.first { $0.collection == "words" })
        let savedExam = try XCTUnwrap(firstRead.first { $0.collection == "exams" })
        XCTAssertEqual(savedError.title, "新题干")
        XCTAssertEqual(savedError.jsonObject?["linkedNoteIds"] as? [String], ["note"])
        XCTAssertEqual(savedError.jsonObject?["linkedWordIds"] as? [String], ["word"])
        XCTAssertEqual(savedError.jsonObject?["sourceExamId"] as? String, "exam")
        XCTAssertEqual(savedNote.jsonObject?["linkedErrors"] as? [String], ["error", "keep-note"])
        XCTAssertEqual(savedNote.jsonObject?["content"] as? String, "<p>笔记正文</p>")
        XCTAssertEqual(savedWord.jsonObject?["linkedErrors"] as? [String], ["error"])
        XCTAssertEqual(savedWord.jsonObject?["relatedErrorIds"] as? [String], ["error", "keep-word"])
        XCTAssertEqual(savedWord.jsonObject?["meaning"] as? String, "词条释义")
        XCTAssertEqual(savedExam.jsonObject?["linkedErrorIds"] as? [String], ["error", "keep-exam"])
        XCTAssertEqual(word.wordLinkedErrorIDs, ["error", "keep-word"])

        var unlink = LibraryRecordDraft(kind: .errors, scope: scope, record: error)
        unlink.linkedNoteIDs = []
        unlink.linkedWordIDs = []
        unlink.sourceExamID = ""
        try await LibraryRecordRepository.save(kind: .errors, draft: unlink, records: records, context: context)

        let secondReadContext = ModelContext(container)
        let secondRead = try secondReadContext.fetch(FetchDescriptor<StoredRecord>())
        XCTAssertEqual(secondRead.first { $0.collection == "notes" }?.jsonObject?["linkedErrors"] as? [String], ["keep-note"])
        XCTAssertEqual(secondRead.first { $0.collection == "words" }?.jsonObject?["linkedErrors"] as? [String], [])
        XCTAssertEqual(secondRead.first { $0.collection == "words" }?.jsonObject?["relatedErrorIds"] as? [String], ["keep-word"])
        XCTAssertEqual(secondRead.first { $0.collection == "exams" }?.jsonObject?["linkedErrorIds"] as? [String], ["keep-exam"])
        XCTAssertEqual(word.wordLinkedErrorIDs, ["keep-word"])
    }

    func testNewErrorSavePersistsForTheDetailQuery() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        var draft = LibraryRecordDraft(
            kind: .errors,
            scope: LibraryScope(subject: "判断推理", module: "类比推理", reviewSource: .real)
        )
        draft.title = "新建错题持久化断言"

        let savedID = try await LibraryRecordRepository.save(
            kind: .errors,
            draft: draft,
            records: [],
            context: context
        )

        let readContext = ModelContext(container)
        let reloaded = try XCTUnwrap(
            try readContext.fetch(FetchDescriptor<StoredRecord>()).first {
                $0.collection == "errors" && $0.recordID == savedID
            }
        )
        XCTAssertEqual(reloaded.title, "新建错题持久化断言")
        XCTAssertEqual(reloaded.jsonObject?["title"] as? String, "新建错题持久化断言")
    }

    func testErrorCardReadsOriginalCreationDateFromTheRecordOrLegacyPayload() throws {
        let payloadDate = Date(timeIntervalSince1970: 1_700_000_000.25)
        let storedDate = payloadDate.addingTimeInterval(-60)
        let updatedDate = payloadDate.addingTimeInterval(500)
        let payload = try JSONSerialization.data(withJSONObject: [
            "createdAt": "2023-11-14T22:13:20.250Z",
            "updatedAt": updatedDate.timeIntervalSince1970
        ])
        let record = StoredRecord(
            collection: "errors", recordID: "entry-date", payload: payload,
            createdAt: storedDate, updatedAt: updatedDate
        )

        XCTAssertEqual(LibraryRecordSnapshot(record: record).errorEntryDate, storedDate)
        record.createdAt = nil
        XCTAssertEqual(LibraryRecordSnapshot(record: record).errorEntryDate, payloadDate)
    }

    func testDataAnalysisOpensOneScopeForEveryStoredModule() throws {
        let subject = "资料分析"
        let scope = LibraryScope(subject: subject, module: "综合题")
        XCTAssertNil(scope.module)
        XCTAssertEqual(scope.title, subject)
        for (index, module) in ["单题", "综合题", "文字材料", nil].enumerated() {
            var object: [String: Any] = ["subject": subject, "title": "题目", "images": ["legacy-image"]]
            object["module"] = module
            let record = StoredRecord(
                collection: "errors", recordID: "analysis-\(index)",
                payload: try JSONSerialization.data(withJSONObject: object),
                subject: index == 3 ? nil : subject, module: module
            )
            XCTAssertTrue(scope.contains(record))
            XCTAssertNil(record.moduleDisplayTitle)
            XCTAssertEqual(
                SubjectModuleTitle.errorDetailTitle(
                    recordModule: module, payloadModule: module, questionBankModule: nil, subject: subject
                ),
                subject
            )
            let snapshot = LibraryRecordSnapshot(record: record, includeImages: true)
            XCTAssertTrue(snapshot.usesSingleCardImagePreview)
            XCTAssertTrue(snapshot.usesDataAnalysisMaterialLayout)
        }
        let type = LibraryErrorType(id: "old-composite", name: "作答策略", module: "综合题")
        XCTAssertTrue(LibraryErrorTypeSubject.dataAnalysis.accepts(type, in: ""))
        XCTAssertTrue(LibraryErrorTypeSubject.dataAnalysis.accepts(type, in: "单题"))
    }

    func testDataAnalysisSavePreservesLegacyModuleButOmitsItForNewQuestions() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        let scope = LibraryScope(subject: "资料分析")
        let payload = try JSONSerialization.data(withJSONObject: [
            "subject": "资料分析", "module": "单题", "title": "原题干", "reviewSource": "real"
        ])
        let original = StoredRecord(
            collection: "errors", recordID: "legacy-analysis", payload: payload,
            subject: "资料分析", module: "综合题"
        )
        context.insert(original)
        try context.save()

        var edited = LibraryRecordDraft(kind: .errors, scope: scope, record: original)
        edited.title = "新题干"
        _ = try await LibraryRecordRepository.save(kind: .errors, draft: edited, records: [original], context: context)
        XCTAssertEqual(original.module, "综合题")
        XCTAssertEqual(original.jsonObject?["module"] as? String, "单题")
        XCTAssertEqual(original.jsonObject?["title"] as? String, "新题干")

        var fresh = LibraryRecordDraft(kind: .errors, scope: scope)
        XCTAssertTrue(fresh.module.isEmpty)
        fresh.title = "另一题"
        fresh.module = "综合题" // A draft saved before the groups were removed.
        let newID = try await LibraryRecordRepository.save(kind: .errors, draft: fresh, records: [original], context: context)
        let created = try XCTUnwrap(context.fetch(FetchDescriptor<StoredRecord>()).first { $0.recordID == newID })
        XCTAssertNil(created.module)
        XCTAssertNil(created.jsonObject?["module"])
        XCTAssertTrue(scope.contains(created))
    }

    func testModulelessErrorTagReferencesFollowCatalogEdits() throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        for (subject, catalogModule) in [("资料分析", "单题"), ("数量关系", "")] {
            let reference = LibraryKnowledgePointReference(module: catalogModule.isEmpty ? nil : catalogModule, name: "图表读数")
            let payload = try JSONSerialization.data(withJSONObject: [
                "subject": subject, "title": "未设模块错题",
                "knowledgePointRefs": [reference.jsonValue], "knowledgePoints": [reference.name],
                "knowledgePoint": reference.name, "mistakeTagRefs": [reference.jsonValue]
            ])
            let record = StoredRecord(collection: "errors", recordID: subject, payload: payload, subject: subject)
            context.insert(record)
            try context.save()

            func records() throws -> [StoredRecord] { try context.fetch(FetchDescriptor<StoredRecord>()) }
            try TagLibraryRepository.add(
                reference.name, kind: .knowledgePoint, module: catalogModule, records: records(), context: context, subject: subject
            )
            try LibraryMistakeTagRepository.add(
                reference.name, subject: subject, module: catalogModule, typeID: nil, records: records(), context: context
            )
            _ = try TagLibraryRepository.rename(
                reference.name, to: "读数考点", kind: .knowledgePoint, module: catalogModule,
                subject: subject, records: records(), context: context
            )
            _ = try LibraryMistakeTagRepository.rename(
                reference.name, to: "读数错因", subject: subject, module: catalogModule, typeID: nil, records: records(), context: context
            )
            let renamed = try XCTUnwrap(record.jsonObject)
            XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: renamed).map(\.name), ["读数考点"])
            XCTAssertEqual(LibraryMistakeTagPolicy.references(from: renamed).map(\.name), ["读数错因"])

            _ = try TagLibraryRepository.delete(
                "读数考点", kind: .knowledgePoint, module: catalogModule, subject: subject, records: records(), context: context
            )
            _ = try LibraryMistakeTagRepository.delete(
                "读数错因", subject: subject, module: catalogModule, typeID: nil, records: records(), context: context
            )
            let deleted = try XCTUnwrap(record.jsonObject)
            XCTAssertTrue(LibraryKnowledgePointReferencePolicy.references(from: deleted).isEmpty)
            XCTAssertTrue(LibraryMistakeTagPolicy.references(from: deleted).isEmpty)
            XCTAssertNil(record.module)
            XCTAssertNil(deleted["module"])
        }
    }

    func testAnalysisTagMigrationAndTypeDeletionPreserveBothKindsOfReferences() throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        func records() throws -> [StoredRecord] { try context.fetch(FetchDescriptor<StoredRecord>()) }

        let subject = LibraryErrorTypeSubject.dataAnalysis
        let type = LibraryErrorType(id: "chart", name: "图表研判", module: "综合题")
        let another = LibraryErrorType(id: "compare", name: "比较", module: "单题")
        let module = LibraryTagScopeMigration.dataAnalysisModule
        try LibraryErrorTypeRepository.save([type, another], for: subject, module: nil, records: records(), context: context)
        for oldModule in ["单题", "综合题"] {
            try TagLibraryRepository.add(
                "共同考点", kind: .knowledgePoint, module: oldModule,
                records: records(), context: context, subject: subject.rawValue
            )
        }
        let reference = LibraryKnowledgePointReference(module: "综合题", typeID: type.id, name: "读数")
        let group = try XCTUnwrap(LibraryKnowledgePointGroupRepository.addGroup(
            "读图", subject: subject.rawValue, module: "综合题", typeID: type.id, records: records(), context: context
        ))
        try VerbalReasoningKnowledgePointRepository.add(
            reference.name, module: "综合题", typeID: type.id, records: records(), context: context,
            groupID: group.id, subject: subject.rawValue
        )
        try LibraryMistakeTagRepository.add(
            reference.name, subject: subject.rawValue, module: "综合题", typeID: type.id, records: records(), context: context
        )
        let payload = try JSONSerialization.data(withJSONObject: [
            "subject": subject.rawValue, "module": "综合题", "title": "原题",
            "errorTypeID": type.id, "knowledgePointRefs": [reference.jsonValue],
            "mistakeTagRefs": [reference.jsonValue]
        ])
        let record = StoredRecord(
            collection: "errors", recordID: "tagged-analysis", payload: payload, subject: subject.rawValue, module: "综合题"
        )
        context.insert(record)
        try context.save()

        try LibraryTagScopeMigration.flattenAnalysisIfNeeded(in: context)
        let flattenedPayload = record.payload
        try LibraryTagScopeMigration.flattenAnalysisIfNeeded(in: context)
        XCTAssertEqual(record.payload, flattenedPayload)
        XCTAssertEqual(TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: try records()), ["共同考点"])
        XCTAssertTrue(TagLibraryRepository.tags(kind: .knowledgePoint, module: "单题", records: try records()).isEmpty)
        let typedRef = LibraryKnowledgePointReference(module: module, typeID: type.id, name: reference.name)
        let flattened = try XCTUnwrap(record.jsonObject)
        XCTAssertEqual(flattened["errorTypeID"] as? String, type.id)
        XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: flattened), [typedRef])
        XCTAssertEqual(LibraryMistakeTagPolicy.references(from: flattened), [typedRef])

        try LibraryTagScopeMigration.delete(type, subject: subject, in: context)
        let reassigned = try XCTUnwrap(record.jsonObject)
        let unclassified = LibraryKnowledgePointReference(module: module, name: reference.name)
        XCTAssertEqual(LibraryErrorTypeRepository.types(for: subject, records: try records()), [another])
        XCTAssertEqual(Set(TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: try records())), ["共同考点", "读数"])
        XCTAssertEqual(
            LibraryMistakeTagRepository.tags(subject: subject.rawValue, module: module, typeID: nil, records: try records()),
            ["读数"]
        )
        XCTAssertNil(reassigned["errorTypeID"])
        XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: reassigned), [unclassified])
        XCTAssertEqual(LibraryMistakeTagPolicy.references(from: reassigned), [unclassified])
        XCTAssertEqual(LibraryKnowledgePointGroupRepository.groupID(
            for: reference.name, subject: subject.rawValue, module: module, records: try records()
        ), group.id)
        XCTAssertEqual(reassigned["title"] as? String, "原题")
        XCTAssertEqual(record.module, "综合题")
    }

    func testAnalysisRecoveryRepairsOrphanedTagsAfterAnEarlierMigration() throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        func records() throws -> [StoredRecord] { try context.fetch(FetchDescriptor<StoredRecord>()) }
        let subject = LibraryErrorTypeSubject.dataAnalysis
        let module = LibraryTagScopeMigration.dataAnalysisModule
        let validType = LibraryErrorType(id: "current", name: "增速")
        let deletedTypeID = "removed"
        try LibraryErrorTypeRepository.save([validType], for: subject, module: nil, records: records(), context: context)
        try VerbalReasoningKnowledgePointRepository.add(
            "仅在旧目录的考点", module: module, typeID: deletedTypeID,
            records: records(), context: context, subject: subject.rawValue
        )
        let group = try XCTUnwrap(LibraryKnowledgePointGroupRepository.addGroup(
            "旧分类", subject: subject.rawValue, module: "综合题", typeID: deletedTypeID, category: .mistakeTag,
            records: records(), context: context
        ))
        try LibraryMistakeTagRepository.add(
            "仅在旧目录的错因", subject: subject.rawValue, module: "综合题", typeID: deletedTypeID,
            groupID: group.id, records: records(), context: context
        )
        let receipt = "library_analysis_tag_scope_v1"
        context.insert(StoredRecord(
            collection: "keyvalue", recordID: receipt,
            payload: try JSONSerialization.data(withJSONObject: ["key": receipt, "value": true])
        ))

        func insert(_ id: String, _ values: [String: Any]) throws -> StoredRecord {
            var values = values
            values["subject"] = subject.rawValue
            let record = StoredRecord(
                collection: "errors", recordID: id, payload: try JSONSerialization.data(withJSONObject: values),
                subject: subject.rawValue, module: "单题"
            )
            context.insert(record)
            return record
        }
        let old = try insert("orphaned", [
            "errorTypeID": deletedTypeID,
            "knowledgePointRefs": [LibraryKnowledgePointReference(module: module, typeID: deletedTypeID, name: "漏项").jsonValue],
            "mistakeTagRefs": [LibraryKnowledgePointReference(module: "单题", typeID: deletedTypeID, name: "漏项").jsonValue]
        ])
        let typed = try insert("valid", [
            "errorTypeID": validType.id,
            "mistakeTagRefs": [LibraryKnowledgePointReference(module: module, typeID: validType.id, name: "分母错误").jsonValue]
        ])
        let legacy = try insert("legacy", ["knowledgePoints": ["只剩名称"]])
        let cleared = try insert("cleared", ["knowledgePointRefs": [[String: String]](), "knowledgePoint": "过去的值"])
        try context.save()

        try LibraryTagScopeMigration.flattenAnalysisIfNeeded(in: context)
        let unclassified = LibraryKnowledgePointReference(module: module, name: "漏项")
        let recovered = try XCTUnwrap(old.jsonObject)
        XCTAssertNil(recovered["errorTypeID"])
        XCTAssertEqual(old.module, "单题")
        XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: recovered), [unclassified])
        XCTAssertEqual(LibraryMistakeTagPolicy.references(from: recovered), [unclassified])
        XCTAssertEqual(
            Set(TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: try records())),
            ["仅在旧目录的考点", "漏项", "只剩名称"]
        )
        XCTAssertEqual(
            Set(LibraryMistakeTagRepository.tags(subject: subject.rawValue, module: module, typeID: nil, records: try records())),
            ["仅在旧目录的错因", "漏项"]
        )
        XCTAssertEqual(LibraryKnowledgePointGroupRepository.groupID(
            for: "仅在旧目录的错因", subject: subject.rawValue, module: module, category: .mistakeTag, records: try records()
        ), group.id)
        XCTAssertEqual(typed.jsonObject?["errorTypeID"] as? String, validType.id)
        XCTAssertEqual(
            LibraryMistakeTagRepository.tags(subject: subject.rawValue, module: module, typeID: validType.id, records: try records()),
            ["分母错误"]
        )
        XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: try XCTUnwrap(legacy.jsonObject)), [
            LibraryKnowledgePointReference(module: module, name: "只剩名称")
        ])
        XCTAssertTrue(LibraryKnowledgePointReferencePolicy.references(from: try XCTUnwrap(cleared.jsonObject)).isEmpty)

        let payload = old.payload
        try LibraryTagScopeMigration.flattenAnalysisIfNeeded(in: context)
        XCTAssertEqual(old.payload, payload)
    }

    func testQuantityTypeDeletionPreservesKnowledgePointsInUnclassifiedCatalog() throws {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        func records() throws -> [StoredRecord] { try context.fetch(FetchDescriptor<StoredRecord>()) }
        let type = "工程问题"
        let subject = "数量关系"
        try QuantityQuestionTypeRepository.add(type, records: records(), context: context)
        try TagLibraryRepository.add(
            "效率", kind: .knowledgePoint, module: type, records: records(), context: context, subject: subject
        )
        try TagLibraryRepository.add(
            "效率", kind: .knowledgePoint, module: "", records: records(), context: context, subject: subject
        )
        try TagLibraryRepository.add(
            "轮班", kind: .knowledgePoint, module: type, records: records(), context: context, subject: subject
        )
        try LibraryMistakeTagRepository.add(
            "漏算", subject: subject, module: type, typeID: nil, records: records(), context: context
        )
        let record = StoredRecord(
            collection: "errors", recordID: "quantity-example",
            payload: try JSONSerialization.data(withJSONObject: [
                "subject": subject, "module": type,
                "knowledgePointRefs": [LibraryKnowledgePointReference(module: type, name: "效率").jsonValue],
                "mistakeTagRefs": [LibraryKnowledgePointReference(module: type, name: "漏算").jsonValue]
            ]),
            subject: subject, module: type
        )
        context.insert(record)
        try context.save()

        try QuantityQuestionTypeRepository.delete(type, records: records(), context: context)

        XCTAssertFalse(QuantityQuestionTypeRepository.types(records: try records()).contains(type))
        XCTAssertEqual(TagLibraryRepository.tags(kind: .knowledgePoint, module: "", records: try records()), ["效率", "轮班"])
        XCTAssertTrue(TagLibraryRepository.tags(kind: .knowledgePoint, module: type, records: try records()).isEmpty)
        XCTAssertEqual(LibraryMistakeTagRepository.tags(subject: subject, module: "", typeID: nil, records: try records()), ["漏算"])
        XCTAssertNil(record.module)
        let saved = try XCTUnwrap(record.jsonObject)
        XCTAssertEqual(LibraryKnowledgePointReferencePolicy.references(from: saved), [
            LibraryKnowledgePointReference(module: nil, name: "效率")
        ])
        XCTAssertEqual(LibraryMistakeTagPolicy.references(from: saved), [
            LibraryKnowledgePointReference(module: nil, name: "漏算")
        ])
    }

    func testQuoteRemovesGrayFillAndPreservesColoredHighlight() {
        let text = NSMutableAttributedString(string: "引用高亮")
        text.addAttribute(.backgroundColor, value: UIColor.lightGray, range: NSRange(location: 0, length: 2))
        text.addAttribute(.backgroundColor, value: UIColor.systemYellow, range: NSRange(location: 2, length: 2))
        let rendered = NativeRichTextDisplayRenderer.applyingNoteFormatting(
            to: NativeRichTextDisplayRenderResult(attributedText: text, usedSafeFallback: false),
            sourceHTML: "<blockquote>引用高亮</blockquote>"
        ).attributedText
        XCTAssertNil(rendered.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(rendered.attribute(.backgroundColor, at: 2, effectiveRange: nil) as? UIColor, .systemYellow)
        let paragraph = rendered.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThanOrEqual(paragraph?.headIndent ?? 0, 14)
    }
}
