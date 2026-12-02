import Foundation

enum LibraryRelationCandidateScope {
    static func includes(candidateCollection: String, targetCollection: String) -> Bool {
        !targetCollection.isEmpty && candidateCollection == targetCollection
    }

    static func includesNote(subject: String, module: String, targetSubject: String, targetModule: String?) -> Bool {
        !targetSubject.isEmpty && subject == targetSubject && (targetModule == nil || module == targetModule)
    }
}

struct LibraryRelationCandidate: Identifiable, Sendable {
    let id: String
    let recordID: String
    let title: String
    let tags: String
    let category: String
    let questionSource: String
    let questionNumber: String
    let searchableText: String
    var isOutsideNoteScope = false

    static func matching(
        _ candidates: [Self],
        search: String,
        category: String?
    ) throws -> [Self] {
        if search.isEmpty, category == nil { return candidates }
        return try candidates.filter { candidate in
            try Task.checkCancellation()
            return (category == nil || candidate.category == category)
                && (search.isEmpty || candidate.searchableText.localizedCaseInsensitiveContains(search))
        }
    }
}
