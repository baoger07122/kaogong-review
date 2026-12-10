#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData

enum LibraryNoteUITestFixture {
    static let questionID = "ui-test-inline-note-question"

    static var questionTitle: String? {
        ProcessInfo.processInfo.environment["KAOGONG_UI_TEST_NOTE_QUESTION"]
    }

    static var includesSavedNote: Bool {
        ProcessInfo.processInfo.environment["KAOGONG_UI_TEST_SAVED_NOTE"] == "1"
    }

    @MainActor
    static func makeContainer(questionTitle: String, includeSavedNote: Bool = false) throws -> ModelContainer {
        let container = try ModelContainer(
            for: StoredRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let timestamp = Date.now
        let payload = try JSONSerialization.data(withJSONObject: [
            "id": questionID,
            "question": questionTitle,
            "subject": "言语理解",
            "module": "逻辑填空",
            "reviewSource": LibraryReviewSource.real.rawValue
        ])
        container.mainContext.insert(StoredRecord(
            collection: "errors", recordID: questionID, payload: payload,
            subject: "言语理解", module: "逻辑填空", createdAt: timestamp, updatedAt: timestamp
        ))
        if includeSavedNote {
            let notePayload = try JSONSerialization.data(withJSONObject: [
                "title": "已保存标题",
                "analysis": "夹具中的已保存正文",
                "subject": "言语理解",
                "module": "逻辑填空",
                "type": "普通笔记"
            ], options: [.sortedKeys])
            container.mainContext.insert(StoredRecord(
                collection: "notes", recordID: "ui-test-saved-note",
                payload: notePayload, subject: "言语理解", module: "逻辑填空",
                createdAt: timestamp, updatedAt: timestamp
            ))
        }
        try container.mainContext.save()
        return container
    }
}
#endif
