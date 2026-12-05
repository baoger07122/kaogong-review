import XCTest
@testable import KaogongReviewNative

final class LibraryCardSizePreferencesTests: XCTestCase {
    @MainActor
    func testSizesPersistIndependentlyByModuleAndContentKind() throws {
        let suite = "LibraryCardSizePreferencesTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LibraryCardSizePreferences(defaults: defaults)
        let all = LibraryScope()
        let verbal = LibraryScope(subject: "言语理解")
        let logic = LibraryScope(subject: "言语理解", module: "逻辑填空")
        let comprehension = LibraryScope(subject: "言语理解", module: "中心理解")
        let quantity = LibraryScope(subject: "数量关系")

        defaults.set("小", forKey: "native.library.card-size.v1")
        preferences.set(.large, for: .errors, in: logic)
        preferences.set(.medium, for: .notes, in: logic)
        preferences.set(.medium, for: .errors, in: verbal)
        preferences.set(.large, for: .notes, in: quantity, quantityType: "工程问题")
        preferences.set(.medium, for: .notes, in: quantity, quantityType: "未分类")
        preferences.set(.medium, for: .words, in: logic)

        let reopened = LibraryCardSizePreferences(defaults: defaults)
        XCTAssertEqual(reopened.size(for: .errors, in: logic), .large)
        XCTAssertEqual(reopened.size(for: .notes, in: logic), .medium)
        XCTAssertEqual(reopened.size(for: .errors, in: comprehension), .small)
        XCTAssertEqual(reopened.size(for: .errors, in: verbal), .medium)
        XCTAssertEqual(reopened.size(for: .errors, in: all), .small)
        XCTAssertEqual(
            reopened.size(for: .errors, in: LibraryScope(subject: "言语理解", module: "逻辑填空", reviewSource: .mock)),
            .large
        )
        XCTAssertEqual(reopened.size(for: .notes, in: quantity, quantityType: "工程问题"), .large)
        XCTAssertEqual(reopened.size(for: .notes, in: quantity, quantityType: "未分类"), .medium)
        XCTAssertEqual(reopened.size(for: .notes, in: quantity), .small)
        XCTAssertEqual(reopened.size(for: .stickies, in: comprehension), .medium)
        XCTAssertEqual(defaults.string(forKey: "native.library.card-size.v1"), "小")
    }
}
