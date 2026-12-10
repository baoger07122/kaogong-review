#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData

enum LibraryNoteUITestFixture {
    static let questionID = "ui-test-inline-note-question"

    static var questionTitle: String? {
        ProcessInfo.processInfo.environment["KAOGONG_UI_TEST_NOTE_QUESTION"]
    }

    @MainActor
    static func makeContainer(questionTitle: String) throws -> ModelContainer {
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
        try container.mainContext.save()
        return container
    }
}
#endif
