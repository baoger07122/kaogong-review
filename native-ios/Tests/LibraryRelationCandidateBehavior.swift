import Foundation

private struct RelationCandidate {
    let collection: String
    let id: String
}

@main
enum LibraryRelationCandidateBehavior {
    static func main() throws {
        let mixedCandidates = [
            RelationCandidate(collection: "errors", id: "question-stem"),
            RelationCandidate(collection: "words", id: "word-1"),
            RelationCandidate(collection: "notes", id: "note-1"),
            RelationCandidate(collection: "words", id: "word-2")
        ]

        let visibleWords = mixedCandidates.filter {
            LibraryRelationCandidateScope.includes(
                candidateCollection: $0.collection,
                targetCollection: "words"
            )
        }

        precondition(visibleWords.map(\.id) == ["word-1", "word-2"], "word relation candidates must exclude mixed error and note records")
        precondition(visibleWords.allSatisfy { $0.collection == "words" }, "only records from the requested collection should be visible")
        precondition(LibraryRelationCandidateScope.includesNote(
            subject: "言语理解", module: "逻辑填空", targetSubject: "言语理解", targetModule: "逻辑填空"
        ))
        precondition(!LibraryRelationCandidateScope.includesNote(
            subject: "言语理解", module: "中心理解", targetSubject: "言语理解", targetModule: "逻辑填空"
        ))
        precondition(!LibraryRelationCandidateScope.includesNote(
            subject: "判断推理", module: "逻辑填空", targetSubject: "言语理解", targetModule: "逻辑填空"
        ))
        precondition(LibraryRelationCandidateScope.includesNote(
            subject: "资料分析", module: "综合题", targetSubject: "资料分析", targetModule: nil
        ))
        precondition(!LibraryRelationCandidateScope.includesNote(
            subject: "言语理解", module: "中心理解", targetSubject: "言语理解", targetModule: ""
        ))

        let words = [
            word("word-1", title: "支持", category: "definition", searchableText: "支持\nSupport"),
            word("word-2", title: "拥护与赞同", category: "comparison", searchableText: "拥护与赞同\n表示支持"),
            word("word-3", title: "维护", category: "definition", searchableText: "维护\nsupport")
        ]
        let meaningMatches = try LibraryRelationCandidate.matching(words, search: "支持", category: nil)
        precondition(meaningMatches.map(\.recordID) == ["word-1", "word-2"], "search must include both titles and comparison text")
        let categoryMatches = try LibraryRelationCandidate.matching(words, search: "SUPPORT", category: "definition")
        precondition(categoryMatches.map(\.recordID) == ["word-1", "word-3"], "search must be case-insensitive and preserve candidate order")
        let categoryOnly = try LibraryRelationCandidate.matching(words, search: "", category: "comparison")
        precondition(categoryOnly.map(\.recordID) == ["word-2"], "clearing text must preserve the active category")
        let all = try LibraryRelationCandidate.matching(words, search: "", category: nil)
        precondition(all.map(\.recordID) == words.map(\.recordID), "clearing all filters must restore the full list")
    }

    private static func word(
        _ id: String,
        title: String,
        category: String,
        searchableText: String
    ) -> LibraryRelationCandidate {
        LibraryRelationCandidate(
            id: "words:\(id)",
            recordID: id,
            title: title,
            tags: "",
            category: category,
            questionSource: "",
            questionNumber: "",
            searchableText: searchableText
        )
    }
}
