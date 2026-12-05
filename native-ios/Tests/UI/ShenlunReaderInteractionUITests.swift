import XCTest

final class ShenlunReaderInteractionUITests: XCTestCase {
    @MainActor
    func testPinchZoomKeepsAnnotationCanvasAlignedWithPaper() throws {
        let sessionID = UUID().uuidString
        let app = launchShenlunFixture(sessionID: sessionID, openZoomMenu: true)
        let practice = element(app, identifier: "shenlun-practice-ui-test-\(sessionID)-practice")
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        practice.tap()

        let textReader = element(app, identifier: "shenlun-readable-material")
        XCTAssertTrue(textReader.waitForExistence(timeout: 15))
        let zoom = element(app, identifier: "shenlun-reader-zoom")
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        XCTAssertEqual(zoom.value as? String, "120%")
        let pen = app.buttons["画笔"].firstMatch
        let penReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == YES AND enabled == YES"),
            object: pen
        )
        XCTAssertEqual(XCTWaiter.wait(for: [penReady], timeout: 5), .completed)
        pen.tap()

        let reader = element(app, identifier: "shenlun-material-reader")
        XCTAssertTrue(reader.waitForExistence(timeout: 15))
        let paper = element(app, identifier: "shenlun-material-paper")
        XCTAssertTrue(paper.waitForExistence(timeout: 10))
        let initialPaperWidth = paper.frame.width
        reader.pinch(withScale: 1.5, velocity: 1)
        XCTAssertTrue(zoom.waitForExistence(timeout: 5), "The focused fixture should expose the zoom control")
        zoom.tap()
        let twoHundredPercent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "200%"))
            .firstMatch
        XCTAssertTrue(twoHundredPercent.waitForExistence(timeout: 5))
        twoHundredPercent.tap()
        let paperReachedSelectedZoom = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in paper.frame.width > initialPaperWidth * 1.55 },
            object: paper
        )
        XCTAssertEqual(XCTWaiter.wait(for: [paperReachedSelectedZoom], timeout: 5), .completed)

        let canvasID = "shenlun-page-drawing-ui-test-\(sessionID)-material-ui-test-\(sessionID)-layer"
        let canvas = element(app, identifier: canvasID)
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let fingerDrawing = app.buttons["开启手指涂鸦"].firstMatch
        XCTAssertTrue(fingerDrawing.waitForExistence(timeout: 5))
        let canvasReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == YES"),
            object: fingerDrawing
        )
        XCTAssertEqual(XCTWaiter.wait(for: [canvasReady], timeout: 5), .completed)
        fingerDrawing.tap()
        XCTAssertTrue(app.buttons["关闭手指涂鸦"].waitForExistence(timeout: 5))

        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.38))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.38))
        start.press(forDuration: 0.1, thenDragTo: end)

        let paperFrame = paper.frame
        let canvasFrame = canvas.frame
        XCTAssertGreaterThan(paperFrame.width, 0)
        XCTAssertEqual(canvasFrame.minX, paperFrame.minX, accuracy: 3, "The annotation must track the zoomed page origin")
        XCTAssertEqual(canvasFrame.minY, paperFrame.minY, accuracy: 3, "The annotation must track the zoomed page origin")
        XCTAssertEqual(canvasFrame.width, paperFrame.width, accuracy: 3, "The annotation and paper must use the same zoom scale")
        XCTAssertEqual(canvasFrame.height, paperFrame.height, accuracy: 3, "The annotation and paper must use the same zoom scale")
    }

    @MainActor
    func testRequirementsDrawingRestoresAfterLeavingPractice() throws {
        let sessionID = UUID().uuidString
        let practiceID = "ui-test-\(sessionID)-practice"
        let app = launchShenlunFixture(sessionID: sessionID)
        let practice = element(app, identifier: "shenlun-practice-\(practiceID)")
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        practice.tap()

        let materialID = "shenlun-material-tab-ui-test-\(sessionID)-material"
        let material = app.buttons[materialID].firstMatch
        XCTAssertTrue(material.waitForExistence(timeout: 10))
        let requirements = app.buttons["shenlun-requirements-tab"].firstMatch
        requirements.tap()
        let pen = app.buttons["画笔"].firstMatch
        let expandDoodle = app.buttons["shenlun-doodle-open"].firstMatch
        let layers = app.buttons["shenlun-doodle-layers"].firstMatch
        let more = element(app, identifier: "shenlun-more-actions")
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == YES AND enabled == YES"),
            object: pen
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        XCTAssertFalse(expandDoodle.exists)
        XCTAssertTrue(layers.exists)
        XCTAssertTrue(more.exists)
        XCTAssertEqual(layers.frame.midY, requirements.frame.midY, accuracy: 3)
        if app.frame.width >= 950 {
            XCTAssertEqual(pen.frame.midY, requirements.frame.midY, accuracy: 3)
            XCTAssertLessThan(requirements.frame.midX, pen.frame.midX)
            XCTAssertLessThan(pen.frame.midX, layers.frame.midX)
        }
        XCTAssertLessThan(layers.frame.midX, more.frame.midX)
        layers.tap()
        let closeLayers = app.buttons["关闭"].firstMatch
        XCTAssertTrue(closeLayers.waitForExistence(timeout: 5))
        closeLayers.tap()

        let canvas = element(app, identifier: "shenlun-page-drawing-\(practiceID)-requirements-default")
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let fingerDrawing = app.buttons["开启手指涂鸦"].firstMatch
        XCTAssertTrue(fingerDrawing.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["关闭手指涂鸦"].exists)
        let fingerReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == YES AND enabled == YES"),
            object: fingerDrawing
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fingerReady], timeout: 5), .completed)
        fingerDrawing.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["关闭手指涂鸦"].firstMatch.waitForExistence(timeout: 5))
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.24))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.24))
        start.press(forDuration: 0.1, thenDragTo: end)
        app.buttons["shenlun-doodle-close"].firstMatch.tap()
        XCTAssertTrue(expandDoodle.waitForExistence(timeout: 10))
        expandDoodle.tap()
        XCTAssertTrue(pen.waitForExistence(timeout: 5))
        XCTAssertTrue(canvas.exists)
        XCTAssertTrue(fingerDrawing.exists)
        XCTAssertFalse(app.buttons["关闭手指涂鸦"].exists)

        let annotations = element(app, identifier: "shenlun-annotation-preview-default")
        XCTAssertTrue(annotations.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shenlun-toggle-original-text-paper"].exists)
        material.tap()
        let materialIsClean = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == NO"),
            object: annotations
        )
        XCTAssertEqual(XCTWaiter.wait(for: [materialIsClean], timeout: 5), .completed)

        app.terminate()
        let reopened = launchShenlunFixture(sessionID: sessionID)
        let reopenedPractice = element(reopened, identifier: "shenlun-practice-\(practiceID)")
        XCTAssertTrue(reopenedPractice.waitForExistence(timeout: 15))
        reopenedPractice.tap()
        XCTAssertTrue(reopened.buttons[materialID].firstMatch.waitForExistence(timeout: 10))
        reopened.buttons["shenlun-requirements-tab"].firstMatch.tap()
        let persistedAnnotations = element(reopened, identifier: "shenlun-annotation-preview-default")
        XCTAssertTrue(persistedAnnotations.waitForExistence(timeout: 10))
        XCTAssertFalse(reopened.buttons["shenlun-toggle-original-text-paper"].exists)
        XCTAssertTrue(element(reopened, identifier: "shenlun-material-paper").waitForExistence(timeout: 5))
    }

    @MainActor
    func testAnswerAndReviewTabsSaveTheirOwnFields() throws {
        continueAfterFailure = false
        let sessionID = UUID().uuidString
        let app = launchShenlunFixture(sessionID: sessionID)
        let practice = element(app, identifier: "shenlun-practice-ui-test-\(sessionID)-practice")
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        practice.tap()

        let grid = element(app, identifier: "shenlun-answer-grid")
        let togglePaper = app.buttons["shenlun-toggle-answer-paper"].firstMatch
        XCTAssertTrue(togglePaper.waitForExistence(timeout: 10))
        XCTAssertFalse(grid.exists)
        XCTAssertTrue(app.buttons["记疑惑"].firstMatch.isHittable)
        togglePaper.tap()
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        let answer = app.textViews["shenlun-answer-text"].firstMatch
        XCTAssertFalse(answer.exists, "Opening the paper should not open the keyboard")
        grid.tap()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        answer.tap()
        answer.typeText("Answer after zoom")
        togglePaper.tap()
        XCTAssertFalse(grid.exists)
        XCTAssertFalse(answer.exists)
        togglePaper.tap()
        app.buttons["shenlun-type-answer"].firstMatch.tap()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertEqual(answer.value as? String, "Answer after zoom")
        app.buttons["shenlun-complete-answer"].tap()

        let answerTab = app.buttons["shenlun-review-section-answer"].firstMatch
        let reviewTab = app.buttons["shenlun-review-section-review"].firstMatch
        XCTAssertTrue(answerTab.waitForExistence(timeout: 10))
        XCTAssertTrue(reviewTab.exists)
        let scoreSummary = app.buttons["shenlun-score-summary"].firstMatch
        let score = element(app, identifier: "shenlun-review-score")
        XCTAssertTrue(scoreSummary.exists, "The score should be on the default answer tab")
        XCTAssertFalse(score.exists, "The score field should open only when requested")
        XCTAssertLessThan(
            scoreSummary.frame.minY,
            app.staticTexts["我的作答"].firstMatch.frame.minY,
            "The score card should precede the answer content"
        )
        reviewTab.tap()
        let richTextView = app.textViews["shenlun-review-note"].firstMatch
        let note = richTextView.exists ? richTextView : element(app, identifier: "shenlun-review-note")
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        note.typeText("Independent review note")
        app.buttons["保存本次复盘"].tap()

        answerTab.tap()
        scoreSummary.tap()
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        score.tap()
        score.typeText("18")
        app.buttons["保存成绩"].tap()
        XCTAssertFalse(score.exists, "Saving should return to the compact score")

        reviewTab.tap()
        let restoredNoteView = app.textViews["shenlun-review-note"].firstMatch
        let restoredNote = restoredNoteView.exists ? restoredNoteView : element(app, identifier: "shenlun-review-note")
        XCTAssertTrue(restoredNote.waitForExistence(timeout: 10))
        // The rich-text editor does not promise its rendered plain text as an
        // accessibility value after the view is rebuilt. The repository/model
        // tests cover the stored note content; the UI contract here is the
        // visible save state after returning to the review section.
        XCTAssertTrue(app.staticTexts["已保存"].waitForExistence(timeout: 10))
        app.buttons["保存本次复盘"].tap()
        answerTab.tap()
        scoreSummary.tap()
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        XCTAssertEqual(score.value as? String, "18")
        app.buttons["保存成绩"].tap()

        let normalDisplay = app.buttons["普通"].firstMatch
        XCTAssertTrue(normalDisplay.waitForExistence(timeout: 5))
        normalDisplay.tap()
        let editAnswer = app.buttons["shenlun-edit-completed-answer"].firstMatch
        let answerEditor = app.textViews["shenlun-completed-answer-editor"].firstMatch
        let cancelAnswer = app.buttons["shenlun-cancel-completed-answer"].firstMatch
        let saveAnswer = app.buttons["shenlun-save-completed-answer"].firstMatch
        XCTAssertTrue(editAnswer.waitForExistence(timeout: 10))
        editAnswer.tap()
        XCTAssertTrue(answerEditor.waitForExistence(timeout: 5))
        XCTAssertEqual(answerEditor.value as? String, "Answer after zoom")
        answerEditor.typeText(" discarded")
        cancelAnswer.tap()
        editAnswer.tap()
        XCTAssertTrue(answerEditor.waitForExistence(timeout: 5))
        XCTAssertEqual(answerEditor.value as? String, "Answer after zoom")
        answerEditor.typeText(" revised")
        let canSaveAnswer = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == YES AND enabled == YES AND hittable == YES"),
            object: saveAnswer
        )
        XCTAssertEqual(XCTWaiter.wait(for: [canSaveAnswer], timeout: 10), .completed)
        saveAnswer.tap()
        XCTAssertTrue(editAnswer.waitForExistence(timeout: 10))
        let savedAnswer = app.staticTexts["shenlun-completed-answer-text"].firstMatch
        XCTAssertTrue(savedAnswer.waitForExistence(timeout: 5))
        XCTAssertEqual(savedAnswer.label, "Answer after zoom revised")

        app.buttons["shenlun-review-section-history"].firstMatch.tap()
        let firstAttempt = app.buttons.containing(.staticText, identifier: "第 1 次作答").firstMatch
        XCTAssertTrue(firstAttempt.waitForExistence(timeout: 10))
        firstAttempt.tap()
        XCTAssertTrue(editAnswer.waitForExistence(timeout: 10))
        editAnswer.tap()
        XCTAssertTrue(answerEditor.waitForExistence(timeout: 5))
        XCTAssertEqual(answerEditor.value as? String, "Answer after zoom revised")
        cancelAnswer.tap()
        XCTAssertEqual(savedAnswer.label, "Answer after zoom revised")
        scoreSummary.tap()
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        XCTAssertEqual(score.value as? String, "18")
    }

    @MainActor
    func testDraftDoubtCanBeEditedAndDeletionRenumbersRemainingDoubt() {
        continueAfterFailure = false
        let sessionID = UUID().uuidString
        let app = launchShenlunFixture(sessionID: sessionID)
        let practice = element(app, identifier: "shenlun-practice-ui-test-\(sessionID)-practice")
        XCTAssertTrue(practice.waitForExistence(timeout: 15))
        practice.tap()

        let scroll = app.scrollViews["shenlun-active-answer-scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let add = app.buttons["记疑惑"].firstMatch
        for _ in 0..<4 where !add.isHittable { scroll.swipeUp() }
        XCTAssertTrue(add.isHittable)
        add.tap()

        let editor = app.textViews["shenlun-doubt-text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("First doubt")
        let save = app.buttons["shenlun-doubt-save"]
        save.tap()

        let actions = app.buttons.matching(NSPredicate(format: "label == %@", "疑惑 1 的操作")).firstMatch
        let firstNumber = app.staticTexts["疑惑 1"]
        let secondNumber = app.staticTexts["疑惑 2"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertTrue(firstNumber.exists)
        actions.tap()
        let edit = app.buttons["编辑疑惑"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "First doubt")
        editor.tap()
        editor.typeText(" revised")
        save.tap()
        let updated = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "revised")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["缩放测试材料 · 第 1 页"].exists)

        add.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Second doubt")
        save.tap()
        XCTAssertTrue(secondNumber.waitForExistence(timeout: 5))

        let delete = app.buttons["删除疑惑"].firstMatch
        let confirmation = app.alerts["删除这条疑惑？"]
        actions.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["取消"].tap()
        XCTAssertTrue(updated.exists)
        XCTAssertTrue(secondNumber.exists)

        actions.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["删除"].tap()
        let renumbered = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in firstNumber.exists && !secondNumber.exists && !updated.exists },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [renumbered], timeout: 5), .completed)
        actions.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Second doubt")
    }

    @MainActor
    func testNewPaperMaterialEditorUsesAvailableHeightAndKeepsDraftsWhenSwitching() {
        let app = launchShenlunFixture(sessionID: UUID().uuidString)
        let paperTab = app.buttons["shenlun-entry-paper"]
        XCTAssertTrue(paperTab.waitForExistence(timeout: 10))
        paperTab.tap()
        app.buttons["shenlun-add-practice"].tap()

        let addMaterial = app.buttons["shenlun-paper-add-material"]
        let newText = app.buttons["新增文字材料"].firstMatch
        XCTAssertTrue(addMaterial.waitForExistence(timeout: 5))
        addMaterial.tap()
        XCTAssertTrue(newText.waitForExistence(timeout: 5))
        newText.tap()

        let first = app.textViews["shenlun-material-text-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(first.frame.height, 240)
        first.tap()
        first.typeText("First material\nSecond paragraph")

        addMaterial.tap()
        XCTAssertTrue(newText.waitForExistence(timeout: 5))
        newText.tap()
        let second = app.textViews["shenlun-material-text-1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        second.typeText("Second material")

        app.buttons["shenlun-paper-material-0"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, "First material\nSecond paragraph")
        app.buttons["shenlun-paper-material-1"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(second.value as? String, "Second material")
    }

    @MainActor
    private func launchShenlunFixture(sessionID: String, openZoomMenu: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [ShenlunReaderUITestLaunchArgument.enabled,
                               "--shenlun-reader-ui-test-session=\(sessionID)"]
        if openZoomMenu { app.launchArguments.append(ShenlunReaderUITestLaunchArgument.zoomMenu) }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let tab = app.buttons["root-tab-shenlun"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }
}

private enum ShenlunReaderUITestLaunchArgument {
    static let enabled = "--shenlun-reader-ui-test"
    static let zoomMenu = "--shenlun-reader-zoom-ui-test"
}
