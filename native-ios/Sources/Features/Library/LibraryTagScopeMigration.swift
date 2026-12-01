import Foundation
import SwiftData

enum LibraryTagScopeMigration {
    static let dataAnalysisModule = SubjectDefinition.dataAnalysisSubject
    private static let analysisReceipt = "library_analysis_tag_scope_v1"
    private static let separator: Character = "\u{1f}"

    private struct Scope: Hashable {
        var module: String
        var typeID: String?
    }

    private enum Operation {
        case flattenAnalysis
        case deleteType(LibraryErrorType)

        var deletedType: LibraryErrorType? {
            if case let .deleteType(type) = self { return type }
            return nil
        }

        func destination(for source: Scope, subject: String) -> Scope? {
            switch self {
            case .flattenAnalysis:
                guard source.module != LibraryTagScopeMigration.dataAnalysisModule else { return nil }
                return Scope(module: LibraryTagScopeMigration.dataAnalysisModule, typeID: source.typeID)
            case let .deleteType(type):
                guard source.typeID == type.id else { return nil }
                let module: String
                if subject == SubjectDefinition.dataAnalysisSubject {
                    module = LibraryTagScopeMigration.dataAnalysisModule
                } else if source.module.isEmpty {
                    module = type.module ?? SubjectDefinition.all.first(where: { $0.name == subject })?.modules.first ?? ""
                } else {
                    module = source.module
                }
                return Scope(module: module, typeID: nil)
            }
        }
    }

    private struct Catalogs {
        var legacy: [String: [String]]
        var typed: [String: [String: [String]]]
        var mistakes: [String: [String]]
        var groups: [String: [LibraryKnowledgePointGroup]]

        mutating func addKnowledge(_ names: [String], to scope: Scope) {
            guard !names.isEmpty else { return }
            if let typeID = scope.typeID {
                let existing = typed[scope.module]?[typeID] ?? []
                typed[scope.module, default: [:]][typeID] = LibraryTagScopeMigration.unique(existing + names)
            } else {
                legacy[scope.module] = LibraryTagScopeMigration.unique((legacy[scope.module] ?? []) + names)
            }
        }

        mutating func addMistakes(_ names: [String], to scope: Scope, subject: String) {
            guard !names.isEmpty else { return }
            let key = LibraryMistakeTagPolicy.scopeKey(subject: subject, module: scope.module, typeID: scope.typeID)
            mistakes[key] = LibraryTagScopeMigration.unique((mistakes[key] ?? []) + names)
        }
    }

    private struct Change {
        let record: StoredRecord?
        let id: String
        let payload: Data
        let indexPayload: Data?
    }

    static func flattenAnalysisIfNeeded(in context: ModelContext) throws {
        let id = analysisReceipt
        var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == "keyvalue" && $0.recordID == id
        })
        descriptor.fetchLimit = 1
        guard try context.fetch(descriptor).isEmpty else { return }
        try apply(.flattenAnalysis, subject: .dataAnalysis, in: context)
    }

    static func delete(_ type: LibraryErrorType, subject: LibraryErrorTypeSubject, in context: ModelContext) throws {
        if subject == .dataAnalysis { try flattenAnalysisIfNeeded(in: context) }
        try apply(.deleteType(type), subject: subject, in: context)
    }

    private static func apply(
        _ operation: Operation, subject: LibraryErrorTypeSubject, in context: ModelContext
    ) throws {
        let subjectName = subject.rawValue
        let catalogRecords = try context.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == "keyvalue"
        }))
        if let type = operation.deletedType,
           !LibraryErrorTypeRepository.types(for: subject, records: catalogRecords).contains(where: { $0.id == type.id }) {
            return
        }
        let typedID = VerbalReasoningKnowledgePointRepository.recordID(for: subjectName)
        let legacyID = ManagedTagKind.knowledgePoint.recordID
        let mistakeID = LibraryMistakeTagRepository.recordID
        let groupID = LibraryKnowledgePointGroupRepository.recordID
        let byID = Dictionary(uniqueKeysWithValues: catalogRecords.map { ($0.recordID, $0) })
        var catalogs = try Catalogs(
            legacy: value(legacyID, from: byID),
            typed: value(typedID, from: byID),
            mistakes: value(mistakeID, from: byID),
            groups: value(groupID, from: byID)
        )
        let original = catalogs
        moveCatalogs(&catalogs, operation: operation, subject: subject)

        let errors = try context.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == "errors" && ($0.subject == subjectName || $0.subject == nil)
        }))
        var changes: [Change] = []
        for record in errors {
            guard var index = record.indexObject,
                  (record.subject ?? (index["subject"] as? String)) == subjectName else { continue }
            let module = record.module ?? (index["module"] as? String) ?? ""
            let knowledgeChanged = moveReferences(
                in: &index, key: "knowledgePointRefs", defaultModule: module, subject: subjectName,
                operation: operation
            ) { name, scope in catalogs.addKnowledge([name], to: scope) }
            let mistakesChanged = moveReferences(
                in: &index, key: "mistakeTagRefs", defaultModule: module, subject: subjectName,
                operation: operation
            ) { name, scope in catalogs.addMistakes([name], to: scope, subject: subjectName) }
            let typeChanged = operation.deletedType.map { (index["errorTypeID"] as? String) == $0.id } ?? false
            guard knowledgeChanged || mistakesChanged || typeChanged else { continue }
            guard var object = record.jsonObject else { throw CocoaError(.fileReadCorruptFile) }
            if knowledgeChanged { object["knowledgePointRefs"] = index["knowledgePointRefs"] }
            if mistakesChanged { object["mistakeTagRefs"] = index["mistakeTagRefs"] }
            if typeChanged { object.removeValue(forKey: "errorTypeID") }
            changes.append(try makeChange(record: record, id: record.recordID, object: object))
        }

        if original.legacy != catalogs.legacy { changes.append(try catalogChange(legacyID, catalogs.legacy, from: byID)) }
        if original.typed != catalogs.typed { changes.append(try catalogChange(typedID, catalogs.typed, from: byID)) }
        if original.mistakes != catalogs.mistakes { changes.append(try catalogChange(mistakeID, catalogs.mistakes, from: byID)) }
        if original.groups != catalogs.groups {
            let groups = try JSONSerialization.jsonObject(with: JSONEncoder().encode(catalogs.groups))
            changes.append(try catalogChange(groupID, groups, from: byID))
        }
        if let type = operation.deletedType {
            let entries: [[String: String]] = try value(subject.recordID, default: [], from: byID)
            changes.append(try catalogChange(subject.recordID, entries.filter { $0["id"] != type.id }, from: byID))
        } else {
            changes.append(try catalogChange(analysisReceipt, true, from: byID))
        }
        try commit(changes, in: context)
    }

    private static func moveCatalogs(
        _ catalogs: inout Catalogs, operation: Operation, subject: LibraryErrorTypeSubject
    ) {
        let name = subject.rawValue
        if case .flattenAnalysis = operation {
            for module in subject.modules where module != dataAnalysisModule {
                let names = catalogs.legacy.removeValue(forKey: module) ?? []
                catalogs.addKnowledge(names, to: Scope(module: dataAnalysisModule, typeID: nil))
            }
        }
        for module in catalogs.typed.keys.sorted() {
            for typeID in (catalogs.typed[module] ?? [:]).keys.sorted() {
                guard let destination = operation.destination(for: Scope(module: module, typeID: typeID), subject: name),
                      let names = catalogs.typed[module]?.removeValue(forKey: typeID) else { continue }
                if catalogs.typed[module]?.isEmpty == true { catalogs.typed.removeValue(forKey: module) }
                catalogs.addKnowledge(names, to: destination)
            }
        }
        for key in catalogs.mistakes.keys.sorted() {
            guard let source = scope(from: key, subject: name),
                  let destination = operation.destination(for: source, subject: name),
                  let names = catalogs.mistakes.removeValue(forKey: key) else { continue }
            catalogs.addMistakes(names, to: destination, subject: name)
        }
        for key in catalogs.groups.keys.sorted() {
            guard let source = scope(from: key, subject: name),
                  let destination = operation.destination(for: source, subject: name),
                  let groups = catalogs.groups.removeValue(forKey: key) else { continue }
            let category: LibraryKnowledgePointGroupCategory = key.split(separator: separator, omittingEmptySubsequences: false).count == 4
                ? .mistakeTag : .knowledgePoint
            let destinationKey = LibraryKnowledgePointGroupPolicy.scopeKey(
                subject: name, module: destination.module, typeID: destination.typeID, category: category
            )
            catalogs.groups[destinationKey] = mergedGroups(catalogs.groups[destinationKey] ?? [], with: groups)
        }
    }

    private static func scope(from key: String, subject: String) -> Scope? {
        let parts = key.split(separator: separator, omittingEmptySubsequences: false)
        guard parts.count == 3 || parts.count == 4, parts[0] == subject else { return nil }
        return Scope(module: String(parts[1]), typeID: parts[2].isEmpty ? nil : String(parts[2]))
    }

    static func mergedGroups(
        _ existing: [LibraryKnowledgePointGroup], with incoming: [LibraryKnowledgePointGroup]
    ) -> [LibraryKnowledgePointGroup] {
        var groups = existing
        var assigned = Set(existing.flatMap(\.memberNames))
        for var group in incoming {
            group.memberNames = group.memberNames.filter { assigned.insert($0).inserted }
            let name = LibraryKnowledgePointGroupPolicy.normalizedName(group.name)
            if let index = groups.firstIndex(where: { LibraryKnowledgePointGroupPolicy.normalizedName($0.name) == name }) {
                groups[index].memberNames += group.memberNames
            } else {
                if groups.contains(where: { $0.id == group.id }) { group.id = UUID().uuidString }
                groups.append(group)
            }
        }
        return groups
    }

    private static func moveReferences(
        in object: inout [String: Any], key: String, defaultModule: String, subject: String,
        operation: Operation, register: (String, Scope) -> Void
    ) -> Bool {
        guard let refs = object[key] as? [[String: String]] else { return false }
        var changed = false
        let updated = refs.map { reference in
            let module = reference["module"].flatMap { $0.isEmpty ? nil : $0 }
                ?? (operation.deletedType == nil ? "" : defaultModule)
            let source = Scope(module: module, typeID: reference["typeID"])
            guard let name = reference["name"],
                  let destination = operation.destination(for: source, subject: subject) else { return reference }
            register(name, destination)
            var value = reference
            value["module"] = destination.module
            value["typeID"] = destination.typeID
            changed = changed || value != reference
            return value
        }
        if changed {
            var seen = Set<LibraryKnowledgePointReference>()
            object[key] = updated.filter {
                guard let name = $0["name"] else { return true }
                return seen.insert(LibraryKnowledgePointReference(
                    module: $0["module"], typeID: $0["typeID"], name: name
                )).inserted
            }
        }
        return changed
    }

    private static func value<T: Decodable>(_ id: String, from byID: [String: StoredRecord]) throws -> [String: T] {
        try value(id, default: [:], from: byID)
    }

    private static func value<T: Decodable>(
        _ id: String, default fallback: T, from byID: [String: StoredRecord]
    ) throws -> T {
        guard let record = byID[id] else { return fallback }
        guard let value = record.jsonObject?["value"] else { throw CocoaError(.fileReadCorruptFile) }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func catalogChange(_ id: String, _ value: Any, from byID: [String: StoredRecord]) throws -> Change {
        var object = byID[id]?.jsonObject ?? ["key": id]
        object["value"] = value
        return try makeChange(record: byID[id], id: id, object: object)
    }

    private static func makeChange(record: StoredRecord?, id: String, object: [String: Any]) throws -> Change {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let indexPayload = StoredRecord.makeIndexPayload(from: object, collection: record?.collection ?? "keyvalue")
        return Change(record: record, id: id, payload: data, indexPayload: indexPayload)
    }

    private static func commit(_ changes: [Change], in context: ModelContext) throws {
        let before = changes.compactMap { change in
            change.record.map { ($0, $0.payload, $0.indexPayload, $0.updatedAt) }
        }
        var inserted: [StoredRecord] = []
        let now = Date.now
        do {
            try context.transaction {
                for change in changes {
                    if let record = change.record {
                        record.replacePayload(change.payload, indexPayload: change.indexPayload)
                        record.updatedAt = now
                    } else {
                        let record = StoredRecord(
                            collection: "keyvalue", recordID: change.id, payload: change.payload, updatedAt: now,
                            precomputedIndexPayload: change.indexPayload
                        )
                        context.insert(record)
                        inserted.append(record)
                    }
                }
            }
        } catch {
            inserted.forEach { context.delete($0) }
            for (record, payload, index, date) in before {
                record.replacePayload(payload, indexPayload: index)
                record.updatedAt = date
            }
            throw error
        }
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
