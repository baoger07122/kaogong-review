import Foundation

@main
struct LibraryDataAnalysisMaterialLayoutBehavior {
    static func main() {
        let source = "  已有两格缩进\r\n未缩进正文  保留连续空格\r\n\r\n第三段"
        let paragraphs = LibraryDataAnalysisMaterialLayout.paragraphs(from: source)
        expect(paragraphs == ["已有两格缩进", "未缩进正文  保留连续空格", "", "第三段"], "normalize existing leading indentation at display time while preserving internal spaces and paragraph boundaries")

        let html = LibraryDataAnalysisMaterialLayout.paragraphs(from: "<p>&nbsp;&nbsp;甲 &amp; 乙</p><p>第二段<br>续行</p>")
        expect(html == ["甲 & 乙", "第二段", "续行", ""], "decode HTML before normalizing leading indentation")
        expect(LibraryDataAnalysisMaterialLayout.paragraphs(from: " \t\u{3000}") == [""], "whitespace-only materials stay blank")
        expect(LibraryDataAnalysisMaterialLayout.paragraphs(from: "甲\u{2029}　乙\u{2028}\t丙") == ["甲", "乙", "丙"], "recognize Unicode paragraph and line separators")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError(message) }
    }
}
