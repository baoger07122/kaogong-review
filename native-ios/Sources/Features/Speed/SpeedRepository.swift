import Foundation
import Observation
import SwiftData

enum SpeedRepository {
    private static let settingsKey = "native.speed.settings"
    private static let historyKey = "native.speed.history"
    private static let estimateKey = "native.speed.estimate"
    private static let historyQueue = DispatchQueue(label: "app.speed.history", qos: .utility)

    static var practiceOptions: Predicate<StoredRecord> {
        let settingsID = "keyvalue:\(settingsKey)"
        let estimateID = "keyvalue:\(estimateKey)"
        return #Predicate { $0.compoundID == settingsID || $0.compoundID == estimateID }
    }

    static func settings(from records: [StoredRecord]) -> SpeedSettings {
        decode(SpeedSettings.self, key: settingsKey, records: records) ?? SpeedSettings()
    }

    static func estimateRows(from records: [StoredRecord]) -> [SpeedEstimateRow] {
        SpeedEstimateRules.sorted(decode([SpeedEstimateRow].self, key: estimateKey, records: records) ?? [])
    }

    static func save<T: Encodable>(_ value: T, key: String, records: [StoredRecord], context: ModelContext) throws {
        let encoded = try JSONEncoder.configured.encode(value)
        let foundation = try JSONSerialization.jsonObject(with: encoded)
        let object: [String: Any] = ["key": key, "value": foundation]
        let payload = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        if let record = records.first(where: { $0.collection == "keyvalue" && $0.recordID == key }) {
            record.replacePayload(payload)
            record.updatedAt = .now
        } else {
            context.insert(StoredRecord(collection: "keyvalue", recordID: key, payload: payload, updatedAt: .now))
        }
        try context.save()
    }

    static func saveSettings(_ value: SpeedSettings, records: [StoredRecord], context: ModelContext) throws {
        try save(value, key: settingsKey, records: records, context: context)
    }

    static func saveEstimateRows(_ value: [SpeedEstimateRow], records: [StoredRecord], context: ModelContext) throws {
        try save(value, key: estimateKey, records: records, context: context)
    }

    static func updateHistory(
        adding additions: [SpeedRecord],
        in container: ModelContainer
    ) async throws -> [SpeedRecord] {
        try await withCheckedThrowingContinuation { continuation in
            historyQueue.async {
                continuation.resume(with: Result {
                    let context = ModelContext(container)
                    context.autosaveEnabled = false
                    let id = "keyvalue:\(historyKey)"
                    var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.compoundID == id })
                    descriptor.fetchLimit = 1
                    let existing = try context.fetch(descriptor).first
                    let previous = try existing.map {
                        try JSONDecoder.configured.decode(HistoryPayload.self, from: $0.payload).value
                    } ?? []
                    let history = SpeedHistoryRetention.updatedRecords(previous, adding: additions)
                    guard history != previous else { return history }

                    let payload = try JSONEncoder.configured.encode(HistoryPayload(key: historyKey, value: history))
                    let index = try JSONEncoder.configured.encode(["key": historyKey])
                    if let existing {
                        existing.replacePayload(payload, indexPayload: index)
                        existing.updatedAt = .now
                    } else {
                        context.insert(StoredRecord(
                            collection: "keyvalue", recordID: historyKey, payload: payload, updatedAt: .now,
                            precomputedIndexPayload: index
                        ))
                    }
                    try context.save()
                    return history
                })
            }
        }
    }

    private struct HistoryPayload: Codable {
        /// The same envelope used by existing backups and restores.
        let key: String
        let value: [SpeedRecord]
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, records: [StoredRecord]) -> T? {
        guard
            let object = records.first(where: { $0.collection == "keyvalue" && $0.recordID == key })?.jsonObject,
            let value = object["value"],
            JSONSerialization.isValidJSONObject(value),
            let data = try? JSONSerialization.data(withJSONObject: value)
        else { return nil }
        return try? JSONDecoder.configured.decode(type, from: data)
    }
}

@MainActor
@Observable
final class SpeedHistorySession {
    static let shared = SpeedHistorySession()

    private(set) var history: [SpeedRecord] = []
    private(set) var isLoading = false
    private(set) var failureMessage: String?
    private var hasLoaded = false
    private var pending: [SpeedRecord] = []
    private var refreshRequested = false
    private var worker: Task<Void, Never>?

    private init() {}

    func append(_ record: SpeedRecord, in container: ModelContainer) {
        pending.append(record)
        start(in: container)
    }

    func refresh(in container: ModelContainer) {
        refreshRequested = true
        start(in: container)
    }

    private func start(in container: ModelContainer) {
        guard worker == nil else { return }
        isLoading = !hasLoaded
        failureMessage = nil
        worker = Task {
            defer {
                isLoading = false
                worker = nil
            }
            repeat {
                let batch = pending
                refreshRequested = false
                do {
                    history = try await SpeedRepository.updateHistory(adding: batch, in: container)
                    pending.removeFirst(batch.count)
                    hasLoaded = true
                    isLoading = false
                } catch {
                    failureMessage = pending.isEmpty
                        ? "速算历史加载失败。"
                        : "速算记录保存失败，本轮结果已保留。"
                    return
                }
            } while refreshRequested || !pending.isEmpty
        }
    }
}

private extension JSONEncoder {
    static var configured: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var configured: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
