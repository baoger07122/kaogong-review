import XCTest

final class SpeedInteractionUITests: XCTestCase {
    @MainActor
    func testRootTabBarFrameStaysStableOnFirstAndRepeatedSwitches() async throws {
        try await measureRootTabBarGeometry(assertStable: true)
    }

    @MainActor
    func testRootTabSelectionTracksCustomBarButtons() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let home = app.buttons["root-tab-home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        XCTAssertTrue(home.isSelected)
        for tab in ["library", "review", "questionBank", "settings"] {
            let button = app.buttons["root-tab-\(tab)"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "Missing root tab: \(tab)")
            button.tap()
            XCTAssertTrue(button.isSelected, "Tab should expose selected state after tapping: \(tab)")
            XCTAssertTrue(button.isHittable, "Selected tab should remain interactive: \(tab)")
            XCTAssertFalse(home.isSelected, "Home should clear selection after switching to: \(tab)")
        }
    }

    @MainActor
    func testRootTabBarFrameBaselineDiagnostics() async throws {
        try await measureRootTabBarGeometry(assertStable: false)
    }

    @MainActor
    func testValidTwoDigitRunTransitionsToResultAndOpensExclusions() {
        continueAfterFailure = false
        let app = XCUIApplication()
        addTeardownBlock { app.terminate() }
        app.launch()

        let shortcut = app.buttons["速算练习"].firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
        shortcut.tap()
        let start = app.buttons["speed-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        app.buttons["speed-type-addsub2"].tap()
        start.tap()

        let answer = app.descendants(matching: .any)["speed-answer"].firstMatch
        for completed in 0..<10 {
            XCTAssertTrue(answer.waitForExistence(timeout: 10), "第 \(completed + 1) 题未就绪")
            guard let value = twoDigitAnswer(from: answer.label) else {
                XCTFail("无法从当前题目读取两位数加减式：\(answer.label)")
                return
            }
            for digit in String(value) {
                let key = app.buttons["speed-key-\(digit)"]
                XCTAssertTrue(key.waitForExistence(timeout: 5) && key.isHittable)
                key.tap()
            }
            let submit = app.buttons["speed-key-checkmark"]
            XCTAssertTrue(submit.waitForExistence(timeout: 5) && submit.isHittable)
            submit.tap()
            if completed < 9 {
                XCTAssertTrue(app.staticTexts["\(completed + 2)/10"].waitForExistence(timeout: 5),
                              "正确作答后应进入下一题")
            }
        }

        let resultMenu = app.buttons["speed-result-actions"]
        XCTAssertTrue(resultMenu.waitForExistence(timeout: 10), "最后一题提交后应立即显示结果页菜单")
        resultMenu.tap()
        let edit = app.buttons["speed-result-edit-exclusions"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "结果菜单应提供剔除题目入口")
        edit.tap()
        XCTAssertTrue(app.navigationBars["剔除题目"].waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        XCTAssertTrue(resultMenu.waitForExistence(timeout: 5), "取消后应返回结果页")
    }

    private func twoDigitAnswer(from label: String) -> Int? {
        guard let expression = label.components(separatedBy: " 等于 ").first else { return nil }
        let regex = try! NSRegularExpression(pattern: #"^\s*(\d+)\s*([+−])\s*(\d+)\s*$"#)
        let range = NSRange(expression.startIndex..<expression.endIndex, in: expression)
        guard let match = regex.firstMatch(in: expression, range: range),
              let lhsRange = Range(match.range(at: 1), in: expression),
              let operatorRange = Range(match.range(at: 2), in: expression),
              let rhsRange = Range(match.range(at: 3), in: expression),
              let lhs = Int(expression[lhsRange]), let rhs = Int(expression[rhsRange])
        else { return nil }
        return expression[operatorRange] == "+" ? lhs + rhs : lhs - rhs
    }

    @MainActor
    private func measureRootTabBarGeometry(assertStable: Bool) async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let tabs = ["home", "library", "review", "questionBank", "settings"]
        let tabButtons = tabs.map { app.buttons["root-tab-\($0)"].firstMatch }
        for (tab, button) in zip(tabs, tabButtons) {
            XCTAssertTrue(button.waitForExistence(timeout: 15), "Missing root tab: \(tab)")
        }
        let itemClusterFrame = { () -> CGRect in
            tabButtons.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        }
        let baseline = itemClusterFrame()
        let selectedBaseline = tabButtons[0].frame
        print("TAB_BAR_FRAME source=fiveTabButtonUnion phase=baseline x=\(baseline.minX) y=\(baseline.minY) width=\(baseline.width) height=\(baseline.height)")
        let passes: [(String, [String])] = [
            ("first", ["library", "review", "questionBank", "settings", "home"]),
            ("repeat", ["settings", "questionBank", "review", "library", "home"])
        ]
        for (phase, sequence) in passes {
            for tab in sequence {
                let selectedButton = app.buttons["root-tab-\(tab)"].firstMatch
                selectedButton.tap()
                var frames: [CGRect] = []
                var selectedFrames: [CGRect] = []
                for _ in 0..<12 {
                    frames.append(itemClusterFrame())
                    selectedFrames.append(selectedButton.frame)
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                let minY = frames.map(\.minY).min() ?? baseline.minY
                let maxY = frames.map(\.minY).max() ?? baseline.minY
                let minHeight = frames.map(\.height).min() ?? baseline.height
                let maxHeight = frames.map(\.height).max() ?? baseline.height
                let selectedMinY = selectedFrames.map(\.minY).min() ?? selectedBaseline.minY
                let selectedMaxY = selectedFrames.map(\.minY).max() ?? selectedBaseline.minY
                let selectedMinHeight = selectedFrames.map(\.height).min() ?? selectedBaseline.height
                let selectedMaxHeight = selectedFrames.map(\.height).max() ?? selectedBaseline.height
                print("TAB_BAR_FRAME phase=\(phase) tab=\(tab) yRange=\(minY)...\(maxY) heightRange=\(minHeight)...\(maxHeight) itemYRange=\(selectedMinY)...\(selectedMaxY) itemHeightRange=\(selectedMinHeight)...\(selectedMaxHeight)")
                if assertStable {
                    for frame in frames {
                        XCTAssertEqual(frame.minY, baseline.minY, accuracy: 1.0, "Tab bar vertical position changed during \(phase) switch to \(tab)")
                        XCTAssertEqual(frame.height, baseline.height, accuracy: 1.0, "Tab bar height changed during \(phase) switch to \(tab)")
                    }
                    for frame in selectedFrames {
                        XCTAssertEqual(frame.minY, selectedBaseline.minY, accuracy: 1.0, "Selected tab item moved vertically during \(phase) switch to \(tab)")
                        XCTAssertEqual(frame.height, selectedBaseline.height, accuracy: 1.0, "Selected tab item changed height during \(phase) switch to \(tab)")
                    }
                }
            }
        }
    }

    @MainActor
    func testNavigationEdgeAndPageOwnedTabBar() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let shortcut = app.buttons["速算练习"].firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
        let heading = app.staticTexts["home-page-title"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertLessThan(heading.frame.minY, 90, "Root must not reserve an empty navigation bar")
        shortcut.tap()
        let start = app.buttons["speed-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        let rootLibraryTab = app.buttons["root-tab-library"].firstMatch
        XCTAssertFalse(rootLibraryTab.exists, "System tabs must be hidden on the secondary speed page")
        // A genuine navigation destination retains UIKit's edge-pop gesture.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.002, dy: 0.45))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45))
        edge.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(shortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(rootLibraryTab.waitForExistence(timeout: 5), "System tabs must return on the root page")
        XCTAssertTrue(rootLibraryTab.isHittable)
        shortcut.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        app.buttons["speed-type-addsub2"].tap()
        start.tap()
        XCTAssertTrue(app.buttons["speed-key-2"].waitForExistence(timeout: 5))
        XCTAssertFalse(rootLibraryTab.exists, "System tabs must remain hidden during speed practice")
        // Internal practice states must confirm, not pop the whole destination.
        edge.press(forDuration: 0.05, thenDragTo: end)
        let keepGoing = app.buttons["speed-exit-continue"]
        XCTAssertTrue(keepGoing.waitForExistence(timeout: 3))
        keepGoing.tap()
        XCTAssertTrue(app.buttons["speed-key-2"].isHittable)
        app.buttons["speed-back"].tap()
        app.buttons["speed-exit-confirm"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        XCTAssertFalse(rootLibraryTab.exists, "System tabs must remain hidden on the secondary speed page")
    }

    @MainActor
    func testBlankStartAreaAndSingleDispatchForKeys() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let shortcut = app.buttons["速算练习"].firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
        shortcut.tap()
        let start = app.buttons["speed-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        app.buttons["speed-type-addsub2"].tap()
        if !start.isHittable { app.swipeUp() }
        // Far from centered text, but inside the intended full-width button.
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let two = app.buttons["speed-key-2"]
        XCTAssertTrue(two.waitForExistence(timeout: 10))
        let doodle = app.buttons["speed-doodle-open"]
        XCTAssertTrue(doodle.waitForExistence(timeout: 5))
        doodle.tap()
        let closeDoodle = app.buttons["speed-doodle-close"]
        XCTAssertTrue(closeDoodle.waitForExistence(timeout: 5))
        XCTAssertTrue(closeDoodle.isHittable)
        let eraser = app.buttons["橡皮擦"]
        let pen = app.buttons["画笔"]
        XCTAssertTrue(pen.waitForExistence(timeout: 5))
        let eraserReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == YES"), object: eraser)
        XCTAssertEqual(XCTWaiter.wait(for: [eraserReady], timeout: 5), .completed)
        eraser.tap()
        XCTAssertTrue(eraser.isSelected)
        pen.tap()
        XCTAssertTrue(pen.isSelected)
        XCTAssertFalse(eraser.isSelected)
        closeDoodle.tap()
        XCTAssertTrue(two.waitForExistence(timeout: 5))
        XCTAssertTrue(two.isHittable)
        let answer = app.descendants(matching: .any)["speed-answer"].firstMatch
        func expect(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
            let predicate = NSPredicate(format: "value == %@", value)
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: answer)], timeout: 3)
            XCTAssertEqual(result, .completed, file: file, line: line)
        }
        two.tap()
        expect("2")
        two.tap(withNumberOfTaps: 2, numberOfTouches: 1)
        expect("222")
        app.buttons["speed-key-delete.backward"].tap()
        expect("")
        two.tap()
        expect("2")
        two.tap()
        expect("22")
        app.buttons["speed-key-3"].tap()
        expect("223")
        app.buttons["speed-key-C"].tap()
        expect("22")
        app.buttons["speed-key-delete.backward"].tap()
        expect("")
        app.buttons["speed-key-5"].tap()
        expect("5")
        app.buttons["speed-key-checkmark"].tap()
        expect("")
        two.tap()
        expect("2")
    }

    @MainActor
    func testExitBaselineAndInlineConfirmation() throws {
        continueAfterFailure = false
        for systemAlert in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["-speed-exit-diagnostics"] + (systemAlert ? ["-speed-exit-system-alert"] : [])
            app.launch()
            let shortcut = app.buttons["速算练习"].firstMatch
            XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
            shortcut.tap()
            let start = app.buttons["speed-start"]
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            app.buttons["speed-type-addsub2"].tap()
            for attempt in 0..<2 {
                start.tap()
                let key = app.buttons["speed-key-2"]
                XCTAssertTrue(key.waitForExistence(timeout: 5))
                key.tap()
                let back = app.buttons["speed-back"]
                XCTAssertTrue(back.waitForExistence(timeout: 5))
                back.tap()
                if attempt == 0 {
                    let cancel = systemAlert ? app.alerts.buttons["继续"] : app.buttons["speed-exit-continue"]
                    XCTAssertTrue(cancel.waitForExistence(timeout: 1))
                    cancel.tap()
                    XCTAssertEqual(app.descendants(matching: .any)["speed-answer"].firstMatch.value as? String, "2")
                    back.tap()
                }
                let exit = systemAlert ? app.alerts.buttons["退出"] : app.buttons["speed-exit-confirm"]
                XCTAssertTrue(exit.waitForExistence(timeout: 1))
                exit.tap()
                XCTAssertTrue(start.waitForExistence(timeout: 3))
                let metrics = app.staticTexts["speed-exit-metrics"]
                XCTAssertTrue(metrics.waitForExistence(timeout: 3))
                print("MEASURED \(metrics.label)")
            }
            app.terminate()
        }
    }

    @MainActor
    func testEstimateTwoRowsAndTableEditor() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let shortcut = app.buttons["速算练习"].firstMatch
        XCTAssertTrue(shortcut.waitForExistence(timeout: 15))
        shortcut.tap()
        let type = app.buttons["speed-type-est05"]
        XCTAssertTrue(type.waitForExistence(timeout: 10))
        type.tap()
        app.buttons["speed-start"].tap()
        let exercise = app.descendants(matching: .any)["speed-estimate-exercise"].firstMatch
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        app.buttons["speed-key-2"].tap()
        let inputUpdated = NSPredicate(format: "value == %@", "2")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: inputUpdated, object: exercise)], timeout: 3), .completed)
        app.buttons["speed-back"].tap()
        app.buttons["speed-exit-confirm"].tap()
        app.buttons["估算表"].tap()
        let add = app.buttons["estimate-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        for identifier in ["estimate-minimum", "estimate-maximum", "estimate-value"] {
            XCTAssertTrue(app.textFields[identifier].waitForExistence(timeout: 3))
        }
    }
}
