import Foundation
import SwiftData

struct NoteTypeDefinition: Codable, Identifiable, Equatable {
    var name: String
    var color: String
    var enabled: Bool
    var id: String { name }
}

struct NoteTypeScope: Equatable {
    let subject: String
    let module: String

    init(subject: String, module: String) {
        self.subject = SubjectModuleTitle.normalized(subject)
        let module = SubjectModuleTitle.normalized(module)
        switch self.subject {
        case "数量关系", SubjectDefinition.dataAnalysisSubject:
            self.module = ""
        case "判断推理" where module == "论证推理":
            self.module = SubjectDefinition.argumentReasoningModule
        default:
            self.module = module
        }
    }

    init(record: StoredRecord) {
        let index = record.subject == nil || record.module == nil ? record.indexObject : nil
        self.init(subject: record.subject ?? (index?["subject"] as? String) ?? "",
                  module: record.module ?? (index?["module"] as? String) ?? "")
    }
}

enum NoteTypeRepository {
    static let colors = ["#0066CC", "#FF9500", "#34C759", "#9B7BFF", "#FF3B30", "#00A6A6"]
    private static let recordID = "legacy.noteTypes"
    private static let defaults = [
        NoteTypeDefinition(name: "技巧总结", color: "#0066CC", enabled: true),
        NoteTypeDefinition(name: "解题方法", color: "#FF9500", enabled: true),
        NoteTypeDefinition(name: "知识积累", color: "#34C759", enabled: true),
        NoteTypeDefinition(name: "错题复盘", color: "#9B7BFF", enabled: true)
    ]

    static func types(subject: String, module: String, records: [StoredRecord], includeDisabled: Bool = false) -> [NoteTypeDefinition] {
        let scope = NoteTypeScope(subject: subject, module: module)
        let catalog = records.first { $0.collection == "keyvalue" && $0.recordID == recordID }
        let values = definitions(for: scope, in: read(catalog))
        return includeDisabled ? values : values.filter(\.enabled)
    }

    static var catalogPredicate: Predicate<StoredRecord> {
        let compoundID = "keyvalue:\(recordID)"
        return #Predicate { $0.compoundID == compoundID }
    }

    static func name(in object: [String: Any]) -> String {
        if let type = object["type"] as? String { return type.trimmingCharacters(in: .whitespacesAndNewlines) }
        for key in ["tag", "category"] {
            if let value = (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return ""
    }

    static func setName(_ name: String, in object: inout [String: Any]) {
        let previous = Self.name(in: object)
        object["type"] = name
        for key in ["tag", "category"] where !previous.isEmpty {
            if (object[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == previous { object[key] = name }
        }
    }

    static func add(_ name: String, color: String, scope: NoteTypeScope, context: ModelContext) throws {
        try edit(scope: scope, context: context) { values in
            let clean = try newName(name, in: values)
            values.append(.init(name: clean, color: color, enabled: true))
            return nil
        }
    }

    static func rename(_ oldName: String, to name: String, color: String, scope: NoteTypeScope, context: ModelContext) throws {
        try edit(scope: scope, context: context) { values in
            let index = try position(of: oldName, in: values)
            let clean = try newName(name, in: values, except: oldName)
            values[index].name = clean
            values[index].color = color
            return clean == oldName ? nil : (oldName, clean)
        }
    }

    static func setEnabled(_ name: String, enabled: Bool, scope: NoteTypeScope, context: ModelContext) throws {
        try edit(scope: scope, context: context) { values in
            let index = try position(of: name, in: values)
            values[index].enabled = enabled
            return nil
        }
    }

    static func move(_ name: String, offset: Int, scope: NoteTypeScope, context: ModelContext) throws {
        try edit(scope: scope, context: context) { values in
            let index = try position(of: name, in: values)
            let target = index + offset
            if values.indices.contains(target) { values.swapAt(index, target) }
            return nil
        }
    }

    static func delete(_ name: String, scope: NoteTypeScope, context: ModelContext) throws {
        try edit(scope: scope, context: context) { values in
            let index = try position(of: name, in: values)
            values.remove(at: index)
            return (name, "")
        }
    }

    private enum MutationError: LocalizedError {
        case emptyName, duplicate, missing
        var errorDescription: String? {
            switch self {
            case .emptyName: "请输入类型名称。"
            case .duplicate: "当前范围已经有同名的笔记类型。"
            case .missing: "找不到这个笔记类型，请刷新后重试。"
            }
        }
    }

    private static func newName(_ name: String, in values: [NoteTypeDefinition], except oldName: String? = nil) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw MutationError.emptyName }
        guard clean == oldName || !values.contains(where: { $0.name == clean }) else { throw MutationError.duplicate }
        return clean
    }

    private static func position(of name: String, in values: [NoteTypeDefinition]) throws -> Int {
        guard let index = values.firstIndex(where: { $0.name == name }) else { throw MutationError.missing }
        return index
    }

    private struct Storage {
        var legacy: [NoteTypeDefinition]
        var contexts: [String: [NoteTypeDefinition]]
    }

    private static func read(_ catalog: StoredRecord?) -> Storage {
        guard
            let object = catalog?.jsonObject,
            let value = object["value"] as? [String: Any]
        else { return Storage(legacy: defaults, contexts: [:]) }
        let legacy = decode(value["legacy"]) ?? defaults
        var contexts: [String: [NoteTypeDefinition]] = [:]
        if let raw = value["contexts"] as? [String: Any] {
            for (key, item) in raw { contexts[key] = decode(item) }
        }
        return Storage(legacy: legacy.isEmpty ? defaults : legacy, contexts: contexts)
    }

    private static func decode(_ value: Any?) -> [NoteTypeDefinition]? {
        guard let items = value as? [[String: Any]] else { return nil }
        var seen: Set<String> = []
        return items.compactMap { item in
            guard let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name).inserted else { return nil }
            let color = (item["color"] as? String) ?? "#0066CC"
            let enabled = (item["enabled"] as? Bool) ?? true
            return NoteTypeDefinition(name: name, color: color, enabled: enabled)
        }
    }

    private static func definitions(for scope: NoteTypeScope, in storage: Storage) -> [NoteTypeDefinition] {
        if let definitions = storage.contexts[contextKey(scope)] { return definitions }
        var seen: Set<String> = []
        let aliases = storage.contexts.keys.sorted().filter { key in
            guard let fields = try? JSONDecoder().decode([String].self, from: Data(key.utf8)), fields.count == 2 else { return false }
            return NoteTypeScope(subject: fields[0], module: fields[1]) == scope
        }
        guard !aliases.isEmpty else { return storage.legacy }
        return aliases.flatMap { storage.contexts[$0] ?? [] }.filter { seen.insert($0.name).inserted }
    }

    private static func edit(
        scope: NoteTypeScope,
        context: ModelContext,
        update: (inout [NoteTypeDefinition]) throws -> (old: String, replacement: String)?
    ) throws {
        var descriptor = FetchDescriptor<StoredRecord>(predicate: catalogPredicate)
        descriptor.fetchLimit = 1
        let catalog = try context.fetch(descriptor).first
        var storage = read(catalog)
        var values = definitions(for: scope, in: storage)
        let replacement = try update(&values)
        storage.contexts[contextKey(scope)] = values
        let encoder = JSONEncoder()
        let legacyObject = try JSONSerialization.jsonObject(with: encoder.encode(storage.legacy))
        var contextsObject: [String: Any] = [:]
        for (key, list) in storage.contexts { contextsObject[key] = try JSONSerialization.jsonObject(with: encoder.encode(list)) }
        let object: [String: Any] = ["key": recordID, "value": ["legacy": legacyObject, "contexts": contextsObject]]
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        var changes: [(StoredRecord, Data)] = []
        if let replacement {
            let notes = try context.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.collection == "notes" }))
            for record in notes where NoteTypeScope(record: record) == scope {
                guard var object = record.jsonObject, name(in: object) == replacement.old else { continue }
                setName(replacement.replacement, in: &object)
                changes.append((record, try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])))
            }
        }
        var inserted: StoredRecord?
        if let catalog {
            changes.append((catalog, payload))
        } else {
            let record = StoredRecord(collection: "keyvalue", recordID: recordID, payload: payload, updatedAt: .now)
            inserted = record
            context.insert(record)
        }
        let previous = changes.map { ($0.0, $0.0.payload, $0.0.indexPayload, $0.0.updatedAt) }
        for (record, updated) in changes {
            record.replacePayload(updated)
            record.updatedAt = .now
        }
        do { try context.save() }
        catch {
            for (record, payload, index, date) in previous {
                record.replacePayload(payload, indexPayload: index)
                record.updatedAt = date
            }
            if let inserted { context.delete(inserted) }
            throw error
        }
    }

    private static func contextKey(_ scope: NoteTypeScope) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [scope.subject, scope.module], options: [])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
