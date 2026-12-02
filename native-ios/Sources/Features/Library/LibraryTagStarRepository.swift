import Foundation
import SwiftData

struct LibraryTagStar: Codable, Hashable {
    let kind: ManagedTagKind
    let subject: String
    let module: String
    let typeID: String?
    let name: String

    init(kind: ManagedTagKind, subject: String, module: String, typeID: String? = nil, name: String) {
        self.kind = kind
        self.subject = kind == .knowledgePoint && typeID == nil ? "" : subject
        self.module = module
        self.typeID = typeID
        self.name = name
    }

    init(kind: ManagedTagKind, subject: String, currentModule: String, reference: LibraryKnowledgePointReference) {
        let module: String
        if subject == SubjectDefinition.dataAnalysisSubject {
            module = LibraryTagScopeMigration.dataAnalysisModule
        } else if let origin = reference.module {
            module = origin
        } else if currentModule.isEmpty, subject != "数量关系" {
            module = SubjectDefinition.all.first(where: { $0.name == subject })?.modules.first ?? subject
        } else {
            module = currentModule
        }
        self.init(kind: kind, subject: subject, module: module, typeID: reference.typeID, name: reference.name)
    }

    static func names(
        for references: [LibraryKnowledgePointReference],
        kind: ManagedTagKind,
        subject: String,
        module: String,
        in stars: Set<Self>
    ) -> Set<String> {
        guard !stars.isEmpty else { return [] }
        return Set(references.lazy.filter {
            stars.contains(Self(kind: kind, subject: subject, currentModule: module, reference: $0))
        }.map(\.name))
    }
}

enum LibraryTagStarRepository {
    static let recordID = "library_tag_stars_v1"

    private struct Payload: Codable {
        let key: String
        let value: [LibraryTagStar]
    }

    struct Write {
        let record: StoredRecord
        let payload: Data
        let previous: (payload: Data, index: Data?, updated: Date?)?

        func apply(in context: ModelContext) {
            if previous == nil {
                context.insert(record)
            } else {
                record.replacePayload(payload)
                record.updatedAt = .now
            }
        }

        func restore(in context: ModelContext) {
            if let previous {
                record.replacePayload(previous.payload, indexPayload: previous.index)
                record.updatedAt = previous.updated
            } else {
                context.delete(record)
            }
        }
    }

    static func record(in records: [StoredRecord]) -> StoredRecord? {
        records.first { $0.collection == "keyvalue" && $0.recordID == recordID }
    }

    static func stars(in records: [StoredRecord]) -> Set<LibraryTagStar> {
        decode(record(in: records))
    }

    static func toggle(_ star: LibraryTagStar, in context: ModelContext) throws {
        guard let write = try prepare(in: context, updating: { stars in
            if stars.remove(star) == nil { stars.insert(star) }
        }) else { return }
        write.apply(in: context)
        do { try context.save() }
        catch {
            write.restore(in: context)
            throw error
        }
    }

    static func prepareReassignment(
        from old: LibraryTagStar, to new: LibraryTagStar?, in context: ModelContext
    ) throws -> Write? {
        try prepare(in: context) { stars in
            if stars.remove(old) != nil, let new { stars.insert(new) }
        }
    }

    static func prepare(
        in context: ModelContext, updating: (inout Set<LibraryTagStar>) -> Void
    ) throws -> Write? {
        let key = recordID
        var fetch = FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == "keyvalue" && $0.recordID == key
        })
        fetch.fetchLimit = 1
        let existing = try context.fetch(fetch).first
        let current = decode(existing)
        var updated = current
        updating(&updated)
        guard updated != current else { return nil }
        let payload = try JSONEncoder().encode(Payload(key: key, value: Array(updated)))
        let record = existing ?? StoredRecord(collection: "keyvalue", recordID: key, payload: payload, updatedAt: .now)
        return Write(
            record: record,
            payload: payload,
            previous: existing.map { ($0.payload, $0.indexPayload, $0.updatedAt) }
        )
    }

    private static func decode(_ record: StoredRecord?) -> Set<LibraryTagStar> {
        guard let record, let value = try? JSONDecoder().decode(Payload.self, from: record.payload) else { return [] }
        return Set(value.value)
    }
}
