import Foundation
import CryptoKit

enum WordCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case idiomDefinition = "idiom-def"
    case idiomComparison = "idiom-compare"
    case wordDefinition = "word-def"
    case wordComparison = "word-compare"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .idiomDefinition: "成语释义"
        case .idiomComparison: "成语组辨析"
        case .wordDefinition: "实词释义"
        case .wordComparison: "实词组辨析"
        }
    }
    var shortTitle: String {
        switch self {
        case .idiomDefinition: "成语"
        case .idiomComparison: "成语辨析"
        case .wordDefinition: "实词"
        case .wordComparison: "实词辨析"
        }
    }
    var systemImage: String {
        switch self {
        case .idiomDefinition: "book.closed"
        case .idiomComparison: "arrow.left.arrow.right"
        case .wordDefinition: "textformat"
        case .wordComparison: "rectangle.2.swap"
        }
    }
    var isComparison: Bool { self == .idiomComparison || self == .wordComparison }
}

enum LibraryContentKind: String, CaseIterable, Identifiable, Hashable {
    case errors = "错题"
    case notes = "笔记"
    case stickies = "便签"
    case words = "词语库"

    var id: String { rawValue }

    var collection: String {
        switch self {
        case .errors: "errors"
        case .notes: "notes"
        case .stickies: "stickies"
        case .words: "words"
        }
    }

    var emptyTitle: String {
        switch self {
        case .errors: "还没有错题"
        case .notes: "还没有笔记"
        case .stickies: "这个模块还没有便签"
        case .words: "还没有词语记录"
        }
    }

    var emptyDetail: String {
        switch self {
        case .errors: "当前范围内还没有收录错题"
        case .notes: "当前范围内还没有记录笔记"
        case .stickies: "便签只保存在当前模块内"
        case .words: "词语库仅属于言语理解的逻辑填空模块"
        }
    }
}

enum LibraryCardSize: String, CaseIterable, Identifiable {
    case small = "小"
    case medium = "中"
    case large = "大"

    var id: String { rawValue }
    var columnCount: Int {
        switch self {
        case .small: 3
        case .medium: 2
        case .large: 1
        }
    }

    var questionLineLimit: Int {
        switch self {
        case .small: 2
        case .medium: 3
        case .large: 5
        }
    }

    var imageMaximumHeight: CGFloat {
        switch self {
        case .small: 150
        case .medium: 220
        case .large: 320
        }
    }
}

struct LibraryErrorCardEntry: Hashable {
    let visibleIDs: [String]
    let tapUptime: TimeInterval
}

enum LibraryRoute: Hashable {
    case analysisSetDetail(recordID: String)
    case analysisSetEditor(recordID: String?, source: LibraryReviewSource)
    case editor(kind: LibraryContentKind, recordID: String?)
    case shenlunAdaptation(recordID: String)
    case detail(kind: LibraryContentKind, recordID: String, cardEntry: LibraryErrorCardEntry? = nil)
    case wordMigrationList
    case wordMigrationDetail(recordID: String)
}

enum ShenlunRecordFormat {
    /// The first explicitly versioned payload shape. Records without this key
    /// are legacy data and must be adapted by the user before editing.
    static let currentVersion = 1
    static let backupCollection = "shenlun-adaptation-backup"
}

struct ShenlunAdaptationValues {
    var questionType = ""
    var questionSource = ""
    var questionNumber = ""
    var score = ""
    var totalScore = ""
    var currentAffairsSupplement = ""
    var myAnswer = ""
    var referenceAnswer = ""
    var myAnswerIssues = ""
    var materialsAnalysis = ""
    var reviewNote = ""
    var materials: [String] = []
    var question = ""
}

enum WordEntryKind: String, CaseIterable, Identifiable, Codable {
    case word = "word"
    case collocation = "collocation"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .word: "词语"
        case .collocation: "常见搭配"
        }
    }
}

struct LinkedWordDetailTarget: Identifiable, Hashable {
    let recordID: String
    var id: String { recordID }
}

struct LibraryScope: Equatable {
    var subject: String?
    var module: String?
    var reviewSource: LibraryReviewSource

    init(subject: String? = nil, module: String? = nil, reviewSource: LibraryReviewSource = .real) {
        self.subject = subject
        self.module = subject == SubjectDefinition.dataAnalysisSubject ? nil : module
        self.reviewSource = reviewSource
    }

    var isAll: Bool { subject == nil }
    var hasModuleContext: Bool {
        guard let subject else { return false }
        return module != nil
    }
    var isLogicFill: Bool { subject == "言语理解" && module == "逻辑填空" }

    var title: String {
        if let module { return SubjectDefinition.moduleTitle(module, subject: subject) }
        if let subject { return subject }
        return "全部"
    }

    func contains(_ record: StoredRecord) -> Bool {
        guard let subject else { return true }
        if record.collection == "notes" {
            let indexed = record.subject == nil || (module != nil && record.module == nil) ? record.indexObject : nil
            let recordedSubject = record.subject ?? indexed?["subject"] as? String
            guard recordedSubject == subject || SubjectModuleTitle.normalized(recordedSubject) == subject else { return false }
            guard let module else { return true }
            let recordedModule = record.module ?? indexed?["module"] as? String
            if recordedModule == module { return true }
            return SubjectDefinition.moduleTitle(SubjectModuleTitle.normalized(recordedModule), subject: subject)
                == SubjectDefinition.moduleTitle(module, subject: subject)
        }
        if subject == SubjectDefinition.dataAnalysisSubject {
            return (record.subject ?? record.indexObject?["subject"] as? String) == subject
        }
        guard record.subject == subject else { return false }
        guard let module else { return true }
        return record.module == module
    }
}

struct LibraryPartitionState {
    var scope: LibraryScope
    var expandedSubject: String?
    var kind: LibraryContentKind
    var searchText: String
    var selectedTag: String
    var selectedQuantityType: String
    var selectedErrorType: LibraryErrorTypeFilter
    var renderLimit: Int
    var wordCategory: WordCategory
    var wordSentiment: String
    var wordEntryKind: String
}

struct LibraryImageDisplaySetting: Identifiable, Codable, Equatable, Sendable {
    static let minimumWidthFraction = 0.2
    static let maximumWidthFraction = 1.0
    static let stepWidthFraction = 0.05

    var id: String
    var widthFraction: Double

    init(id: String = UUID().uuidString, widthFraction: Double = 1.0) {
        self.id = id
        self.widthFraction = Self.normalizedWidthFraction(widthFraction)
    }

    var payloadObject: [String: Any] {
        ["id": id, "widthFraction": widthFraction]
    }

    static func normalizedWidthFraction(_ value: Double) -> Double {
        guard value.isFinite else { return maximumWidthFraction }
        let clamped = min(max(value, minimumWidthFraction), maximumWidthFraction)
        return (clamped / stepWidthFraction).rounded() * stepWidthFraction
    }

    static func normalized(_ values: [LibraryImageDisplaySetting], count: Int) -> [LibraryImageDisplaySetting] {
        guard count > 0 else { return [] }
        var usedIDs = Set<String>()
        return (0..<count).map { index in
            let existing = index < values.count ? values[index] : LibraryImageDisplaySetting()
            let candidate = existing.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let id: String
            if !candidate.isEmpty, usedIDs.insert(candidate).inserted {
                id = candidate
            } else {
                let replacement = UUID().uuidString
                usedIDs.insert(replacement)
                id = replacement
            }
            return LibraryImageDisplaySetting(id: id, widthFraction: existing.widthFraction)
        }
    }

    static func normalized(from payload: Any?, count: Int) -> [LibraryImageDisplaySetting] {
        let values = payload as? [[String: Any]] ?? []
        let settings = values.map { value in
            let id = value["id"] as? String ?? ""
            let fraction = (value["widthFraction"] as? NSNumber)?.doubleValue ?? maximumWidthFraction
            return LibraryImageDisplaySetting(id: id, widthFraction: fraction)
        }
        return normalized(settings, count: count)
    }

    static func widthFractions(from payload: Any?, count: Int) -> [Double] {
        let values = payload as? [[String: Any]] ?? []
        return (0..<max(0, count)).map { index in
            guard index < values.count,
                  let number = values[index]["widthFraction"] as? NSNumber else {
                return maximumWidthFraction
            }
            return normalizedWidthFraction(number.doubleValue)
        }
    }

    static func optionWidthFractions(_ values: [Double], images: [String]) -> [Double] {
        images.indices.map { index in
            guard !images[index].isEmpty, values.indices.contains(index) else { return maximumWidthFraction }
            return normalizedWidthFraction(values[index])
        }
    }

    static func optionWidthValues(from payload: Any?) -> [Double] {
        ((payload as? [Any]) ?? []).map { ($0 as? NSNumber)?.doubleValue ?? maximumWidthFraction }
    }
}

struct LibraryCardTopTag: Equatable {
    enum Kind: Equatable { case knowledgePoint, mistakeTag }

    let text: String
    let kind: Kind
    var isStarred = false
}

struct LibraryRecordSnapshot: Identifiable {
    let record: StoredRecord
    let subject: String
    let module: String
    let title: String
    let questionPrompt: String
    let summary: String
    let noteCardPreview: String
    let noteType: String
    let wordCardPreview: String
    let stickyContent: String
    let stickyTag: String
    let tags: [String]
    let status: String?
    let isDifficult: Bool
    let needsReview: Bool
    let createdAt: Date?
    let errorEntryDate: Date?
    let colorHex: String?
    let isPinned: Bool
    let searchableText: String
    let category: String
    let sentiment: String
    let wordEntryKinds: [String]
    let knowledgePoints: [String]
    let cardTopTags: [LibraryCardTopTag]
    var cardTopTagLabels: [String] { cardTopTags.map(\.text) }
    var cardStarredTagLabels: Set<String> { Set(cardTopTags.filter(\.isStarred).map(\.text)) }
    let cardQuestionType: String?
    let errorCause: String
    let quantityErrorCauses: [String]
    let dataAnalysisMaterialText: String
    let reminder: String
    let options: [String]
    let dataAnalysisOptionRows: [String]
    let quantityStructure: String
    let weaknessTags: [String]
    let imageValues: [String]
    let imageIdentities: [String]
    let imageMetadataIDs: [String]
    let imageWidthFractions: [Double]
    let comparisonWords: [String]
    let linkedNoteIDs: [String]
    let logicComparisonGroups: [LogicComparisonDraft]
    let questionSource: String
    let questionNumber: String
    let reviewSource: LibraryReviewSource
    let sourceExamID: String
    let sourceExamTitle: String
    let cardSourceTitle: String

    var id: String { record.compoundID }

    var usesSingleCardImagePreview: Bool {
        Self.usesSingleCardImagePreview(subject: SubjectModuleTitle.normalized(subject))
    }

    static func usesSingleCardImagePreview(subject: String) -> Bool {
        subject == "数量关系" || subject == SubjectDefinition.dataAnalysisSubject
    }

    var usesDataAnalysisMaterialLayout: Bool {
        SubjectModuleTitle.normalized(subject) == SubjectDefinition.dataAnalysisSubject
            && (!dataAnalysisMaterialText.isEmpty || !imageValues.isEmpty || SubjectModuleTitle.normalized(module) == "综合题")
    }

    init(
        record: StoredRecord,
        linkedWordNamesByID: [String: String] = [:],
        sourceExamTitlesByID: [String: String] = [:],
        reviewSource: LibraryReviewSource = .pending,
        includeImages: Bool = false,
        previousImageSnapshot: LibraryRecordSnapshot? = nil,
        knowledgePointNames: Set<String> = [],
        tagDisplaySettings: LibraryTagDisplaySettings = .defaults,
        errorTypes: [LibraryErrorType] = [],
        tagStars: Set<LibraryTagStar> = []
    ) {
        self.record = record
        let object = record.compatibilityIndexObject ?? [:]
        noteType = record.collection == "notes" ? NoteTypeRepository.name(in: object) : ""
        subject = [record.subject, object["subject"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        module = [record.module, object["module"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        cardQuestionType = record.collection == "errors" ? Self.questionTypeTitle(
            subject: subject, module: module, errorTypeID: object["errorTypeID"] as? String, types: errorTypes
        ) : nil
        let titleKeys = record.collection == "errors"
            ? ["question", "title", "name", "text", "content"]
            : ["title", "question", "name", "words", "text", "content"]
        title = record.collection == "notes"
            ? Self.noteTitle(for: record, index: object)
            : (Self.firstText(in: object, keys: titleKeys).map(Self.plainText) ?? "未命名记录")
        questionPrompt = Self.firstText(in: object, keys: ["question"])
            .map(Self.plainText) ?? ""
        let categoryValue = Self.firstText(in: object, keys: ["category", "type"])
            ?? WordCategory.idiomDefinition.rawValue
        let wordSearchBody: String
        if record.collection == "words" {
            let indexedCategory = LibraryWordMigrationPolicy.resolvedCategory(in: object)
            let indexedMeaning = (object["meaning"] as? String) ?? ""
            let wordObject = indexedCategory?.isComparison == false
                && !indexedMeaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? object : (record.jsonObject ?? object)
            let wordCategory = LibraryWordMigrationPolicy.resolvedCategory(in: wordObject)
            let body = LibraryWordMigrationPolicy.originalPreview(in: wordObject, sourceCategory: wordCategory)
            wordSearchBody = LibraryWordCardPreviewText.render(body)
            wordCardPreview = LibraryWordCardPreviewText.cardSummary(
                wordSearchBody,
                title: title,
                isComparison: wordCategory?.isComparison ?? false
            )
        } else {
            wordSearchBody = ""
            wordCardPreview = ""
        }
        let isShenlun = record.collection == "errors"
            && (record.subject == "申论" || object["subject"] as? String == "申论" || (object["isShenlun"] as? Bool) == true)
        let summaryKeys = isShenlun
            ? ["question", "title"]
            : ["judgmentHint", "commonMeaning", "compareNote", "content", "note", "errorNote", "meaning", "myUnderstanding", "relation", "coreDifference", "question"]
        let rawSummary = Self.firstText(in: object, keys: summaryKeys) ?? ""
        summary = record.collection == "words"
            ? LibraryWordCardPreviewText.summary(wordSearchBody)
            : Self.plainText(rawSummary)
        noteCardPreview = record.collection == "notes"
            ? Self.noteCardSummary(Self.firstText(in: object, keys: ["content"]) ?? rawSummary, title: title)
            : ""
        stickyContent = record.collection == "stickies" ? object["content"] as? String ?? "" : ""
        stickyTag = record.collection == "stickies" ? object["tag"] as? String ?? "" : ""
        status = Self.firstText(in: object, keys: ["status", "masteryStatus"])
        isDifficult = (object["isDifficult"] as? Bool) ?? (object["isDifficult"] as? NSNumber)?.boolValue ?? false
        needsReview = (object["needsReview"] as? Bool) ?? (object["needsReview"] as? NSNumber)?.boolValue ?? false
        colorHex = Self.firstText(in: object, keys: ["color", "colorHex"])
        isPinned = (object["pinned"] as? Bool) ?? (object["pinned"] as? NSNumber)?.boolValue ?? false
        let creationDate = record.createdAt ?? Self.date(in: object, keys: ["createdAt"])
        errorEntryDate = record.collection == "errors" ? creationDate : nil
        createdAt = creationDate ?? Self.date(in: object, keys: ["date", "updatedAt"])
        category = categoryValue
        sentiment = Self.firstText(in: object, keys: ["sentiment"]) ?? ""
        var entryKinds: [String] = []
        if let value = object["entryKind"] as? String, !value.isEmpty { entryKinds.append(value) }
        if let terms = object["compareWords"] as? [[String: Any]] {
            entryKinds.append(contentsOf: terms.compactMap { $0["entryKind"] as? String })
        }
        wordEntryKinds = Array(Set(entryKinds))

        var knowledgePointObject = object
        let legacyKnowledgePoint = Self.firstText(in: object, keys: ["knowledgePoint", "point", "topic"]) ?? ""
        let storedKnowledgePoint = (knowledgePointObject["knowledgePoint"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if storedKnowledgePoint == nil || storedKnowledgePoint?.isEmpty == true {
            knowledgePointObject["knowledgePoint"] = legacyKnowledgePoint
        }
        let knowledgeReferences = LibraryKnowledgePointReferencePolicy.references(
            from: knowledgePointObject, fallbackValue: legacyKnowledgePoint, knownNames: knowledgePointNames
        )
        let resolvedKnowledgePoints = LibraryKnowledgePointReferencePolicy.displayNames(from: knowledgeReferences)
            .map(Self.plainText).filter { !$0.isEmpty }
        knowledgePoints = resolvedKnowledgePoints
        let mistakeReferences = LibraryMistakeTagPolicy.references(from: object)
        let mistakeTagNames = LibraryKnowledgePointReferencePolicy.displayNames(from: mistakeReferences)
            .map(Self.plainText).filter { !$0.isEmpty }
        var cardTags: [LibraryCardTopTag] = []
        if tagDisplaySettings.showsKnowledgePointCardHeader {
            let starred = Set(LibraryTagStar.names(
                for: knowledgeReferences, kind: .knowledgePoint, subject: subject, module: module, in: tagStars
            ).map(Self.plainText))
            var seen = Set<String>()
            cardTags += resolvedKnowledgePoints.filter { seen.insert($0).inserted }.map {
                LibraryCardTopTag(text: $0, kind: .knowledgePoint, isStarred: starred.contains($0))
            }
        }
        if tagDisplaySettings.showsMistakeTagCardHeader {
            let starred = Set(LibraryTagStar.names(
                for: mistakeReferences, kind: .mistakeTag, subject: subject, module: module, in: tagStars
            ).map(Self.plainText))
            var seen = Set<String>()
            cardTags += mistakeTagNames.filter { seen.insert($0).inserted }.map {
                LibraryCardTopTag(text: $0, kind: .mistakeTag, isStarred: starred.contains($0))
            }
        }
        cardTopTags = cardTags
        let quantityErrorCauses = record.collection == "errors" && subject == "数量关系"
            ? LibraryQuantityErrorCauseCompatibility.values(in: object)
            : []
        self.quantityErrorCauses = quantityErrorCauses
        errorCause = record.collection == "errors" && subject == "数量关系"
            ? quantityErrorCauses.joined(separator: "\n")
            : record.collection == "errors"
                ? LibraryDataAnalysisCauseLayout.rawCause(in: object)
                : Self.firstText(in: object, keys: ["errorCause", "cause", "reason"]).map(Self.plainText) ?? ""
        dataAnalysisMaterialText = Self.firstText(in: object, keys: ["dataAnalysisMaterialText"])
            .map(Self.plainText) ?? ""
        reminder = Self.firstText(in: object, keys: ["reminder"])
            .map(Self.plainText) ?? ""
        options = (object["options"] as? [String] ?? [])
            .map(Self.plainText)
            .filter { !$0.isEmpty }
        dataAnalysisOptionRows = (object["options"] as? [String] ?? [])
            .prefix(4)
            .enumerated()
            .compactMap { index, value in
                let text = Self.plainText(value)
                guard !text.isEmpty, let letter = UnicodeScalar(65 + index) else { return nil }
                return "\(String(letter)). \(text)"
            }
        quantityStructure = Self.firstText(in: object, keys: ["quantityStructure"])
            .map(Self.plainText) ?? ""
        weaknessTags = (object["weaknessTags"] as? [String] ?? [])
            .map(Self.plainText)
            .filter { !$0.isEmpty }
        // Large image data is intentionally excluded from indexPayload. Only views
        // that actually render images should open the full payload.
        let indexedImageCount = (object["imageCount"] as? NSNumber)?.intValue
        let indexedImageMetadata = object["imageDisplayMetadata"]
        let indexedMetadataIDs = Self.imageMetadataIDs(from: indexedImageMetadata, count: indexedImageCount ?? 0)
        let canReuseImages = includeImages
            && indexedImageCount == previousImageSnapshot?.imageValues.count
            && indexedMetadataIDs.count == (indexedImageCount ?? 0)
            && previousImageSnapshot?.imageMetadataIDs == indexedMetadataIDs
        let imageObject: [String: Any]
        if includeImages && !canReuseImages {
            imageObject = record.jsonObject ?? object
        } else {
            imageObject = object
        }
        if !includeImages {
            imageValues = []
        } else if canReuseImages, let previousImageSnapshot {
            imageValues = previousImageSnapshot.imageValues
        } else if let images = imageObject["images"] as? [String], !images.isEmpty {
            imageValues = images
        } else {
            imageValues = Self.firstText(in: imageObject, keys: ["image"]).map { [$0] } ?? []
        }
        let imageMetadata = imageObject["imageDisplayMetadata"] ?? indexedImageMetadata
        imageMetadataIDs = Self.imageMetadataIDs(from: imageMetadata, count: imageValues.count)
        imageIdentities = Self.imageIdentities(
            metadataIDs: imageMetadataIDs,
            values: imageValues,
            ownerID: record.compoundID,
            previous: previousImageSnapshot
        )
        imageWidthFractions = LibraryImageDisplaySetting.widthFractions(
            from: imageMetadata,
            count: imageValues.count
        )
        let linkedWordIDs = object["linkedWordIds"] as? [String] ?? []
        comparisonWords = linkedWordIDs.compactMap { linkedWordNamesByID[$0] }
        linkedNoteIDs = record.collection == "errors" ? Self.linkedNoteIDs(in: object) : []
        if let groups = object["compareGroups"] as? [[String: Any]] {
            logicComparisonGroups = groups.compactMap { value in
                let words = value["words"] as? String ?? ""
                let relation = value["relation"] as? String ?? ""
                guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !relation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return LogicComparisonDraft(words: words, relation: relation)
            }
        } else {
            logicComparisonGroups = []
        }
        let rawSource = Self.firstText(in: object, keys: ["questionSource", "source"]) ?? ""
        questionSource = Self.plainText(rawSource)
        questionNumber = Self.firstText(in: object, keys: ["questionNumber"])
            .map(Self.plainText) ?? ""
        self.reviewSource = reviewSource
        sourceExamID = Self.firstText(in: object, keys: ["sourceExamId"]) ?? ""
        sourceExamTitle = sourceExamTitlesByID[sourceExamID] ?? ""
        if record.collection != "errors" {
            cardSourceTitle = ""
        } else if reviewSource == .mock, !sourceExamTitle.isEmpty {
            cardSourceTitle = Self.plainText(sourceExamTitle)
        } else {
            cardSourceTitle = Self.cardSourceName(in: rawSource, questionNumber: questionNumber)
        }

        var values: [String] = []
        if record.collection == "words" {
            if let category = WordCategory(rawValue: category) { values.append(category.shortTitle) }
        } else if record.collection == "notes" {
            values.append(noteType)
        } else if let type = Self.firstText(in: object, keys: ["type", "category", "errorCause"]) {
            values.append(type)
        }
        if record.collection == "errors" {
            if isDifficult { values.append("难题") }
            if needsReview { values.append("待复习") }
        }
        values.append(contentsOf: knowledgePoints)
        if record.collection == "errors", subject == "数量关系" {
            values.append(contentsOf: quantityErrorCauses)
        } else {
            values.append(contentsOf: weaknessTags)
        }
        var seen = Set<String>()
        tags = Array(values.filter { !$0.isEmpty && seen.insert($0).inserted })

        let searchableSource = reviewSource == .mock ? sourceExamTitle : questionSource
        var searchValues = record.collection == "words"
            ? [title, wordSearchBody]
            : [title, summary, quantityStructure, dataAnalysisMaterialText, searchableSource, questionNumber, reminder]
        if record.collection == "errors" {
            searchValues.append(errorCause)
        }
        searchValues.append(contentsOf: tags)
        if record.collection == "errors", subject == "数量关系" {
            searchValues.append(contentsOf: quantityErrorCauses)
        } else {
            searchValues.append(contentsOf: weaknessTags)
        }
        if record.collection != "words" {
            searchValues.append(contentsOf: ["pinyin", "meaning", "judgmentHint", "commonMeaning", "example", "compareNote", "myUnderstanding", "collocations", "pos"]
                .compactMap { object[$0] as? String })
            if let terms = object["compareWords"] as? [[String: Any]] {
                searchValues.append(contentsOf: terms.flatMap {
                    [$0["name"] as? String, $0["meaning"] as? String].compactMap { $0 }
                })
            }
        }
        searchableText = searchValues.joined(separator: "\n")
    }

    static func linkedNoteIDs(in object: [String: Any]) -> [String] {
        var seen = Set<String>()
        return (object["linkedNoteIds"] as? [String] ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func noteTitle(for record: StoredRecord, index: [String: Any]? = nil) -> String {
        let keys = ["title", "name", "text"]
        let title = firstText(in: index ?? record.indexObject ?? [:], keys: keys)
            ?? firstText(in: record.jsonObject ?? [:], keys: keys)
        return title.map(plainText) ?? "未命名笔记"
    }

    private static func noteCardSummary(_ source: String, title: String) -> String {
        let paragraphs = source
            .replacingOccurrences(
                of: #"(?is)<(head|style|script|table|h[1-6])\b[^>]*>.*?</\1\s*>|<p\b(?=[^>]*\bdata-native-rich-text-heading-level\s*=)[^>]*>.*?</p\s*>|\[\[NATIVE_[A-Z_]+:[^\]]*\]\]"#,
                with: "\n",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?i)<(?:br\b[^>]*|/(?:p|div|li|blockquote)\s*)>"#,
                with: "\n",
                options: .regularExpression
            )
            .split(whereSeparator: \.isNewline)
        let sectionTitles: Set<String> = ["考点理解", "典型例题", "例题解析", "错因分析", "思路总结", "做题思路"]
        for paragraph in paragraphs {
            let inlineText = paragraph.replacingOccurrences(
                of: #"(?i)</?(?:a|b|em|i|span|strong|sub|sup|u)\b[^>]*>"#,
                with: "",
                options: .regularExpression
            )
            let body = plainText(inlineText)
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
            guard !body.isEmpty, body != title,
                  body.range(of: #"^#{1,6}\s"#, options: .regularExpression) == nil else { continue }
            let sectionTitle = body.replacingOccurrences(
                of: #"^(?:[一二三四五六七八九十]+|[0-9]+)[、.．)）]\s*"#,
                with: "", options: .regularExpression
            ).trimmingCharacters(in: CharacterSet(charactersIn: "：: "))
            guard !sectionTitles.contains(sectionTitle) else { continue }
            let preview = body.prefix(160)
            return preview.endIndex == body.endIndex ? body : String(preview) + "…"
        }
        return ""
    }

    private static func questionTypeTitle(
        subject: String, module: String, errorTypeID: String?, types: [LibraryErrorType]
    ) -> String? {
        let subject = SubjectModuleTitle.normalized(subject)
        if subject == "数量关系" { return QuantityQuestionTypeCatalog.displayName(for: module) }
        let module = SubjectModuleTitle.normalized(module)
        if let typeSubject = LibraryErrorTypeSubject(rawValue: subject),
           let type = types.first(where: { $0.id == errorTypeID && typeSubject.accepts($0, in: module) }) {
            let name = type.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return SubjectDefinition.libraryModuleTitle(module, subject: subject)
    }

    var mockSourceTitleDisplay: String? {
        guard record.collection == "errors", reviewSource == .mock else { return nil }
        let title = Self.abbreviatedMockExamTitle(sourceExamTitle) ?? sourceExamTitle
        return title.isEmpty ? "未关联套卷" : title
    }

    var mockQuestionNumberDisplay: String {
        guard !questionNumber.isEmpty else { return "" }
        return questionNumber.contains("第") || questionNumber.contains("题")
            ? questionNumber
            : "第\(questionNumber)题"
    }

    var sourceDisplay: String {
        if let title = mockSourceTitleDisplay {
            return mockQuestionNumberDisplay.isEmpty ? title : "\(title) · \(mockQuestionNumberDisplay)"
        }
        switch (questionSource.isEmpty, questionNumber.isEmpty) {
        case (false, false): return "\(questionSource)-\(questionNumber)"
        case (false, true): return questionSource
        case (true, false): return questionNumber
        case (true, true): return ""
        }
    }

    private static func cardSourceName(in rawSource: String, questionNumber: String) -> String {
        guard !rawSource.isEmpty else { return "" }
        let number = questionNumber.replacingOccurrences(of: #"^(?:原)?第\s*|\s*题$"#, with: "", options: .regularExpression)
        for row in rawSource.components(separatedBy: .newlines) {
            var source = plainText(row).replacingOccurrences(
                of: #"[\s·／/、，,：:—–-]*(?:原)?第\s*\d+\s*题$|(?:^|[\s·／/、，,：:—–-]+)\d+\s*题$"#,
                with: "",
                options: .regularExpression
            )
            if !number.isEmpty, number.allSatisfy(\.isNumber) {
                let suffix = #"[\s·／/、，,：:—–-]+"# + NSRegularExpression.escapedPattern(for: number) + "$"
                source = source.replacingOccurrences(of: suffix, with: "", options: .regularExpression)
            }
            guard !source.isEmpty, source != number,
                  !(source.count <= 3 && source.allSatisfy(\.isNumber)) else { continue }
            return source
        }
        return ""
    }

    private static func abbreviatedMockExamTitle(_ title: String) -> String? {
        let compact = title.filter { !$0.isWhitespace }
        let pattern = #"^(20\d{2})年?国考.*?(?:第)?([0-9]+|[零〇一二两三四五六七八九十百千]+)季"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: compact, range: NSRange(compact.startIndex..., in: compact)),
              match.numberOfRanges == 3,
              let yearRange = Range(match.range(at: 1), in: compact),
              let seasonRange = Range(match.range(at: 2), in: compact),
              let season = seasonNumber(String(compact[seasonRange]))
        else { return nil }
        return "\(compact[yearRange])国考\(season)季"
    }

    private static func seasonNumber(_ value: String) -> Int? {
        if let arabic = Int(value) { return arabic }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
        var section = 0
        var digit = 0
        for character in value {
            if let number = digits[character] {
                digit = number
            } else if let unit = units[character] {
                section += (digit == 0 ? 1 : digit) * unit
                digit = 0
            } else {
                return nil
            }
        }
        let number = section + digit
        return number > 0 ? number : nil
    }

    private static func firstText(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let text = object[key] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        return nil
    }

    private static func imageMetadataIDs(from payload: Any?, count: Int) -> [String] {
        let values = payload as? [[String: Any]] ?? []
        return (0..<max(0, count)).map { index in
            guard index < values.count else { return "" }
            return (values[index]["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func imageIdentities(
        metadataIDs: [String],
        values: [String],
        ownerID: String,
        previous: LibraryRecordSnapshot?
    ) -> [String] {
        values.indices.map { index in
            let metadataID = metadataIDs.indices.contains(index) ? metadataIDs[index] : ""
            if !metadataID.isEmpty {
            if let previous,
               let previousIndex = previous.imageMetadataIDs.firstIndex(of: metadataID),
                   previous.imageValues.indices.contains(previousIndex),
                   previous.imageIdentities.indices.contains(previousIndex) {
                    if previous.imageValues[previousIndex] == values[index] {
                        return previous.imageIdentities[previousIndex]
                    }
                    return "\(ownerID):\(metadataID):\(contentFingerprint(values[index]))"
                }
                return "\(ownerID):\(metadataID):\(contentFingerprint(values[index]))"
            }
            if let previous,
               previous.imageValues.indices.contains(index),
               previous.imageValues[index] == values[index],
               previous.imageIdentities.indices.contains(index) {
                return previous.imageIdentities[index]
            }
            return "\(ownerID):legacy-\(index):\(contentFingerprint(values[index]))"
        }
    }

    private static func contentFingerprint(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func plainText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "(?:^|\\s)[.#]?[a-zA-Z][^{}\\n]{0,80}\\{[^}]*\\}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let isoDateFormatter = ISO8601DateFormatter()
    private static let fractionalISODateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func date(in object: [String: Any], keys: [String]) -> Date? {
        for key in keys {
            if let value = object[key] as? String,
               let date = isoDateFormatter.date(from: value) ?? fractionalISODateFormatter.date(from: value) {
                return date
            }
            if let value = object[key] as? Double { return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000 : value) }
        }
        return nil
    }
}

enum LibraryWordCardPreviewText {
    private static let definitionLabels: Set<String> = ["词义", "释义", "含义", "引申义", "引申含义"]
    private static let secondaryDefinitionLabels: Set<String> = ["字面意思", "本义", "基本义", "核心侧重", "核心含义"]
    private static let comparisonLabels: Set<String> = ["共同语义", "共同词义", "共同含义", "核心区别", "主要区别"]
    private static let otherHeadings: Set<String> = [
        "词义理解", "词义解释", "词义区别", "近义辨析", "成语辨析", "实词辨析", "具体情境", "同一情境下的具体区别",
        "一眼判断", "判断提示", "统一情境", "情境", "例句", "注意", "用法", "常见搭配", "核心记忆", "可以说"
    ]
    private static let headings = definitionLabels.union(secondaryDefinitionLabels)
        .union(comparisonLabels).union(otherHeadings)
    private static let tableHeaderCells = headings.union(["成语", "词语", "实词", "词语名称", "侧重"])
    private static let placeholders: Set<String> = [
        "图片", "表格", "公式", "内容", "附件无法显示", "其余附件已省略", "…（预览已截断，原内容仍保留）"
    ]

    static func cardSummary(_ text: String, title: String, isComparison: Bool) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasSuffix(" ·") ? String($0.dropLast(2)) : $0 }
            .filter { !$0.isEmpty }
        let fields = lines.map { line in
            let parts = line.replacingOccurrences(
                of: #"^(?:第?[一二三四五六七八九十]+[、.．）)]|[0-9]+[、.．）)])\s*"#,
                with: "",
                options: .regularExpression
            )
            .split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == "：" || $0 == ":" }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            return (label: parts.first ?? "", body: parts.dropFirst().first ?? "")
        }

        func isScaffolding(_ line: String) -> Bool {
            if line == title || placeholders.contains(line) { return true }
            let titleParts = line.split(maxSplits: 1) { $0 == "｜" || $0 == "|" }
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if titleParts.count == 2, titleParts[1] == title,
               ["成语积累", "词语积累", "实词积累"].contains(titleParts[0]) { return true }
            let cells = line.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return cells.count > 1 && cells.allSatisfy { tableHeaderCells.contains($0) }
        }

        func value(for labels: Set<String>) -> String? {
            for (index, field) in fields.enumerated() where labels.contains(field.label) {
                if !field.body.isEmpty, !isScaffolding(field.body) { return field.body }
                let nextIndex = index + 1
                if nextIndex < lines.count, !headings.contains(fields[nextIndex].label),
                   !isScaffolding(lines[nextIndex]) { return lines[nextIndex] }
            }
            return nil
        }

        if isComparison, let comparison = value(for: comparisonLabels) { return comparison }
        if let definition = value(for: definitionLabels) ?? value(for: secondaryDefinitionLabels) {
            return definition
        }
        guard let firstContent = lines.indices.first(where: { index in
            let field = fields[index]
            let isOnlyHeading = headings.contains(field.label) && field.body.isEmpty
            return !isOnlyHeading && !isScaffolding(lines[index])
        }) else { return "" }
        return lines[firstContent]
    }

    static func summary(_ text: String) -> String {
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let prefix = normalized.prefix(120)
        return prefix.endIndex == normalized.endIndex ? normalized : String(prefix) + "…"
    }

    static func render(_ source: String) -> String {
        let tableSeparatedSource = source
            .replacingOccurrences(of: #"<\s*/t[dh]\s*>"#, with: " · ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*/tr\s*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*/h[1-6]\s*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        let content = NativeRichTextFallbackParser.parse(tableSeparatedSource).map { run -> String in
            switch run {
            case .text(let text): return text
            case .styledText(let text, _): return text
            case .table(let encoded), .tableWithMarker(let encoded, _): return tableText(encoded)
            case .image(_), .imageWithMarker(dataURL: _, marker: _): return "图片"
            case .formula(_), .formulaWithMarker(encoded: _, marker: _): return "公式"
            case .placeholder(let label), .opaque(let label, _): return label
            }
        }.joined()
        return content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>|<script[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*(br|/p|/div|/li)\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*/?table\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*/?t[dh]\b[^>]*>"#, with: " · ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*/tr\s*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<\s*p\b[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"[\t ]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    private static func tableText(_ encoded: String) -> String {
        guard encoded.utf8.count <= 64 * 1024,
              let data = Data(base64Encoded: encoded),
              data.count <= 48 * 1024,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cells = object["cells"] as? [[String]] else { return "表格" }
        return cells.map { $0.joined(separator: " · ") }.joined(separator: "\n")
    }
}
