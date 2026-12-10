import UIKit
import XCTest
import Vision

final class InlineNoteInteractionUITests: XCTestCase {
    @MainActor
    func testPastingWebLinkReturnsToResponsiveInlineNote() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.typeText("粘贴测试 ")

        let insert = app.buttons["插入"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: 10))
        insert.tap()
        let website = app.buttons["网页链接"].firstMatch
        XCTAssertTrue(website.waitForExistence(timeout: 10))
        website.tap()
        let address = app.textFields["native-web-link-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        let url = "https://example.com/paste-test"
        UIPasteboard.general.string = url
        address.typeKey("v", modifierFlags: .command)
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", url), object: address)
        XCTAssertEqual(XCTWaiter.wait(for: [pasted], timeout: 10), .completed)

        app.buttons["native-web-link-confirm"].tap()
        let inserted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", url), object: note)
        XCTAssertEqual(XCTWaiter.wait(for: [inserted], timeout: 10), .completed)
        XCTAssertEqual(app.state, .runningForeground)
        note.typeText("继续编辑")
        XCTAssertTrue((note.value as? String)?.contains("继续编辑") == true)
    }

    @MainActor
    func testIndependentNoteSavesOnlyWhenDoneIsTapped() {
        continueAfterFailure = false
        let app = XCUIApplication()
        addTeardownBlock { app.terminate() }
        app.launch()

        let library = app.buttons["root-tab-library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 60))
        if !library.isSelected { library.tap() }
        let notes = app.buttons["library-kind-笔记"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 30))
        if !notes.isSelected { notes.tap() }
        let add = app.buttons["library-add-record"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()

        let title = app.descendants(matching: .any)["library-note-document-title"].firstMatch
        let status = app.staticTexts["library-note-document-save-status"]
        let done = app.buttons["library-note-document-done"]
        let back = app.buttons["library-note-document-back"]
        let savedTitle = "Manual note " + String(UUID().uuidString.prefix(8))
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        title.typeText(savedTitle)

        let autoSave = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已保存"), object: status)
        autoSave.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [autoSave], timeout: 2), .completed)
        XCTAssertEqual(status.label, "未保存")
        XCTAssertTrue(done.waitForExistence(timeout: 5) && done.isEnabled)
        done.tap()
        let manualSave = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已保存"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [manualSave], timeout: 10), .completed)
        let readingTitle = app.staticTexts["library-note-document-rendered-title"]
        XCTAssertTrue(readingTitle.waitForExistence(timeout: 10), "保存后应返回同一页的阅读模式")
        XCTAssertEqual(readingTitle.label, savedTitle)
        readingTitle.tap()
        XCTAssertFalse(title.exists)
        XCTAssertFalse(done.exists)
        let menu = app.buttons["library-note-document-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let editNote = app.buttons["library-note-document-edit"]
        XCTAssertTrue(editNote.waitForExistence(timeout: 5))
        editNote.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("changed")
        back.tap()
        let discard = app.buttons["放弃未保存的修改并返回"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", savedTitle)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(readingTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(readingTitle.label, savedTitle, "放弃后应恢复上次手动保存的标题")
        XCTAssertFalse(title.exists, "打开已有笔记应默认阅读")
    }

    @MainActor
    func testIndependentNoteTablesSurviveWrongQuestionLinkRoundTrip() {
        continueAfterFailure = false
        let questionTitle = "Note link target " + String(UUID().uuidString.prefix(8))
        let app = openNewQuestion(questionTitle: questionTitle)
        let detailBack = app.buttons["library-error-detail-back"].firstMatch
        XCTAssertTrue(detailBack.waitForExistence(timeout: 10))
        detailBack.tap()

        let notes = app.buttons["library-kind-笔记"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 15))
        if !notes.isSelected { notes.tap() }
        let addButton = app.buttons["library-add-record"].firstMatch
        XCTAssertTrue(addButton.waitForExistence(timeout: 10) && addButton.isHittable)
        addButton.tap()

        let title = app.descendants(matching: .any)["library-note-document-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        title.typeText("Table return " + String(UUID().uuidString.prefix(8)))
        let note = app.descendants(matching: .any)["library-independent-note-body"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()

        func insertTable(withLink: Bool, marker: String) {
            app.buttons["插入"].firstMatch.tap()
            app.buttons["表格"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["编辑表格"].waitForExistence(timeout: 10), "独立笔记应打开表格编辑 sheet")
            let cell = app.descendants(matching: .any)
                .matching(identifier: "native-rich-text-table-cell-0-0")
                .firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            cell.tap()
            cell.typeText(marker)
            if withLink {
                let linkButton = app.buttons["native-rich-text-table-link-cell"].firstMatch
                XCTAssertTrue(linkButton.waitForExistence(timeout: 5) && linkButton.isEnabled)
                linkButton.tap()
                let target = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", questionTitle)).firstMatch
                XCTAssertTrue(target.waitForExistence(timeout: 10))
                target.tap()
                let insertLink = app.buttons["native-wrong-question-links-confirm"]
                XCTAssertTrue(insertLink.waitForExistence(timeout: 5) && insertLink.isEnabled)
                insertLink.tap()
                let linkPicker = app.navigationBars["插入站内链接"].firstMatch
                let linkPickerClosed = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == false"), object: linkPicker
                )
                XCTAssertEqual(XCTWaiter.wait(for: [linkPickerClosed], timeout: 10), .completed,
                               "确认错题链接后，应先关闭选择页并完成单元格写入")
            }
            let saveTable = app.buttons["native-rich-text-table-save"].firstMatch
            XCTAssertTrue(saveTable.waitForExistence(timeout: 5) && saveTable.isEnabled)
            saveTable.tap()
            let tableEditor = app.navigationBars["编辑表格"].firstMatch
            let tableEditorClosed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: tableEditor
            )
            let closeResult = XCTWaiter.wait(for: [tableEditorClosed], timeout: 10)
            let saveError = app.staticTexts["native-rich-text-table-save-error"]
            XCTAssertEqual(closeResult, .completed,
                           "表格保存后编辑页应关闭；可见错误：\(saveError.exists ? saveError.label : "无"); 应用状态：\(app.state.rawValue)")
        }

        insertTable(withLink: true, marker: "第一张表格")
        insertTable(withLink: false, marker: "第二张表格")
        let done = app.buttons["library-note-document-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5) && done.isEnabled)
        done.tap()

        let reading = app.descendants(matching: .any)
            .matching(identifier: "library-note-document-reading").firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 10))
        let beforeNavigation = app.screenshot()
        let linkObservation = recognizedObservations(in: beforeNavigation).first {
            $0.topCandidates(1).first?.string.contains(questionTitle) == true
        }
        XCTAssertNotNil(linkObservation, "阅读态应绘制表格里的错题链接文字")
        if let box = linkObservation?.boundingBox {
            app.coordinate(withNormalizedOffset: CGVector(dx: box.midX, dy: 1 - box.midY)).tap()
        }

        let linkedDetail = app.descendants(matching: .scrollView)
            .matching(identifier: "library-record-detail-scroll").firstMatch
        XCTAssertTrue(linkedDetail.waitForExistence(timeout: 10), "点击链接后应进入目标错题详情")
        let returnButton = app.buttons["library-error-detail-back"].firstMatch
        XCTAssertTrue(returnButton.waitForExistence(timeout: 5) && returnButton.isHittable)
        returnButton.tap()

        XCTAssertTrue(reading.waitForExistence(timeout: 10), "返回后应回到原笔记阅读页")
        let screenshot = app.screenshot()
        let renderedText = recognizedText(in: screenshot)
        XCTAssertTrue(renderedText.contains("第一张表格"), "返回后第一张表格文字仍应绘制")
        XCTAssertTrue(renderedText.contains("第二张表格"), "返回后第二张表格文字仍应绘制")
        XCTAssertFalse(app.buttons["library-note-document-done"].exists, "返回后不应进入笔记编辑态")
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Independent note tables after wrong-question link round trip"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testOneCharacterDoneAndTopAlignedEditor() throws {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        let back = app.buttons["library-error-detail-back"].firstMatch
        let mode = app.buttons["library-detail-reading-mode"].firstMatch
        let doodle = app.buttons["library-detail-doodle"].firstMatch
        let menu = app.buttons["library-record-actions"].firstMatch
        let headerButtons = [back, mode, doodle, menu]
        for button in headerButtons {
            XCTAssertTrue(button.waitForExistence(timeout: 5) && button.isHittable,
                          "错题详情顶栏按钮不可用：\(button.identifier)")
            XCTAssertEqual(button.frame.midY, back.frame.midY, accuracy: 2)
        }
        let headerCenters = headerButtons.map { $0.frame.midX }

        let placeholder = emptyNoteButton(in: app)
        let firstLineY = placeholder.frame.minY
        placeholder.tap()

        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertLessThan(abs(note.frame.minY - firstLineY), 70,
                          "Empty note editor must start near the first line, not in the middle of its canvas")
        note.tap()
        note.typeText("我")
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()

        let status = app.staticTexts["library-inline-note-save-status"]
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "已保存"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed,
                       "Done must write the note to the record, rather than only retaining a draft")
        let detailTitle = app.descendants(matching: .any)
            .matching(identifier: "library-detail-principal-title")
            .firstMatch
        XCTAssertTrue(detailTitle.waitForExistence(timeout: 5),
                      "Detail must survive saving a nonempty inline note")
        for (button, center) in zip(headerButtons, headerCenters) {
            XCTAssertEqual(button.frame.midX, center, accuracy: 2, "保存笔记后顶栏按钮不应横移")
        }

        XCTAssertTrue(back.exists && back.isHittable, "详情顶栏返回键不可点")
        let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: outside)
        XCTAssertTrue(back.exists, "手指移出返回键后应保留错题详情")

        back.tap()
        let listAdd = app.buttons["library-add-record"].firstMatch
        XCTAssertTrue(listAdd.waitForExistence(timeout: 10), "点按返回后未回到错题列表")
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed)
    }

    @MainActor
    func testTableArrowsKeepInputAndPlaceCaretAtEnd() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()

        let insert = app.buttons["插入"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        app.buttons["表格"].tap()

        let first = app.textViews["第 1 行第 1 列"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.typeText("c")
        XCTAssertEqual((first.value as? String)?.lowercased(), "c")

        let down = app.buttons["下一行单元格"]
        XCTAssertTrue(down.waitForExistence(timeout: 5))
        XCTAssertTrue(down.isEnabled)
        down.tap()
        let second = app.textViews["第 2 行第 1 列"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.typeText("乙")

        app.buttons["上一行单元格"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.typeText("x")
        XCTAssertEqual((first.value as? String)?.lowercased(), "cx")
        app.buttons["下一行单元格"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(second.value as? String, "乙")
    }

    @MainActor
    func testBackspaceExitsEmptyListWithoutRemovingPreviousParagraph() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("甲\n")

        let bullets = app.buttons["无序列表"].firstMatch
        XCTAssertTrue(bullets.waitForExistence(timeout: 5))
        bullets.tap()
        note.typeText(XCUIKeyboardKey.delete.rawValue)
        note.typeText("乙")
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        let status = app.staticTexts["library-inline-note-save-status"]
        let saved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "已保存"),
            object: status
        )
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        let display = app.descendants(matching: .any)
            .matching(identifier: "library-inline-note-display")
            .firstMatch
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        XCTAssertTrue(display.label.contains("甲"), "Backspace must not remove the previous paragraph")
        XCTAssertTrue(display.label.contains("乙"), "Text typed after leaving an empty list must be retained")
    }

    @MainActor
    func testFirstTextInNewNumberedListAndFollowingItemComesAfterMarker() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = app.textViews.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("甲\n")

        let numbers = app.buttons["有序列表"].firstMatch
        XCTAssertTrue(numbers.waitForExistence(timeout: 5))
        numbers.tap()
        note.typeText("乙\n丙")

        let text = (note.value as? String)?.replacingOccurrences(of: "\u{200B}", with: "")
        XCTAssertEqual(text, "甲\n1.\t乙\n2.\t丙")
    }

    @MainActor
    func testCalloutContinuesOnSoftLineThenExitsOnEmptyReturn() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("上文\n")

        let callout = app.buttons["标注"].firstMatch
        XCTAssertTrue(callout.waitForExistence(timeout: 5))
        callout.tap()
        note.typeText("甲\n乙")
        func document() -> String? {
            (note.value as? String)?.replacingOccurrences(of: "\u{200B}", with: "")
        }
        XCTAssertEqual(document(), "上文\n甲\u{2028}乙", "首次回车应在同一个标注中另起一行")

        note.typeText("\n\n正文")
        XCTAssertEqual(document(), "上文\n甲\u{2028}乙\n正文", "空续行的回车应退出标注并保留此前内容")
    }

    @MainActor
    func testQuoteUsesShiftReturnAndInsertMenuForContinuation() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("上文\n")

        let quote = app.buttons["引用"].firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 5))
        quote.tap()
        note.typeText("甲")
        note.typeKey(.return, modifierFlags: .shift)
        note.typeText("乙")

        app.buttons["插入"].firstMatch.tap()
        let softBreak = app.buttons["引用内换行"]
        XCTAssertTrue(softBreak.waitForExistence(timeout: 5))
        softBreak.tap()
        note.typeText("丙\n正文\n")
        quote.tap()
        note.typeText("\n下一段")
        let text = (note.value as? String)?.replacingOccurrences(of: "\u{200B}", with: "")
        XCTAssertEqual(text, "上文\n甲\u{2028}乙\u{2028}丙\n正文\n下一段")
    }

    @MainActor
    func testSingleTapMovesNoteCaret() {
        continueAfterFailure = false
        let app = openQuestionWithEmptyNote()
        emptyNoteButton(in: app).tap()
        let note = inlineNoteEditor(in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("乙")
        note.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 2, dy: 10)).tap()
        note.typeText("甲")
        let movedCaret = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "甲乙"),
            object: note
        )
        XCTAssertEqual(XCTWaiter.wait(for: [movedCaret], timeout: 5), .completed)
    }

    @MainActor
    private func openQuestionWithEmptyNote() -> XCUIApplication {
        let app = openNewQuestion()
        let note = emptyNoteButton(in: app)
        let scroll = app.descendants(matching: .scrollView)
            .matching(identifier: "library-record-detail-scroll")
            .firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 15), "错题详情的阅读区域未就绪")
        for _ in 0..<3 {
            if note.exists, note.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(note.exists && note.isHittable, "已进入错题详情，但空笔记入口不可点")
        return app
    }

    private func emptyNoteButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["library-inline-note-add"].firstMatch
    }

    @MainActor
    private func openNewQuestion(questionTitle: String? = nil) -> XCUIApplication {
        let questionTitle = questionTitle ?? "模拟排查题干 \(String(UUID().uuidString.prefix(8)))"
        let app = XCUIApplication()
        addTeardownBlock { app.terminate() }
        app.launch()

        let library = app.buttons["root-tab-library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 60), "应用启动后未出现错题库入口")
        if !library.isSelected {
            library.tap()
        }

        let errorKind = app.buttons["library-kind-错题"].firstMatch
        XCTAssertTrue(errorKind.waitForExistence(timeout: 30), "错题类型筛选未加载")
        if !errorKind.isSelected {
            errorKind.tap()
        }

        let add = app.buttons["library-add-record"].firstMatch
        let addReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"),
            object: add
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [addReady], timeout: 45),
            .completed,
            "错题新增按钮未在详情入口准备好"
        )
        add.tap()

        let question = app.textViews["library-error-question"]
        XCTAssertTrue(question.waitForExistence(timeout: 30), "错题编辑题干未加载")
        let sourcePicker = app.segmentedControls["library-error-source-segmented-control"]
        let simulatedSource = sourcePicker.buttons["模拟题"]
        XCTAssertTrue(simulatedSource.waitForExistence(timeout: 10), "错题来源选项未加载")
        simulatedSource.tap()
        question.tap()
        question.typeText(questionTitle)
        let questionUpdated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", questionTitle),
            object: question
        )
        XCTAssertEqual(XCTWaiter.wait(for: [questionUpdated], timeout: 10), .completed,
                       "题干输入尚未同步到编辑表单")
        let save = app.buttons["library-record-save"].firstMatch
        let saveEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"),
            object: save
        )
        XCTAssertEqual(XCTWaiter.wait(for: [saveEnabled], timeout: 10), .completed,
                       "题干已输入，但错题保存按钮仍未启用")
        save.tap()

        let scroll = app.descendants(matching: .scrollView)
            .matching(identifier: "library-record-detail-scroll")
            .firstMatch
        if !scroll.waitForExistence(timeout: 15) {
            let saveError = app.descendants(matching: .any).matching(identifier: "library-record-save-error").firstMatch
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Library screen after saving a new question"
            attachment.lifetime = .keepAlways
            self.add(attachment)
            if saveError.exists {
                XCTFail("保存后表单报错：\(saveError.label)")
            } else if save.exists {
                XCTFail("点击保存后仍停留在新增错题表单（\(save.label)）")
            } else {
                XCTFail("已离开新增表单，但未出现错题详情阅读区")
            }
            return app
        }
        let stem = scroll.textViews["library-record-detail-stem"].firstMatch
        XCTAssertTrue(stem.waitForExistence(timeout: 15), "保存后详情未加载题干")
        XCTAssertEqual(stem.value as? String, questionTitle, "保存后应打开刚录入的错题")
        return app
    }

    private func inlineNoteEditor(in app: XCUIApplication) -> XCUIElement {
        app.textViews["library-inline-note-editor"]
    }

    private func recognizedText(in screenshot: XCUIScreenshot) -> String {
        recognizedObservations(in: screenshot)
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private func recognizedObservations(in screenshot: XCUIScreenshot) -> [VNRecognizedTextObservation] {
        guard let image = screenshot.image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results ?? []
        } catch {
            XCTFail("无法读取笔记阅读态截图中的表格文字：\(error)")
            return []
        }
    }
}
