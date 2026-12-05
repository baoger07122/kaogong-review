import Foundation
import SwiftData
import UIKit
import XCTest
@testable import KaogongReviewNative

@MainActor
final class ExamReviewNoteTests: XCTestCase {
    func testReviewBodyCollapsesEmptyParagraphsAndUsesOrdinaryText() throws {
        let html = """
        <p><br></p><p data-note-layout-version="1" data-note-spacing-before="64" data-note-spacing-after="60" data-note-line-spacing="4"><span style="font-size:12pt">需要重点提升的模块</span></p><p><br></p><p>政治理论</p><p><br></p>
        """
        let runs = try XCTUnwrap(NativeRichTextFallbackParser.parseForEditing(html))
        let attributed = try XCTUnwrap(NativeRichTextDisplayRenderer.editableNoteSnapshot(from: runs, sourceHTML: html))
        let render = NativeRichTextDisplayRenderResult(attributedText: attributed, usedSafeFallback: false)

        guard case .plain(let text)? = NativeRichTextDisplayRenderer.compactNoteBody(from: render, fontSize: 14) else {
            return XCTFail("Plain exam notes should use the same text layout as the next action.")
        }
        XCTAssertEqual(text, "需要重点提升的模块\n政治理论")
    }

    func testListBodyCompactsRichParagraphSpacingWhileKeepingTextAndAttachments() throws {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 64
        style.paragraphSpacing = 60
        style.lineSpacing = 12
        style.minimumLineHeight = 50
        let text = NSMutableAttributedString(string: "\n需要重点提升\n\u{00A0}\n", attributes: [
            .font: UIFont.boldSystemFont(ofSize: 12),
            .paragraphStyle: style
        ])
        let attachment = NSTextAttachment()
        text.append(NSAttributedString(attachment: attachment))
        text.append(NSAttributedString(string: "\n"))
        let render = NativeRichTextDisplayRenderResult(attributedText: text, usedSafeFallback: false)

        guard case .formatted(let compact)? = NativeRichTextDisplayRenderer.compactNoteBody(from: render, fontSize: 14) else {
            return XCTFail("The list should retain a formatted snapshot for notes with attachments.")
        }
        let result = compact.attributedText
        XCTAssertEqual(result.string, "需要重点提升\n\u{FFFC}")
        let font = try XCTUnwrap(result.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(font.pointSize, 14)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        let compactStyle = try XCTUnwrap(result.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(compactStyle.paragraphSpacingBefore, 0)
        XCTAssertEqual(compactStyle.paragraphSpacing, 0)
        XCTAssertEqual(compactStyle.lineSpacing, 0)
        XCTAssertEqual(compactStyle.minimumLineHeight, 0)
        XCTAssertTrue(result.attribute(.attachment, at: result.length - 1, effectiveRange: nil) as? NSTextAttachment === attachment)
        XCTAssertEqual(text.string, "\n需要重点提升\n\u{00A0}\n\u{FFFC}\n")
    }

    func testLegacyHTMLDocumentCanProvideEditableTextWithNormalParagraphSpacing() throws {
        let html = """
        <!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
        <html><head><style>p.p1 { margin-bottom: 40px; }</style></head><body>
        <p class="p1">需要重点提升的模块</p>
        <p class="p1"><br></p>
        <p class="p1"><strong>政治理论</strong></p>
        </body></html>
        """
        XCTAssertNil(NativeRichTextFallbackParser.parseForEditing(html))
        let render = NativeRichTextDisplayRenderer.render(html, tableAppearance: .libraryContent)
        XCTAssertTrue(NativeRichTextDisplayRenderer.supportsNativeEditingSnapshot(sourceHTML: html, rendered: render))
        let text = NativeRichTextDisplayRenderer.compactNoteParagraphs(in: render.attributedText)
        XCTAssertEqual(text.string, "需要重点提升的模块\n政治理论")
        let font = try XCTUnwrap(text.attribute(.font, at: text.length - 1, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    func testLegacyNoteAndIndependentSavePreserveOtherPayloadFields() async throws {
        let (container, record) = try savedExam()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let original = ExamReviewNote(in: try XCTUnwrap(record.jsonObject))
        XCTAssertEqual(original.summary, "保留原来的富文本")
        XCTAssertEqual(original.nextAction, "")

        let note = ExamReviewNote(html: original.html, nextAction: "先做资料分析\n保留十分钟检查")
        try await ExamRepository.saveReviewNote(note, replacing: original, in: record, context: context)

        let object = try XCTUnwrap(record.jsonObject)
        XCTAssertEqual(ExamReviewNote(in: object), note)
        XCTAssertEqual(note.summary, "先做资料分析")
        XCTAssertEqual(note.bodyPreview, "保留原来的富文本")
        XCTAssertEqual(note.actionPreview, "先做资料分析")
        XCTAssertNil(record.indexObject?["reviewNote"])
        XCTAssertNil(record.indexObject?["reviewNextAction"])
        XCTAssertEqual(record.indexObject?["score"] as? Int, 65)
        XCTAssertEqual(object["score"] as? Int, 65)
        XCTAssertEqual(object["linkedErrorIds"] as? [String], ["error-1"])
        XCTAssertEqual(object["legacyExtra"] as? String, "保留")

        let verificationContext = ModelContext(container)
        let persisted = try XCTUnwrap(verificationContext.fetch(FetchDescriptor<StoredRecord>()).first)
        let reopenedNote = await ExamReviewNote.read(from: persisted.payload)
        XCTAssertEqual(reopenedNote, note)
    }

    func testStaleDraftCannotReplaceNewerNotesAndScoreEditRetainsThem() async throws {
        let (container, record) = try savedExam()
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let scoreDraft = ExamDraft(record: record)
        let original = ExamReviewNote(in: try XCTUnwrap(record.jsonObject))
        let latest = ExamReviewNote(html: "<p>新备注</p>", nextAction: "重新安排限时")
        try await ExamRepository.saveReviewNote(latest, replacing: original, in: record, context: context)

        let stale = ExamReviewNote(html: "", nextAction: "旧草稿")
        do {
            try await ExamRepository.saveReviewNote(stale, replacing: original, in: record, context: context)
            XCTFail("A stale note draft must not overwrite a newer note.")
        } catch {
            XCTAssertEqual(ExamReviewNote(in: try XCTUnwrap(record.jsonObject)), latest)
        }

        scoreDraft.score = "70"
        _ = try ExamRepository.save(scoreDraft, records: [record], context: context)
        let object = try XCTUnwrap(record.jsonObject)
        XCTAssertEqual(ExamReviewNote(in: object), latest)
        XCTAssertEqual(object["score"] as? Int, 70)
    }

    private func savedExam() throws -> (ModelContainer, StoredRecord) {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: configuration)
        let context = container.mainContext
        let payload = try JSONSerialization.data(withJSONObject: [
            "id": "exam-1",
            "name": "测试套卷",
            "examType": LibraryReviewSource.real.rawValue,
            "score": 65,
            "reviewNote": "<p><strong>保留原来的富文本</strong></p>",
            "linkedErrorIds": ["error-1"],
            "legacyExtra": "保留"
        ] as [String: Any])
        let record = StoredRecord(collection: "exams", recordID: "exam-1", payload: payload)
        context.insert(record)
        try context.save()
        return (container, record)
    }
}
