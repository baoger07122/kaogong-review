import Foundation
import Combine
import SwiftData
import XCTest
@testable import KaogongReviewNative

@MainActor
final class LibraryDoodleExitSessionTests: XCTestCase {
    func testOrdinaryAndSplitDoodleWritesHandOffTheExactCurrentDetail() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: StoredRecord.self, configurations: [configuration])
        let context = container.mainContext
        let cache = LibraryErrorDetailWarmCache.preparedDoodleWrite
        cache.reset()
        defer { cache.reset() }
        let payload = try JSONSerialization.data(withJSONObject: [
            "question": "错题正文",
            "status": "未掌握",
            "knowledgePoints": ["平移"]
        ], options: [.sortedKeys])
        let record = StoredRecord(collection: "errors", recordID: "doodle-handoff", payload: payload)
        context.insert(record)
        try context.save()

        var previous = LibraryDetailPayloadKey(record: record)
        var handoffs = 0
        let observer: LibraryDoodlePersistence.CommitObserver = { oldKey, newKey, _ in
            XCTAssertEqual(oldKey, previous)
            XCTAssertEqual(newKey, LibraryDetailPayloadKey(record: record))
            let prepared = cache.prepared(for: record)
            XCTAssertEqual(prepared?.key, newKey)
            XCTAssertEqual(prepared?.object["status"] as? String, "未掌握")
            XCTAssertEqual(prepared?.object["knowledgePoints"] as? [String], ["平移"])
            previous = newKey
            handoffs += 1
        }

        let ordinaryError = await LibraryDoodlePersistence.save(
            record: record, context: context, drawingData: "stroke", legacyPreviewCleared: false,
            savesPreviewTogether: true, onCommitted: observer
        )
        XCTAssertNil(ordinaryError)
        let key = LibraryDoodleSession.splitDrawingStorageKey(pane: .question, layout: .vertical)
        let splitError = await LibraryDoodlePersistence.saveSplitDrawings(
            record: record, context: context, drawingValues: [key: "split stroke"], onCommitted: observer
        )
        XCTAssertNil(splitError)
        XCTAssertEqual(handoffs, 2)
        var updated = try XCTUnwrap(record.jsonObject)
        XCTAssertEqual(updated["pencilKitData"] as? String, "stroke")
        let splitDrawings = updated["splitDoodleDrawings"] as? [String: [String: String]]
        XCTAssertEqual(splitDrawings?["vertical"]?["question"], "split stroke")

        // A same-size metadata edit must invalidate the cached snapshot even if the timestamp has not changed.
        updated["status"] = "已掌握"
        let editedPayload = try JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys])
        XCTAssertEqual(editedPayload.count, record.payload.count)
        record.replacePayload(editedPayload)
        XCTAssertEqual(LibraryDetailPayloadKey(record: record), previous)
        XCTAssertNil(cache.prepared(for: record))
    }

    func testSplitToolSwitchPublishesOneChangePerCanvasAndSkipsRepeatedSelection() throws {
        let suite = "test.doodle-tools.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let material = PencilDrawingController(defaults: defaults)
        let question = PencilDrawingController(defaults: defaults)
        var materialChanges = 0
        var questionChanges = 0
        let materialObserver = material.$toolSettings.dropFirst().sink { settings in
            materialChanges += 1
            question.applyToolSettings(settings)
        }
        let questionObserver = question.$toolSettings.dropFirst().sink { _ in questionChanges += 1 }
        withExtendedLifetime((materialObserver, questionObserver)) {
            material.selectEraserTool()
            material.selectEraserTool()
            material.selectPenTool()
            material.selectPenTool()
            XCTAssertEqual(materialChanges, 2)
            XCTAssertEqual(questionChanges, 2)
            XCTAssertEqual(material.toolSettings, question.toolSettings)
            XCTAssertFalse(question.eraser)
        }
    }

    func testSplitCanvasesStayMountedOnlyForTheirRecordAndLayout() {
        let session = LibraryDoodleSession()
        let recordID = "errors:split"
        let namespace = "split-test"
        session.present(
            targetRecordID: recordID, drawingData: "", legacyPreviewDataURL: "", source: "test",
            isSplitDrawing: true, splitCanvasHostNamespace: namespace, exitsBeforeEncoding: true
        ) { _, _, _, _ in nil }
        let host = LibraryDoodleSession.splitHostID(namespace: namespace, recordID: recordID, layout: .vertical, pane: .material)
        session.noteSplitCanvasMounted(host)
        session.dismiss()

        XCTAssertTrue(session.retainsSplitCanvas(for: recordID, layout: .vertical, hostID: host))
        XCTAssertFalse(session.retainsSplitCanvas(for: recordID, layout: .horizontal, hostID: host))
        XCTAssertFalse(session.retainsSplitCanvas(for: "errors:somewhere-else", layout: .vertical, hostID: host))
        session.noteSplitCanvasUnmounted(host)
        XCTAssertFalse(session.retainsSplitCanvas(for: recordID, layout: .vertical, hostID: host))
    }

    func testSplitCloseWaitsForBothDrawings() async throws {
        let session = LibraryDoodleSession()
        let recordID = "errors:split"
        let saved = expectation(description: "save receives material and question drawings together")
        var publishMaterial: (() -> Void)?
        var publishQuestion: (() -> Void)?
        session.present(
            targetRecordID: recordID,
            drawingData: "",
            legacyPreviewDataURL: "",
            source: "test",
            isSplitDrawing: true,
            splitCanvasHostNamespace: "split-test",
            exitsBeforeEncoding: true
        ) { _, _, _, _ in
            XCTAssertFalse(session.isPresented)
            XCTAssertEqual(session.pendingSplitDrawingValues(), [
                "vertical.material": "material drawing", "vertical.question": "question drawing"
            ])
            saved.fulfill()
            return nil
        }

        let material = session.drawingController(for: .material)
        let question = session.drawingController(for: .question)
        material.installCloseCapture(owner: UUID()) { completion in
            publishMaterial = completion
            return true
        }
        question.installCloseCapture(owner: UUID()) { completion in
            publishQuestion = completion
            return true
        }
        material.undo()
        question.undo()
        session.dismiss()

        XCTAssertFalse(session.isPresented)
        XCTAssertTrue(session.isDismissing)
        session.updateSplitDrawingData("question drawing", for: .question, layout: .vertical, recordID: recordID)
        question.noteUserDrawingPublished()
        try XCTUnwrap(publishQuestion)()
        XCTAssertTrue(session.isDismissing)
        session.updateSplitDrawingData("material drawing", for: .material, layout: .vertical, recordID: recordID)
        material.noteUserDrawingPublished()
        try XCTUnwrap(publishMaterial)()

        await fulfillment(of: [saved], timeout: 1)
        XCTAssertFalse(session.isDismissing)
    }

    func testExitRestoresPageBeforePendingDrawingFinishesEncoding() async throws {
        let session = LibraryDoodleSession()
        let saved = expectation(description: "save receives the final snapshot")
        var finishEncoding: (() -> Void)?
        session.present(
            targetRecordID: "errors:original",
            drawingData: "previous drawing",
            legacyPreviewDataURL: "",
            source: "test",
            exitsBeforeEncoding: true
        ) { drawing, _, _, _ in
            XCTAssertEqual(drawing, "final drawing")
            XCTAssertEqual(session.targetRecordID, "errors:original")
            XCTAssertFalse(session.isPresented)
            saved.fulfill()
            return nil
        }
        session.canvas.controller.installCloseCapture(owner: UUID()) { completion in
            finishEncoding = completion
            return true
        }
        session.canvas.controller.undo()
        session.dismiss()

        XCTAssertFalse(session.isPresented)
        XCTAssertTrue(session.isDismissing)
        let publishSnapshot = try XCTUnwrap(finishEncoding)
        finishEncoding = nil
        session.canvas.drawingData = "final drawing"
        session.canvas.controller.noteUserDrawingPublished()
        publishSnapshot()

        await fulfillment(of: [saved], timeout: 1)
        XCTAssertFalse(session.isDismissing)
    }

    func testFallbackCloseReleasesOverlayWithoutDiscardingMountedCanvas() {
        let session = LibraryDoodleSession()
        let host = "doodle-host"
        let recordID = "errors:original"
        session.present(
            targetRecordID: recordID, drawingData: "", legacyPreviewDataURL: "", source: "test",
            canvasHostID: host, exitsBeforeEncoding: true
        ) { _, _, _, _ in nil }
        session.noteCanvasHostMounted(host)
        session.canvas.controller.undo()
        XCTAssertTrue(session.showsInteractionOverlay)

        // This controller has no fast capture handler, so it must wait for the canvas commit.
        session.dismiss()

        XCTAssertTrue(session.isDismissing)
        XCTAssertTrue(session.isPresented)
        XCTAssertFalse(session.showsInteractionOverlay)
        XCTAssertTrue(session.shouldMountCanvas(for: recordID, hostID: host))
    }

    func testFailedCloseRetriesOriginalDrawingWithoutReopeningPage() async {
        let session = LibraryDoodleSession()
        let failed = expectation(description: "first write fails")
        let retried = expectation(description: "retry writes the same original drawing")
        var writeCount = 0
        session.present(
            targetRecordID: "errors:original",
            drawingData: "",
            legacyPreviewDataURL: "",
            source: "test",
            exitsBeforeEncoding: true
        ) { drawing, _, _, _ in
            XCTAssertEqual(drawing, "unsaved drawing")
            XCTAssertEqual(session.targetRecordID, "errors:original")
            XCTAssertFalse(session.isPresented)
            writeCount += 1
            if writeCount == 1 {
                failed.fulfill()
                return "temporary write error"
            }
            retried.fulfill()
            return nil
        }
        session.canvas.drawingData = "unsaved drawing"
        session.canvas.controller.noteUserDrawingPublished()
        session.dismiss()

        await fulfillment(of: [failed], timeout: 1)
        XCTAssertTrue(session.canRetryCloseSave)
        XCTAssertFalse(session.isPresented)
        session.retryCloseSave()

        await fulfillment(of: [retried], timeout: 1)
        XCTAssertEqual(writeCount, 2)
        XCTAssertFalse(session.canRetryCloseSave)
        XCTAssertFalse(session.isDismissing)
        XCTAssertFalse(session.isPresented)
    }
}
