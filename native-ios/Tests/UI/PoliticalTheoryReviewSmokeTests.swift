import XCTest

final class PoliticalTheoryReviewSmokeTests: XCTestCase {
    @MainActor
    func testReviewUpdatesHomeAndPersistsAcrossLaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let word = app.buttons["home-shortcut-word-review"]
        let politics = app.buttons["home-shortcut-political-theory"]
        XCTAssertTrue(word.waitForExistence(timeout: 15))
        XCTAssertTrue(politics.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(politics.frame.midX, word.frame.midX)
        XCTAssertEqual(politics.label, "政治理论，待复习 4 项")

        politics.tap()
        app.buttons["开始复习"].tap()
        let firstQuestion = app.staticTexts["二十届中央纪委五次全会关于推进全面从严治党的「三个更加」，分别指向哪三项工作？"]
        XCTAssertTrue(firstQuestion.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["答题要点"].exists)

        app.buttons["显示答案"].tap()
        XCTAssertTrue(app.staticTexts["答题要点"].exists)
        app.buttons["记住了"].tap()
        XCTAssertTrue(app.staticTexts["维护党中央权威和集中统一领导的一项根本要求是什么？"].exists)
        XCTAssertFalse(app.staticTexts["答题要点"].exists)

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(politics.waitForExistence(timeout: 5))
        XCTAssertEqual(politics.label, "政治理论，待复习 3 项")

        app.terminate()
        app.launch()
        XCTAssertTrue(politics.waitForExistence(timeout: 15))
        XCTAssertEqual(politics.label, "政治理论，待复习 3 项")
        politics.tap()
        app.buttons["开始复习"].tap()
        XCTAssertFalse(firstQuestion.exists)

        for _ in 0..<3 {
            let reveal = app.buttons["显示答案"]
            XCTAssertTrue(reveal.waitForExistence(timeout: 5))
            reveal.tap()
            app.buttons["没记住"].tap()
        }
        XCTAssertTrue(app.staticTexts["本轮复习完成"].waitForExistence(timeout: 5))
        app.buttons["返回概览"].tap()
        XCTAssertTrue(app.staticTexts["今天的卡片已复习完"].exists)
    }
}
