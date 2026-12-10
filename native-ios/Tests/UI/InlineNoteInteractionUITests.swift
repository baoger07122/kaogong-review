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
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "正文输入后应保留键盘和输入附件栏")
        let formatStrip = app.scrollViews["native-rich-text-format-strip"].firstMatch
        let formatStripReady = formatStrip.waitForExistence(timeout: 8) && formatStrip.isHittable
        if !formatStripReady {
            attachUITestDiagnostics(app: app, name: "link-format-strip-missing",
                                    details: "note=\(String(describing: note.value)); keyboard=\(app.keyboards.firstMatch.exists)")
        }
        XCTAssertTrue(formatStripReady, "输入焦点保持时应能定位键盘附件中的水平格式栏")
        let insert = app.buttons["native-rich-text-insert-menu"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: 8), "格式栏应包含插入菜单")
        for _ in 0..<8 where !insert.isHittable {
            formatStrip.swipeLeft()
        }
        let insertReady = insert.isHittable && app.keyboards.firstMatch.exists
        if !insertReady {
            attachUITestDiagnostics(app: app, name: "link-insert-toolbar-not-hittable",
                                    details: "note=\(String(describing: note.value)); formatStrip=\(formatStrip.frame); insert=\(insert.frame); insertHittable=\(insert.isHittable); keyboard=\(app.keyboards.firstMatch.exists)")
        }
        XCTAssertTrue(insertReady, "横向滚动格式栏后，键盘可见时插入菜单应可点击")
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
        if !waitForValue(url, on: address, timeout: 2) {
            // Simulator Cmd+V can be consumed by the host keyboard bridge. Fall back
            // only to UIKit's real Paste action, never to typing the URL characters.
            address.press(forDuration: 1.0)
            let pasteAction = app.menuItems.matching(NSPredicate(format: "label == %@ OR label == %@", "Paste", "粘贴")).firstMatch
            let pasteButton = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Paste", "粘贴")).firstMatch
            if pasteAction.waitForExistence(timeout: 3) && pasteAction.isHittable {
                pasteAction.tap()
            } else if pasteButton.waitForExistence(timeout: 3) && pasteButton.isHittable {
                pasteButton.tap()
            }
        }
        let pasteSucceeded = waitForValue(url, on: address, timeout: 5)
        if !pasteSucceeded {
            attachPasteFailureDiagnostics(app: app, address: address, clipboard: UIPasteboard.general.string)
        }
        XCTContext.runActivity(named: "Record system paste field state") { activity in
            let state = XCTAttachment(string: "clipboard=\(UIPasteboard.general.string ?? "<empty>")\nfieldValue=\(String(describing: address.value))\nfieldSelected=\(address.isSelected)\nkeyboardVisible=\(app.keyboards.firstMatch.exists)\nappState=\(app.state.rawValue)")
            state.name = "link-paste-input-state"
            activity.add(state)
        }
        XCTAssertTrue(pasteSucceeded, "真实系统粘贴必须将剪贴板中的完整 URL 写入地址栏；当前值：\(String(describing: address.value))")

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
        let app = openFixtureQuestion()
        let detailBack = app.buttons["library-error-detail-back"].firstMatch
        XCTAssertTrue(detailBack.waitForExistence(timeout: 10) && detailBack.isHittable)
        detailBack.tap()

        let notes = app.buttons["library-kind-笔记"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 30))
        if !notes.isSelected { notes.tap() }
        let add = app.buttons["library-add-record"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        add.tap()

        let title = app.textFields["library-note-document-title"].firstMatch
        let status = app.staticTexts["library-note-document-save-status"]
        let done = app.buttons["library-note-document-done"]
        let back = app.buttons["library-note-document-back"]
        let savedTitle = "Manual note " + String(UUID().uuidString.prefix(8))
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        pasteNoteTitle(savedTitle, into: title)
        let unsaved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "未保存"), object: status
        )
        XCTAssertEqual(XCTWaiter.wait(for: [unsaved], timeout: 10), .completed)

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
        pasteNoteTitle("changed", into: title)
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
    func testIndependentSavedNoteEditCanDiscardWithoutSaving() {
        continueAfterFailure = false
        let app = openFixtureQuestion(questionTitle: "Saved note discard fixture", includeSavedNote: true)
        let detailBack = app.buttons["library-error-detail-back"].firstMatch
        XCTAssertTrue(detailBack.waitForExistence(timeout: 10) && detailBack.isHittable)
        detailBack.tap()

        let notes = app.buttons["library-kind-笔记"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        if !notes.isSelected { notes.tap() }
        let savedTitle = "已保存标题"
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", savedTitle)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10) && card.isHittable, "夹具应提供已持久化笔记卡片")
        card.tap()

        let readingTitle = app.staticTexts["library-note-document-rendered-title"]
        let status = app.staticTexts["library-note-document-save-status"]
        XCTAssertTrue(readingTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(readingTitle.label, savedTitle)
        XCTAssertEqual(status.label, "已保存", "进入已保存笔记时应显示其持久化状态")
        let menu = app.buttons["library-note-document-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5) && menu.isHittable)
        menu.tap()
        let edit = app.buttons["library-note-document-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5) && edit.isHittable)
        edit.tap()

        let title = app.textFields["library-note-document-title"].firstMatch
        let back = app.buttons["library-note-document-back"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let draftTitle = "未保存标题-\(UUID().uuidString.prefix(6))"
        pasteNoteTitle(draftTitle, into: title)
        XCTAssertEqual(title.value as? String, draftTitle)
        XCTAssertEqual(status.label, "未保存")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "首次返回前应保持键盘焦点")

        back.tap()
        let discard = app.buttons["放弃未保存的修改并返回"].firstMatch
        let keepEditing = app.buttons["继续编辑"].firstMatch
        let focusedConfirmationVisible = discard.waitForExistence(timeout: 8)
        if !focusedConfirmationVisible {
            attachUITestDiagnostics(app: app, name: "focused-back-missing-confirmation",
                                    details: "title=\(String(describing: title.value)); status=\(status.label); keyboard=\(app.keyboards.firstMatch.exists)")
        }
        XCTAssertTrue(focusedConfirmationVisible, "键盘焦点时点返回应显示放弃确认")
        cancelDiscardPrompt(app: app, discard: discard, keepEditing: keepEditing,
                            title: title, status: status, expectedDraft: draftTitle,
                            diagnosticName: "focused-discard-cancel")

        dismissNoteKeyboard(in: app)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "第二次返回前键盘应处于收起状态")
        back.tap()
        let dismissedConfirmationVisible = discard.waitForExistence(timeout: 8)
        if !dismissedConfirmationVisible {
            attachUITestDiagnostics(app: app, name: "dismissed-back-missing-confirmation",
                                    details: "title=\(String(describing: title.value)); status=\(status.label); keyboard=\(app.keyboards.firstMatch.exists)")
        }
        XCTAssertTrue(dismissedConfirmationVisible, "键盘收起时点返回也应显示放弃确认")
        cancelDiscardPrompt(app: app, discard: discard, keepEditing: keepEditing,
                            title: title, status: status, expectedDraft: draftTitle,
                            diagnosticName: "dismissed-discard-cancel")
        back.tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 8), "再次返回应重新显示放弃确认")
        discard.tap()

        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(readingTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(readingTitle.label, savedTitle, "放弃后重开同一记录必须保留最后一次保存的标题")
        XCTAssertFalse(title.exists, "重开已有笔记应保持阅读模式")
    }

    @MainActor
    private func pasteNoteTitle(_ value: String, into title: XCUIElement) {
        title.tap()
        title.typeKey("a", modifierFlags: .command)
        UIPasteboard.general.string = value
        title.typeKey("v", modifierFlags: .command)
        let titleEntered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [titleEntered], timeout: 10), .completed, "先核对标题输入，再判断保存状态")
    }

    @MainActor
    func testIndependentNoteTablesSurviveWrongQuestionLinkRoundTrip() {
        continueAfterFailure = false
        let questionTitle = "Link target"
        let app = openFixtureQuestion(questionTitle: questionTitle)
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
            let saveReady = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: saveTable
            )
            XCTAssertEqual(XCTWaiter.wait(for: [saveReady], timeout: 10), .completed)
            saveTable.tap()
            let tableEditor = app.navigationBars["编辑表格"].firstMatch
            let tableEditorClosed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: tableEditor
            )
            XCTAssertEqual(XCTWaiter.wait(for: [tableEditorClosed], timeout: 10), .completed, "保存应先关闭表格弹层")
            let commitButton = app.buttons["library-note-document-done"]
            let editorReady = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND isEnabled == true AND hittable == true"), object: commitButton
            )
            XCTAssertEqual(XCTWaiter.wait(for: [editorReady], timeout: 10), .completed, "表格提交后正文应恢复操作")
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
        let app = openFixtureQuestion()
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
    private func openFixtureQuestion(questionTitle: String? = nil, includeSavedNote: Bool = false) -> XCUIApplication {
        let questionTitle = questionTitle ?? "Note fixture"
        let app = XCUIApplication()
        app.launchEnvironment["KAOGONG_UI_TEST_NOTE_QUESTION"] = questionTitle
        if includeSavedNote { app.launchEnvironment["KAOGONG_UI_TEST_SAVED_NOTE"] = "1" }
        addTeardownBlock { app.terminate() }
        app.launch()

        let scroll = app.descendants(matching: .scrollView)
            .matching(identifier: "library-record-detail-scroll")
            .firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 20), "测试数据应通过错题详情路由打开")
        let stem = scroll.textViews["library-record-detail-stem"].firstMatch
        XCTAssertTrue(stem.waitForExistence(timeout: 15), "错题详情应显示固定样本的题干")
        XCTAssertEqual(stem.value as? String, questionTitle)
        return app
    }

    @MainActor
    private func waitForValue(_ expected: String, on element: XCUIElement, timeout: TimeInterval) -> Bool {
        let value = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)
        return XCTWaiter.wait(for: [value], timeout: timeout) == .completed
    }

    @MainActor
    private func attachPasteFailureDiagnostics(app: XCUIApplication, address: XCUIElement, clipboard: String?) {
        attachUITestDiagnostics(app: app, name: "link-paste-failure",
                                details: "clipboard=\(clipboard ?? "<empty>")\nfieldValue=\(String(describing: address.value))\nfieldFrame=\(address.frame)\nfieldHittable=\(address.isHittable)\nkeyboard=\(app.keyboards.firstMatch.debugDescription)")
    }

    @MainActor
    private func attachUITestDiagnostics(app: XCUIApplication, name: String, details: String) {
        XCTContext.runActivity(named: "UI diagnostic: \(name)") { activity in
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "\(name)-screen"
            activity.add(screenshot)
            let state = XCTAttachment(string: "\(details)\nappState=\(app.state.rawValue)\n\(app.debugDescription)")
            state.name = "\(name)-accessibility"
            activity.add(state)
        }
    }

    @MainActor
    private func cancelDiscardPrompt(app: XCUIApplication, discard: XCUIElement, keepEditing: XCUIElement,
                                     title: XCUIElement, status: XCUIElement,
                                     expectedDraft: String, diagnosticName: String) {
        if keepEditing.waitForExistence(timeout: 1) && keepEditing.isHittable {
            keepEditing.tap()
        } else {
            let popover = app.popovers.firstMatch
            let appFrame = app.frame
            let normalizedOffset = CGVector(dx: 0.03, dy: 0.50)
            let outsidePoint = CGPoint(
                x: appFrame.minX + appFrame.width * normalizedOffset.dx,
                y: appFrame.minY + appFrame.height * normalizedOffset.dy
            )
            let controls = app.buttons.allElementsBoundByIndex
                + app.textFields.allElementsBoundByIndex
                + app.textViews.allElementsBoundByIndex
                + app.switches.allElementsBoundByIndex
                + app.sliders.allElementsBoundByIndex
                + app.pickers.allElementsBoundByIndex
            let pointIsOutsidePopover = popover.exists && !popover.frame.contains(outsidePoint)
            let pointHasNoInteractiveControl = !controls.contains {
                $0.exists && $0.isHittable && $0.frame.contains(outsidePoint)
            }
            if !pointIsOutsidePopover || !pointHasNoInteractiveControl {
                attachUITestDiagnostics(app: app, name: "\(diagnosticName)-outside-target-missing",
                                        details: "discard=\(discard.frame); popover=\(popover.exists ? popover.frame.debugDescription : "<no popover>"); app=\(appFrame); outsidePoint=\(outsidePoint); pointIsOutsidePopover=\(pointIsOutsidePopover); pointHasNoInteractiveControl=\(pointHasNoInteractiveControl); status=\(status.frame)")
            }
            XCTAssertTrue(popover.exists, "regular-width iPad 上没有取消动作时，应识别确认弹层")
            XCTAssertTrue(pointIsOutsidePopover, "取消坐标必须在确认弹层之外")
            XCTAssertTrue(pointHasNoInteractiveControl, "取消坐标不得覆盖按钮、输入框等交互控件")
            app.coordinate(withNormalizedOffset: normalizedOffset).tap()
        }

        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: discard)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed, "取消动作后确认弹层应消失")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "取消只关闭确认，不应离开编辑")
        XCTAssertEqual(title.value as? String, expectedDraft, "取消后继续编辑应保留草稿")
        XCTAssertEqual(status.label, "未保存", "取消后原记录仍应处于未保存状态")
    }

    @MainActor
    private func dismissNoteKeyboard(in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        for label in ["隐藏键盘", "收起键盘", "Hide Keyboard", "Dismiss Keyboard"] {
            for key in [keyboard.buttons[label].firstMatch, app.buttons[label].firstMatch] {
                if key.exists && key.isHittable {
                    key.tap()
                    return
                }
            }
        }
        let labelledHideAction = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "hide keyboard")).firstMatch
        if labelledHideAction.exists && labelledHideAction.isHittable {
            labelledHideAction.tap()
            return
        }
        let localisedHideAction = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR identifier CONTAINS[c] %@", "键盘", "keyboard")).firstMatch
        if localisedHideAction.exists && localisedHideAction.isHittable {
            localisedHideAction.tap()
            return
        }
        // Do not tap Return on this multiline editor: it inserts a newline, not a
        // keyboard dismissal. Use the iPad's interactive keyboard dismissal gesture.
        keyboard.swipeDown()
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
