import Foundation

enum AppRoute: Hashable {
    case todoStats
    case studyReport
    case wordReview
    case wordReviewWordDetail(String)
    case politicalTheoryReview
    case speedPractice
    case exams
    case currentAffairs
    case knowledgePoints
    case subject(String)
    case module(subject: String, module: String)
    case errorDetail(String)
    case noteDetail(String)
    case examDetail(String)
}

enum SettingsRoute: Hashable {
    case cloudSync
    case noteTypes
    case stickyTags
    case xingceQuestionTypes
    case xingceQuestionTypeSubject(String)
    case designSystem
}
