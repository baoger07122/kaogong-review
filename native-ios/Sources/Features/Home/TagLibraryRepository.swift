import Foundation
import SwiftData

enum ManagedTagKind: String, CaseIterable, Identifiable, Codable {
    case knowledgePoint = "考点"
    case mistakeTag = "错因标签"
    case errorCause = "错因"

    static let primaryCases: [ManagedTagKind] = [.knowledgePoint, .mistakeTag]

    var displayTitle: String {
        switch self {
        case .knowledgePoint: "考点"
        case .mistakeTag: "错因"
        case .errorCause: "说明"
        }
    }

    var groupCategory: LibraryKnowledgePointGroupCategory? {
        switch self {
        case .knowledgePoint: .knowledgePoint
        case .mistakeTag: .mistakeTag
        case .errorCause: nil
        }
    }

    var id: String { rawValue }
    var recordID: String {
        switch self {
        case .knowledgePoint: "kp_library"
        case .mistakeTag: LibraryMistakeTagRepository.recordID
        case .errorCause: "kp_ec_library"
        }
    }
}

struct LibraryTagRecordPayloadChange: Equatable {
    let collection: String
    let recordID: String
    let beforePayload: Data
    let afterPayload: Data
}

struct LibraryTagMutationResult: Equatable {
    let kind: ManagedTagKind
    let module: String
    let oldName: String
    let newName: String?
    let recordChanges: [LibraryTagRecordPayloadChange]
    var typeID: String? = nil
    var subject: String? = nil
    var destinationModule: String? = nil
    var destinationTypeID: String? = nil
}

enum TagLibraryRepository {
    static let sharedQuantityCauseModule = "数量关系"
    private static let legacyTrapLibraryID = "kp_trap_library"
    private static let mergedTrapLibraryKey = "mergedThinkingTrapLibrary"

    static func tags(kind: ManagedTagKind, module: String, records: [StoredRecord]) -> [String] {
        let library = load(kind: kind, records: records)
        return library[module] ?? []
    }

    static func allTags(kind: ManagedTagKind, records: [StoredRecord]) -> [String: [String]] {
        load(kind: kind, records: records)
    }

    static func stageKnowledgePointMembership(
        _ name: String, module: String, isPresent: Bool, records: [StoredRecord], context: ModelContext
    ) throws {
        var library = load(kind: .knowledgePoint, records: records)
        let existing = library[module] ?? []
        guard existing.contains(name) != isPresent else { return }
        library[module] = isPresent ? existing + [name] : existing.filter { $0 != name }
        try save(library, kind: .knowledgePoint, records: records, context: context, persist: false)
    }

    static func add(
        _ name: String,
        kind: ManagedTagKind,
        module: String,
        records: [StoredRecord],
        context: ModelContext,
        knowledgePointGroupID: String? = nil,
        subject: String = ""
    ) throws {
        try add([name], kind: kind, module: module, records: records, context: context,
                knowledgePointGroupID: knowledgePointGroupID, subject: subject)
    }

    static func add(
        _ names: [String], kind: ManagedTagKind, module: String,
        records: [StoredRecord], context: ModelContext, persist shouldPersist: Bool = true,
        knowledgePointGroupID: String? = nil, subject: String = ""
    ) throws {
        var library = loadWithDefaults(kind: kind, records: records)
        let values = names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !values.isEmpty else { return }
        var changed = false
        var addedValues: [String] = []
        for value in values where !(library[module] ?? []).contains(value) {
            library[module, default: []].append(value)
            addedValues.append(value)
            changed = true
        }
        guard changed else { return }
        guard kind == .knowledgePoint, let knowledgePointGroupID else {
            try save(library, kind: kind, records: records, context: context, persist: shouldPersist)
            return
        }
        let libraryRecord = records.first { $0.collection == "keyvalue" && $0.recordID == kind.recordID }
        let librarySnapshot = libraryRecord.map { ($0.payload, $0.indexPayload, $0.updatedAt) }
        let groupRecord = records.first { $0.collection == "keyvalue" && $0.recordID == LibraryKnowledgePointGroupRepository.recordID }
        let groupSnapshot = groupRecord.map { ($0.payload, $0.indexPayload, $0.updatedAt) }
        do {
            let applyChanges = {
                try save(library, kind: kind, records: records, context: context, persist: false)
                for value in addedValues {
                    try LibraryKnowledgePointGroupRepository.addTagToGroup(
                        value, groupID: knowledgePointGroupID, subject: subject, module: module,
                        records: records, context: context, save: false
                    )
                }
            }
            if shouldPersist {
                try context.transaction { try applyChanges() }
            } else {
                try applyChanges()
            }
        } catch {
            restoreKeyValueRecord(libraryRecord, snapshot: librarySnapshot, recordID: kind.recordID, context: context)
            restoreKeyValueRecord(groupRecord, snapshot: groupSnapshot,
                                  recordID: LibraryKnowledgePointGroupRepository.recordID, context: context)
            throw error
        }
    }

    static func move(_ name: String, direction: Int, kind: ManagedTagKind, module: String, records: [StoredRecord], context: ModelContext) throws {
        guard kind != .knowledgePoint else { return }
        var library = loadWithDefaults(kind: kind, records: records)
        guard var values = library[module], let index = values.firstIndex(of: name) else { return }
        let destination = index + direction
        guard values.indices.contains(destination) else { return }
        values.swapAt(index, destination)
        library[module] = values
        try save(library, kind: kind, records: records, context: context)
    }

    static func reorderKnowledgePoints(
        _ names: [String], module: String, groupID: String? = nil,
        subject: String = "", records: [StoredRecord], context: ModelContext
    ) throws {
        var library = loadWithDefaults(kind: .knowledgePoint, records: records)
        let existing = library[module] ?? []
        let order = LibraryKnowledgePointGroupRepository.mergedOrder(
            displayedOrder: names, groupID: groupID, fullOrder: existing,
            subject: subject, module: module, records: records
        )
        guard order.count == existing.count, Set(order) == Set(existing), order != existing else { return }
        library[module] = order
        try save(library, kind: .knowledgePoint, records: records, context: context)
    }

    @discardableResult
    static func rename(_ oldName: String, to newName: String, kind: ManagedTagKind, module: String, subject: String? = nil, typeID: String? = nil, records: [StoredRecord], context: ModelContext) throws -> LibraryTagMutationResult {
        var library = loadWithDefaults(kind: kind, records: records)
        let value = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != oldName, !(library[module] ?? []).contains(value) else {
            return LibraryTagMutationResult(kind: kind, module: module, oldName: oldName, newName: value, recordChanges: [], typeID: typeID)
        }
        library[module] = (library[module] ?? []).map { $0 == oldName ? value : $0 }
        return try mutate(
            library,
            oldName: oldName,
            newName: value,
            kind: kind,
            module: module,
            subject: subject,
            typeID: typeID,
            records: records,
            context: context
        )
    }

    @discardableResult
    static func delete(_ name: String, kind: ManagedTagKind, module: String, subject: String? = nil, typeID: String? = nil, records: [StoredRecord], context: ModelContext) throws -> LibraryTagMutationResult {
        var library = loadWithDefaults(kind: kind, records: records)
        library[module] = (library[module] ?? []).filter { $0 != name }
        return try mutate(
            library,
            oldName: name,
            newName: nil,
            kind: kind,
            module: module,
            subject: subject,
            typeID: typeID,
            records: records,
            context: context
        )
    }

    private struct PendingRecordChange {
        let record: StoredRecord
        let beforePayload: Data
        let beforeIndexPayload: Data?
        let beforeUpdatedAt: Date?
        let afterPayload: Data
        let afterIndexPayload: Data?
        let updatedAt: Date
    }

    private static func mutate(
        _ library: [String: [String]],
        oldName: String,
        newName: String?,
        kind: ManagedTagKind,
        module: String,
        subject: String?,
        typeID: String?,
        records: [StoredRecord],
        context: ModelContext
    ) throws -> LibraryTagMutationResult {
        let changes = try prepareReferenceChanges(
            oldName: oldName,
            newName: newName,
            kind: kind,
            module: module,
            subject: kind == .knowledgePoint ? subject : nil,
            typeID: kind == .knowledgePoint ? typeID : nil,
            records: records
        )
        let existingLibraryRecord = records.first {
            $0.collection == "keyvalue" && $0.recordID == kind.recordID
        }
        let librarySnapshot = existingLibraryRecord.map {
            (payload: $0.payload, indexPayload: $0.indexPayload, updatedAt: $0.updatedAt)
        }
        let groupRecord = kind == .knowledgePoint
            ? records.first { $0.collection == "keyvalue" && $0.recordID == LibraryKnowledgePointGroupRepository.recordID }
            : nil
        let groupSnapshot = groupRecord.map { ($0.payload, $0.indexPayload, $0.updatedAt) }
        let starWrite: LibraryTagStarRepository.Write?
        if kind == .knowledgePoint {
            starWrite = try LibraryTagStarRepository.prepareReassignment(
                from: LibraryTagStar(kind: kind, subject: subject ?? "", module: module, typeID: typeID, name: oldName),
                to: newName.map { LibraryTagStar(kind: kind, subject: subject ?? "", module: module, typeID: typeID, name: $0) },
                in: context
            )
        } else {
            starWrite = nil
        }

        do {
            try context.transaction {
                try save(library, kind: kind, records: records, context: context, persist: false)
                if kind == .knowledgePoint {
                    try LibraryKnowledgePointGroupRepository.renameTagMember(
                        oldName, to: newName, subject: subject, module: module, typeID: typeID, records: records,
                        context: context, save: false
                    )
                }
                for change in changes {
                    change.record.replacePayload(change.afterPayload, indexPayload: change.afterIndexPayload)
                    change.record.updatedAt = change.updatedAt
                }
                starWrite?.apply(in: context)
            }
        } catch {
            starWrite?.restore(in: context)
            for change in changes {
                change.record.replacePayload(change.beforePayload, indexPayload: change.beforeIndexPayload)
                change.record.updatedAt = change.beforeUpdatedAt
            }
            if let existingLibraryRecord, let librarySnapshot {
                existingLibraryRecord.replacePayload(librarySnapshot.payload, indexPayload: librarySnapshot.indexPayload)
                existingLibraryRecord.updatedAt = librarySnapshot.updatedAt
            } else if existingLibraryRecord == nil {
                let recordID = kind.recordID
                let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
                    $0.collection == "keyvalue" && $0.recordID == recordID
                })
                for inserted in (try? context.fetch(descriptor)) ?? [] { context.delete(inserted) }
            }
            if kind == .knowledgePoint {
                restoreKeyValueRecord(groupRecord, snapshot: groupSnapshot,
                                      recordID: LibraryKnowledgePointGroupRepository.recordID, context: context)
            }
            throw error
        }

        return LibraryTagMutationResult(
            kind: kind,
            module: module,
            oldName: oldName,
            newName: newName,
            recordChanges: changes.map {
                LibraryTagRecordPayloadChange(
                    collection: $0.record.collection,
                    recordID: $0.record.recordID,
                    beforePayload: $0.beforePayload,
                    afterPayload: $0.afterPayload
                )
            },
            typeID: typeID
        )
    }

    private static func loadWithDefaults(kind: ManagedTagKind, records: [StoredRecord]) -> [String: [String]] {
        load(kind: kind, records: records)
    }

    private static func load(kind: ManagedTagKind, records: [StoredRecord]) -> [String: [String]] {
        let object = libraryObject(kind.recordID, records: records)
        var library = libraryValues(object)
        if kind == .errorCause, object?[mergedTrapLibraryKey] as? Bool != true {
            let legacy = libraryValues(libraryObject(legacyTrapLibraryID, records: records))
            for (module, names) in legacy {
                let scope = module == "数量关系-弱项" ? sharedQuantityCauseModule : module
                var seen = Set(library[scope] ?? [])
                library[scope, default: []].append(contentsOf: names.filter { seen.insert($0).inserted })
            }
        }
        return library
    }

    private static func libraryObject(_ recordID: String, records: [StoredRecord]) -> [String: Any]? {
        records.first { $0.collection == "keyvalue" && $0.recordID == recordID }?.jsonObject
    }

    private static func libraryValues(_ object: [String: Any]?) -> [String: [String]] {
        let raw = object?["value"] as? [String: Any] ?? [:]
        return raw.mapValues { ($0 as? [Any])?.compactMap { $0 as? String } ?? [] }
    }

    private static func save(
        _ library: [String: [String]], kind: ManagedTagKind,
        records: [StoredRecord], context: ModelContext, persist: Bool = true
    ) throws {
        var object: [String: Any] = ["key": kind.recordID, "value": library]
        if kind == .errorCause {
            object[mergedTrapLibraryKey] = libraryObject(kind.recordID, records: records)?[mergedTrapLibraryKey] as? Bool == true
                || libraryObject(legacyTrapLibraryID, records: records) != nil
        }
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        if let record = records.first(where: { $0.collection == "keyvalue" && $0.recordID == kind.recordID }) {
            record.replacePayload(payload)
            record.updatedAt = .now
        } else {
            context.insert(StoredRecord(collection: "keyvalue", recordID: kind.recordID, payload: payload, updatedAt: .now))
        }
        if persist { try context.save() }
    }

    private static func restoreKeyValueRecord(
        _ record: StoredRecord?,
        snapshot: (Data, Data?, Date?)?,
        recordID: String,
        context: ModelContext
    ) {
        if let record, let snapshot {
            record.replacePayload(snapshot.0, indexPayload: snapshot.1)
            record.updatedAt = snapshot.2
        } else if record == nil {
            let key = recordID
            let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
                $0.collection == "keyvalue" && $0.recordID == key
            })
            for inserted in (try? context.fetch(descriptor)) ?? [] { context.delete(inserted) }
        }
    }

    private static func prepareReferenceChanges(
        oldName: String,
        newName: String?,
        kind: ManagedTagKind,
        module: String,
        subject: String?,
        typeID: String?,
        records: [StoredRecord]
    ) throws -> [PendingRecordChange] {
        let mutationDate = Date.now
        var changes: [PendingRecordChange] = []
        for record in records where (record.collection == "errors" || record.collection == "notes") {
            let objectSubject = record.subject ?? record.indexObject?["subject"] as? String ?? ""
            let matchesSubject = subject == nil || objectSubject == subject
            let isVerbalErrorKnowledgePoint = kind == .knowledgePoint
                && record.collection == "errors"
                && objectSubject == "言语理解"
                && subject == "言语理解"
            let recordModule = record.module ?? (record.indexObject?["module"] as? String) ?? ""
            let isAnalysisKnowledgePoint = kind == .knowledgePoint
                && objectSubject == SubjectDefinition.dataAnalysisSubject
                && module == LibraryTagScopeMigration.dataAnalysisModule
            let matchesModule = record.module == module
                || (kind == .knowledgePoint && recordModule == module)
                || isAnalysisKnowledgePoint
                || (kind == .errorCause && module == sharedQuantityCauseModule && objectSubject == "数量关系")
            let hasSourceReference = kind == .knowledgePoint
                && record.collection == "errors"
                && (isVerbalErrorKnowledgePoint || objectSubject == SubjectDefinition.dataAnalysisSubject || recordModule.isEmpty)
                && (record.jsonObject?["knowledgePointRefs"] as? [[String: Any]] ?? []).contains {
                    ($0["module"] as? String ?? "") == module
                        && ($0["typeID"] as? String) == typeID
                        && ($0["name"] as? String) == oldName
                }
            guard matchesSubject, matchesModule || hasSourceReference else { continue }
            guard var object = record.jsonObject else { continue }
            var changed = false
            if kind == .knowledgePoint {
                var knownNames = Set(tags(kind: .knowledgePoint, module: module, records: records))
                if isVerbalErrorKnowledgePoint,
                   let errorTypeSubject = LibraryErrorTypeSubject(rawValue: objectSubject) {
                    for type in LibraryErrorTypeRepository.types(for: errorTypeSubject, records: records)
                    where type.module == module {
                        knownNames.formUnion(VerbalReasoningKnowledgePointRepository.tags(
                            module: module, typeID: type.id, records: records, subject: objectSubject
                        ))
                    }
                }
                if isVerbalErrorKnowledgePoint {
                    let references = LibraryKnowledgePointReferencePolicy.resolvingLocalReferences(
                        LibraryKnowledgePointReferencePolicy.references(from: object, knownNames: knownNames),
                        currentModule: module,
                        availableNames: knownNames
                    )
                    let updatedReferences = references.compactMap { reference -> LibraryKnowledgePointReference? in
                        guard reference.module == module, reference.typeID == typeID, reference.name == oldName else { return reference }
                        guard let newName else { return nil }
                        return LibraryKnowledgePointReference(module: module, name: newName)
                    }
                    if updatedReferences != references {
                        let uniqueReferences = LibraryKnowledgePointReferencePolicy.uniqueReferences(updatedReferences)
                        let names = LibraryKnowledgePointReferencePolicy.displayNames(from: uniqueReferences)
                        object["knowledgePointRefs"] = uniqueReferences.map(\.jsonValue)
                        object["knowledgePoints"] = names
                        object["knowledgePoint"] = names.joined(separator: "、")
                        changed = true
                    }
                } else {
                    let references = LibraryKnowledgePointReferencePolicy.references(from: object, knownNames: knownNames)
                    let legacyDisplayValue = object["knowledgePoint"] as? String
                    let updatedLegacyDisplayValue = (matchesModule ? legacyDisplayValue : nil).flatMap {
                        replacing(oldName, with: newName, in: $0, separator: "、")
                    }
                    let scopedReferences = references.map { reference in
                        matchesModule && reference.module == nil && reference.typeID == nil && reference.name == oldName
                            ? LibraryKnowledgePointReference(module: module, name: reference.name)
                            : reference
                    }
                    let updatedReferences = scopedReferences.compactMap { reference -> LibraryKnowledgePointReference? in
                        guard reference.module == module, reference.typeID == typeID, reference.name == oldName else { return reference }
                        guard let newName else { return nil }
                        return LibraryKnowledgePointReference(module: module, name: newName)
                    }
                    if updatedReferences != scopedReferences {
                        let unique = LibraryKnowledgePointReferencePolicy.uniqueReferences(updatedReferences)
                        let names = LibraryKnowledgePointReferencePolicy.displayNames(from: unique)
                        object["knowledgePointRefs"] = unique.map(\.jsonValue)
                        object["knowledgePoints"] = names
                        object["knowledgePoint"] = matchesModule
                            ? updatedLegacyDisplayValue ?? legacyDisplayValue ?? names.joined(separator: "、")
                            : names.joined(separator: "、")
                        changed = true
                    }
                    if let updatedLegacyDisplayValue {
                        object["knowledgePoint"] = updatedLegacyDisplayValue
                        changed = true
                    }
                }
            } else if kind == .errorCause, record.collection == "errors" {
                let isQuantity = objectSubject == "数量关系"
                let values = isQuantity ? LibraryQuantityErrorCauseCompatibility.values(in: object)
                    : LibraryDataAnalysisCauseLayout.values(in: object)
                if values.contains(oldName) {
                    let updated = replacing(oldName, with: newName, in: values).joined(separator: "\n")
                    LibraryDataAnalysisCauseLayout.store(updated, in: &object, isQuantity: isQuantity)
                    if isQuantity {
                        LibraryQuantityErrorCauseCompatibility.markAuthoritative(in: &object)
                    }
                    changed = true
                } else if !isQuantity,
                          !LibraryDataAnalysisCauseLayout.usesTextCause(subject: objectSubject, module: record.module ?? ""),
                          let value = object["errorCause"] as? String,
                          !value.contains(where: \.isNewline),
                          let updated = replacing(oldName, with: newName, in: value, separator: "、") {
                    object["errorCause"] = updated
                    changed = true
                }
            }
            if changed {
                let afterPayload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                changes.append(PendingRecordChange(
                    record: record,
                    beforePayload: record.payload,
                    beforeIndexPayload: record.indexPayload,
                    beforeUpdatedAt: record.updatedAt,
                    afterPayload: afterPayload,
                    afterIndexPayload: StoredRecord.makeIndexPayload(from: afterPayload, collection: record.collection),
                    updatedAt: mutationDate
                ))
            }
        }
        return changes
    }

    private static func replacing(_ oldName: String, with newName: String?, in values: [String]) -> [String] {
        values.compactMap { value in value == oldName ? newName : value }
    }

    private static func replacing(_ oldName: String, with newName: String?, in value: String, separator: String) -> String? {
        let values = value.split(whereSeparator: { "、,，".contains($0) }).map(String.init)
        guard values.contains(oldName) else { return nil }
        return replacing(oldName, with: newName, in: values).joined(separator: separator)
    }

}
