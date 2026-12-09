import Foundation

@main
struct SpeedHistoryModelsTests {
    static func main() {
        let calendar = Calendar(identifier: .gregorian)
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ id: String, _ minutes: Double, _ name: String, _ correct: Int = 8, _ time: Double = 30) -> SpeedRecord {
            SpeedRecord(id: id, date: day.addingTimeInterval(minutes * 60), name: name, mode: .train,
                totalTime: time, correctCount: correct, totalCount: 10, details: [])
        }
        let records = [
            record("a1", 1, "A"), record("a2", 2, "A"),
            record("b1", 3, "B", 9, 25), record("a3", 4, "A", 10, 20)
        ]
        let groups = SpeedHistoryGrouping.groups(records, calendar: calendar)
        precondition(groups.count == 1)
        precondition(groups[0].blocks.map(\.name) == ["A", "B", "A"])
        precondition(groups[0].blocks[2].records.map(\.id) == ["a2", "a1"])
        precondition(groups[0].blocks[2].totalCount == 20)
        precondition(groups[0].blocks[2].averageTime == 30)

        let snapshot = SpeedStatisticsSnapshot(records: records, now: day, calendar: calendar)
        precondition(snapshot.hottest?.name == "A")
        precondition(snapshot.longestFour.first?.name == "A")
        precondition(snapshot.aggregates.first(where: { $0.name == "A" })?.averageTime == 80.0 / 3.0)

        let today = calendar.startOfDay(for: day)
        let firstRetainedDay = calendar.date(byAdding: .day, value: -29, to: today)!
        let atCutoff = record("cutoff", firstRetainedDay.timeIntervalSince(day) / 60, "A")
        let beforeCutoff = record("expired", firstRetainedDay.addingTimeInterval(-60).timeIntervalSince(day) / 60, "A")
        let additions = [atCutoff, records[3], record("next", 5, "A")]
        let kept = SpeedHistoryRetention.updatedRecords(
            [beforeCutoff, atCutoff] + records, adding: additions, now: day, calendar: calendar
        )
        precondition(kept.map(\.id) == ["next", "a3", "b1", "a2", "a1", "cutoff"])
        let retried = SpeedHistoryRetention.updatedRecords(
            kept, adding: additions, now: day, calendar: calendar
        )
        precondition(retried == kept)
        print("PASS history grouping, statistics, retention boundary and idempotent append")
    }
}
