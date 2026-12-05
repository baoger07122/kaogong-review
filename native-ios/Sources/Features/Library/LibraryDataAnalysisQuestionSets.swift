import Foundation
import SwiftData

enum LibraryDataAnalysisCategory: String, CaseIterable {
    case single = "单题"
    case set = "套题"
}

struct LibraryDataAnalysisSetQuestionDraft: Sendable {
    var stem = ""
    var options = ["", "", "", ""]
    var correctOption = ""
    var userOption = ""

    var hasStem: Bool { !stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct LibraryDataAnalysisSetMaterial: Codable, Sendable {
    var text = ""
    var images: [String] = []

    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty
    }
}

struct LibraryDataAnalysisQuestionSet: Codable, Sendable {
    let id: String
    var title: String
    let reviewSource: LibraryReviewSource
    var material: LibraryDataAnalysisSetMaterial
    let questionIDs: [String]
    let createdAt: Date
    var updatedAt: Date
}

struct LibraryDataAnalysisSetSummary: Identifiable {
    let id: String
    let title: String
    let source: LibraryReviewSource
    let questionIDs: [String]
    let createdAt: Date?

    init?(record: StoredRecord) {
        guard let index = record.indexObject,
              let title = index["title"] as? String,
              let source = LibraryReviewSource.explicitValue(in: index),
              let questionIDs = index["questionIDs"] as? [String] else { return nil }
        id = record.recordID
        self.title = title
        self.source = source
        self.questionIDs = questionIDs
        createdAt = record.createdAt
    }
}

enum LibraryDataAnalysisSetRepository {
    static let collection = "data_analysis_question_sets"
    static let questionCount = 5

    enum SaveError: LocalizedError {
        case incomplete, recordChanged

        var errorDescription: String? {
            switch self {
            case .incomplete: "请填写套题名称、共用材料和五道题的题干。"
            case .recordChanged: "套题已在其他位置更新，请重新打开后再编辑。"
            }
        }
    }

    static func decode(_ payload: Data) -> LibraryDataAnalysisQuestionSet? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LibraryDataAnalysisQuestionSet.self, from: payload)
    }

    static func load(_ payload: Data) async -> LibraryDataAnalysisQuestionSet? {
        await Task.detached(priority: .userInitiated) { decode(payload) }.value
    }

    @MainActor
    static func create(
        title: String, material: LibraryDataAnalysisSetMaterial, source: LibraryReviewSource,
        questions: [LibraryDataAnalysisSetQuestionDraft], context: ModelContext
    ) async throws -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, material.hasContent, source != .pending,
              questions.count == questionCount, questions.allSatisfy(\.hasStem) else { throw SaveError.incomplete }
        let now = Date.now
        let set = LibraryDataAnalysisQuestionSet(
            id: UUID().uuidString, title: cleanTitle, reviewSource: source, material: material,
            questionIDs: questions.map { _ in UUID().uuidString }, createdAt: now, updatedAt: now
        )
        let payload = try await encode(set)
        let group = StoredRecord(
            collection: collection, recordID: set.id, payload: payload,
            subject: SubjectDefinition.dataAnalysisSubject, createdAt: now, updatedAt: now,
            precomputedIndexPayload: try makeIndex(for: set)
        )
        let members = try zip(set.questionIDs, questions).map { id, question in
            try LibraryRecordRepository.newDataAnalysisSetMember(
                input: question, id: id, setID: set.id, source: source, now: now
            )
        }
        try context.transaction {
            context.insert(group)
            for member in members { context.insert(member) }
        }
        return set.id
    }

    @MainActor
    static func update(
        _ set: LibraryDataAnalysisQuestionSet, title: String, material: LibraryDataAnalysisSetMaterial,
        expectedPayload: Data, context: ModelContext
    ) async throws {
        var updated = set
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.material = material
        guard !updated.title.isEmpty, material.hasContent else { throw SaveError.incomplete }
        updated.updatedAt = .now
        let payload = try await encode(updated)
        let index = try makeIndex(for: updated)
        let compoundID = "\(collection):\(set.id)"
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.compoundID == compoundID })
        try context.transaction {
            guard let record = try context.fetch(descriptor).first, record.payload == expectedPayload else {
                throw SaveError.recordChanged
            }
            record.replacePayload(payload, indexPayload: index)
            record.updatedAt = updated.updatedAt
        }
    }

    private static func encode(_ set: LibraryDataAnalysisQuestionSet) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(set)
        }.value
    }

    private static func makeIndex(for set: LibraryDataAnalysisQuestionSet) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "id": set.id, "title": set.title, "reviewSource": set.reviewSource.rawValue,
            "questionIDs": set.questionIDs
        ])
    }
}
