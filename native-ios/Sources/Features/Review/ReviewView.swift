import SwiftData
import SwiftUI
import UIKit

private struct ReviewAnswer { let selected: String; let correct: Bool }

private struct ReviewSessionSnapshot: Codable {
    let queueIDs: [String]
    let index: Int
}

@MainActor
private final class ReviewQueueIndexCache {
    private struct Revision: Equatable {
        let id: String
        let updatedAt: Date?
        let payloadCount: Int
        let indexPayloadCount: Int
    }

    private var revision: [Revision]?
    private var recordsByID: [String: StoredRecord] = [:]

    func records(ids: [String], errors: [StoredRecord]) -> [StoredRecord] {
        let currentRevision = errors.map {
            Revision(
                id: $0.recordID,
                updatedAt: $0.updatedAt,
                payloadCount: $0.payload.count,
                indexPayloadCount: $0.indexPayload?.count ?? 0
            )
        }
        if revision != currentRevision {
            recordsByID = Dictionary(errors.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
            revision = currentRevision
        }
        return ids.compactMap { recordsByID[$0] }
    }
}

private struct ReviewModuleStat: Identifiable, Sendable {
    let subject: String
    let module: String
    let total: Int
    let inPool: Int
    let mastered: Int
    var id: String { "\(subject)|\(module)" }
}

private struct ReviewModuleKey: Hashable, Sendable {
    let subject: String
    let module: String
}

private struct ReviewModuleCounts: Sendable {
    var total = 0
    var inPool = 0
    var mastered = 0
}

private struct ReviewOverview {
    let due: [StoredRecord]
    let pool: [StoredRecord]
    let mastered: Int
    let subjectCounts: [String: Int]
    let moduleStats: [ReviewModuleStat]

    static let empty = ReviewOverview(due: [], pool: [], mastered: 0, subjectCounts: [:], moduleStats: [])
}

private struct ReviewRecordInput: Sendable {
    let recordID: String
    let subject: String?
    let module: String?
    let indexPayload: Data?
    let createdAt: Date?

    init(record: StoredRecord) {
        recordID = record.recordID
        subject = record.subject
        module = record.module
        indexPayload = record.indexPayload
        createdAt = record.createdAt
    }
}

private struct ReviewRecordSnapshot: Sendable {
    let recordID: String
    let subject: String
    let module: String
    let status: String
    let lastReviewDate: Date?
    let createdAt: Date
    let isShenlun: Bool

    init(input: ReviewRecordInput) {
        // This pure value conversion runs with the aggregate on a detached
        // executor. SwiftData models never cross the actor boundary.
        let object: [String: Any]
        if let indexPayload = input.indexPayload,
           let value = try? JSONSerialization.jsonObject(with: indexPayload) as? [String: Any] {
            object = value
        } else {
            object = [:]
        }
        let indexedSubject = (object["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let storedSubject = input.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subject = storedSubject.isEmpty ? indexedSubject : storedSubject
        self.recordID = input.recordID
        self.subject = subject.isEmpty && (object["isShenlun"] as? Bool) == true ? "申论" : (subject.isEmpty ? "未分类" : subject)
        self.module = subject == SubjectDefinition.dataAnalysisSubject
            ? "" : (input.module ?? (object["module"] as? String ?? ""))
        self.status = object["status"] as? String ?? ""
        self.lastReviewDate = Self.parseDate(object["lastReviewDate"])
        self.createdAt = input.createdAt ?? .distantPast
        self.isShenlun = subject == "申论" || (object["isShenlun"] as? Bool) == true
    }

    private static func parseDate(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            let seconds = number.doubleValue > 10_000_000_000 ? number.doubleValue / 1_000 : number.doubleValue
            return Date(timeIntervalSince1970: seconds)
        }
        guard let value = value as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private struct ReviewOverviewValues: Sendable {
    let dueIDs: [String]
    let poolIDs: [String]
    let mastered: Int
    let subjectCounts: [String: Int]
    let moduleStats: [ReviewModuleStat]
}

private enum ReviewOverviewCalculator {
    static func make(from records: [ReviewRecordSnapshot], now: Date = .now) -> ReviewOverviewValues {
        var dueRecords: [ReviewRecordSnapshot] = []
        var counts: [ReviewModuleKey: ReviewModuleCounts] = [:]
        var mastered = 0
        for record in records {
            let key = ReviewModuleKey(subject: record.subject, module: record.module)
            var value = counts[key] ?? ReviewModuleCounts()
            value.total += 1
            if record.status == "已掌握" {
                mastered += 1
                value.mastered += 1
            }
            counts[key] = value
            if isDue(record, now: now) { dueRecords.append(record) }
        }
        dueRecords.sort {
            let left = $0.lastReviewDate ?? $0.createdAt
            let right = $1.lastReviewDate ?? $1.createdAt
            if left != right { return left < right }
            return $0.recordID < $1.recordID
        }
        let pool = dueRecords.isEmpty ? records : dueRecords
        var subjectCounts: [String: Int] = [:]
        for record in pool {
            let key = ReviewModuleKey(subject: record.subject, module: record.module)
            var value = counts[key] ?? ReviewModuleCounts()
            value.inPool += 1
            counts[key] = value
            subjectCounts[key.subject, default: 0] += 1
        }
        let stats = counts.map { key, value in
            ReviewModuleStat(subject: key.subject, module: key.module, total: value.total,
                             inPool: value.inPool, mastered: value.mastered)
        }.sorted {
            if $0.subject != $1.subject { return $0.subject < $1.subject }
            return $0.module < $1.module
        }
        return ReviewOverviewValues(
            dueIDs: dueRecords.map(\.recordID),
            poolIDs: pool.map(\.recordID),
            mastered: mastered,
            subjectCounts: subjectCounts,
            moduleStats: stats
        )
    }

    private static func isDue(_ record: ReviewRecordSnapshot, now: Date) -> Bool {
        if record.isShenlun {
            guard record.status != "已掌握" else { return false }
        } else {
            guard record.status == "未掌握" else { return false }
        }
        let date = record.lastReviewDate ?? record.createdAt
        return Calendar.current.dateComponents([.day], from: date, to: now).day ?? 0 >= 3
    }
}

struct ReviewView: View {
    @Binding private var isSession: Bool
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.rootTabSelection) private var rootTabSelection
    @Query(filter: #Predicate<StoredRecord> { record in record.collection == "errors" || record.collection == "exams" }) private var records: [StoredRecord]
    @AppStorage("native.review.sourcePartition.v1") private var sourceRawValue = LibraryReviewSource.real.rawValue
    @State private var queueIDs: [String] = []
    @State private var index = 0
    @State private var answer: ReviewAnswer?
    @State private var cachedOverview: ReviewOverview?
    @State private var reviewSourceCache = LibraryReviewSourceClassificationCache()
    @State private var queueIndexCache = ReviewQueueIndexCache()
    private var reviewSource: LibraryReviewSource { LibraryReviewSource(rawValue: sourceRawValue) ?? .real }
    private var sessionKey: String { "native.review.activeSession.\(reviewSource.rawValue)" }
    private var isReviewTabActive: Bool { rootTabSelection.wrappedValue == .review }

    init(isSessionActive: Binding<Bool>) {
        _isSession = isSessionActive
    }

    private var errors: [StoredRecord] {
        let reviewSources = reviewSourceCache.classifications(for: records)
        return records.filter { $0.collection == "errors" && reviewSources[$0.compoundID] == reviewSource }
    }
    private var pendingErrorCount: Int {
        let reviewSources = reviewSourceCache.classifications(for: records)
        return records.lazy.filter { $0.collection == "errors" && reviewSources[$0.compoundID] == .pending }.count
    }
    private var reviewPool: [StoredRecord] {
        cachedOverview?.pool ?? []
    }
    private var queue: [StoredRecord] {
        queueIndexCache.records(ids: queueIDs, errors: errors)
    }

    var body: some View {
        homeView
            .background(AppTheme.groupedBackground)
            .navigationTitle("复习")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $isSession) {
                sessionView
                    .background(AppTheme.groupedBackground)
                    .navigationTitle("复习训练")
                    .navigationBarTitleDisplayMode(.inline)
                    .secondaryPageTabBarHidden()
            }
            .onAppear {
                restoreSession()
                NativePerformanceLog.event("review onAppear isSession=\(isSession)")
            }
            .task(id: overviewTaskKey) {
                guard isReviewTabActive, !isSession else { return }
                await refreshOverview()
            }
            .onChange(of: queueIDs) { _, _ in persistSession() }
            .onChange(of: index) { _, _ in persistSession() }
            .onChange(of: isSession) { _, _ in persistSession() }
            .onChange(of: sourceRawValue) { _, _ in cachedOverview = nil }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { persistSession() }
            }
    }

    private var homeView: some View {
        let overview = cachedOverview ?? .empty
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("REVIEW MODE").font(AppTheme.auxiliaryFont.weight(.bold)).foregroundStyle(AppTheme.accent)
                    Text("今日复习").font(AppTheme.pageTitleFont)
                    Text("重新抽取历史错题，及时巩固薄弱知识点").font(AppTheme.bodyFont).foregroundStyle(.secondary)
                }
                reviewSourceSelector
                HStack(spacing: 10) {
                    overviewCard("待复习", overview.due.count, overview.due.isEmpty ? "暂无到期错题" : "超过3天未复习")
                    overviewCard("本轮题量", overview.pool.count, "可按科目开始")
                    overviewCard("已掌握", overview.mastered, "历史累计")
                }
                Text(overview.due.isEmpty ? (errors.isEmpty ? "还没有可复习的错题" : "当前没有到期错题，先展示全部历史错题") : "优先显示超过3天未复习的错题")
                    .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                VStack(spacing: 9) {
                    ForEach(SubjectDefinition.all) { subject in
                        let count = overview.subjectCounts[subject.name] ?? 0
                        Button { start(subject: subject.name) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: subject.systemImage).foregroundStyle(subject.color)
                                    .frame(width: 38, height: 38).background(subject.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(subject.name).font(AppTheme.cardTitleFont).foregroundStyle(.primary)
                                    Text("\(count) 题待复习").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                                }
                                Spacer(); Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                            }.nativeCard()
                        }.buttonStyle(.plain).disabled(count == 0)
                    }
                }
                if !overview.moduleStats.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("模块复习概览").font(AppTheme.sectionTitleFont)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            ForEach(overview.moduleStats) { stat in
                                Button {
                                    start(
                                        subject: stat.subject,
                                        module: stat.subject == SubjectDefinition.dataAnalysisSubject ? nil : stat.module
                                    )
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(stat.module.isEmpty ? stat.subject : SubjectDefinition.moduleTitle(stat.module, subject: stat.subject))
                                            .font(AppTheme.inputFont.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                        Text("\(stat.subject) · 共 \(stat.total) 题")
                                            .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary).lineLimit(1)
                                        HStack {
                                            Label("\(stat.inPool)", systemImage: "clock.arrow.circlepath")
                                            Spacer()
                                            Label("\(stat.mastered)", systemImage: "checkmark.circle")
                                        }
                                        .font(AppTheme.auxiliaryFont)
                                        .foregroundStyle(AppTheme.accent)
                                    }
                                    .nativeCard()
                                }
                                .buttonStyle(.plain)
                                .disabled(stat.inPool == 0)
                            }
                        }
                    }
                }
                Button("开始全部复习") { start(subject: nil) }
                    .buttonStyle(NativePrimaryButtonStyle()).disabled(overview.pool.isEmpty)
            }.padding(20)
        }
    }

    private var sessionView: some View {
        Group { if index >= queue.count { finishedView } else { questionView(queue[index]) } }
    }

    private var overviewRevision: [String] {
        [sourceRawValue] + records.map { "\($0.compoundID)|\($0.updatedAt?.timeIntervalSinceReferenceDate ?? 0)" }
    }

    private var overviewTaskKey: [String] {
        guard isReviewTabActive, !isSession else {
            return [isReviewTabActive ? "session" : "inactive"]
        }
        return ["active"] + overviewRevision
    }

    @MainActor
    private func refreshOverview() async {
        let started = ProcessInfo.processInfo.systemUptime
        let scopedErrors = errors
        let inputs = scopedErrors.map(ReviewRecordInput.init)
        let values = await Task.detached(priority: .utility) {
            let snapshots = inputs.map(ReviewRecordSnapshot.init)
            return ReviewOverviewCalculator.make(from: snapshots)
        }.value
        guard !Task.isCancelled else { return }
        let byID = Dictionary(scopedErrors.map { ($0.recordID, $0) }, uniquingKeysWith: { first, _ in first })
        cachedOverview = ReviewOverview(
            due: values.dueIDs.compactMap { byID[$0] },
            pool: values.poolIDs.compactMap { byID[$0] },
            mastered: values.mastered,
            subjectCounts: values.subjectCounts,
            moduleStats: values.moduleStats
        )
        NativePerformanceLog.mark("review overview records=\(inputs.count)", since: started)
    }

    private var reviewSourceSelector: some View {
        HStack(spacing: 7) {
            ForEach([LibraryReviewSource.real, .mock], id: \.self) { value in
                Button { sourceRawValue = value.rawValue } label: {
                    Text(value == .real ? "真题复盘" : "模拟题复盘")
                        .font(AppTheme.auxiliaryFont.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(reviewSource == value ? AppTheme.accent : Color.primary)
                        .background(reviewSource == value ? AppTheme.secondaryBackground : Color.clear, in: Capsule())
                }.buttonStyle(.plain)
            }
            Button { sourceRawValue = LibraryReviewSource.pending.rawValue } label: {
                Text("待确认 \(pendingErrorCount)")
                    .font(AppTheme.auxiliaryFont.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .foregroundStyle(reviewSource == .pending ? AppTheme.warning : Color.secondary)
                    .background(reviewSource == .pending ? AppTheme.warning.opacity(0.12) : Color.primary.opacity(0.045), in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(3).background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func isDue(_ record: StoredRecord, now: Date) -> Bool {
        let object = record.indexObject ?? [:]
        let status = object["status"] as? String ?? ""
        let isShenlun = isShenlunRecord(record)
        if isShenlun {
            guard status != "已掌握" else { return false }
        } else {
            guard status == "未掌握" else { return false }
        }
        let date = parseDate(object["lastReviewDate"]) ?? record.createdAt ?? .distantPast
        return Calendar.current.dateComponents([.day], from: date, to: now).day ?? 0 >= 3
    }

    @ViewBuilder
    private func questionView(_ record: StoredRecord) -> some View {
        if isShenlunRecord(record) {
            shenlunReviewView(record)
        } else {
            choiceQuestionView(record)
        }
    }

    private func shenlunReviewView(_ record: StoredRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Button { exitSession() } label: { Label("退出", systemImage: "chevron.left") }
                    Spacer()
                    Text("第 \(index + 1) / \(queue.count) 题")
                        .font(AppTheme.inputFont.weight(.semibold))
                }
                ProgressView(value: Double(index + 1), total: Double(max(1, queue.count)))
                    .tint(AppTheme.accent)
                ShenlunRecordContent(record: record)
                Button(index + 1 >= queue.count ? "完成本轮复盘" : "完成本题，下一题") {
                    completeShenlunReview(record)
                }
                .buttonStyle(NativePrimaryButtonStyle())
            }
            .padding(20)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.white)
    }

    private func choiceQuestionView(_ record: StoredRecord) -> some View {
        let object = record.jsonObject ?? [:]
        let options = (object["options"] as? [String] ?? []).filter { !$0.isEmpty }
        let correctOption = object["correctOption"] as? String ?? ""
        return ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack { Button { exitSession() } label: { Label("退出", systemImage: "chevron.left") }; Spacer(); Text("第 \(index + 1) / \(queue.count) 题").font(AppTheme.inputFont.weight(.semibold)) }
                ProgressView(value: Double(index + 1), total: Double(max(1, queue.count))).tint(AppTheme.accent)
                Text([record.subject, record.moduleDisplayTitle].compactMap { $0 }.joined(separator: " · ")).font(AppTheme.auxiliaryFont.weight(.semibold)).foregroundStyle(AppTheme.accent)
                Text(object["question"] as? String ?? "暂无题干").font(AppTheme.bodyFont).fixedSize(horizontal: false, vertical: true)
                if options.isEmpty {
                    NativeStatusCard(title: "这道错题没有选项", detail: "查看原题后，可直接标记为已复习。", systemImage: "doc.text", color: AppTheme.accent)
                    Button("标记为已复习") { submit(record: record, selected: correctOption) }.buttonStyle(NativePrimaryButtonStyle()).disabled(answer != nil)
                } else {
                    VStack(spacing: 9) {
                        ForEach(Array(options.enumerated()), id: \.offset) { offset, option in
                            let letter = String(UnicodeScalar(65 + offset)!)
                            let selected = answer?.selected == letter
                            let markerState: StudyOptionMarkerState = {
                                guard let answer else { return .unselected }
                                guard !correctOption.isEmpty else { return selected ? .selected : .unselected }
                                if letter == correctOption { return .correct }
                                return selected ? .incorrect : .unselected
                            }()
                            Button { submit(record: record, selected: letter) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    StudyOptionMarker(letter: letter, state: markerState, diameter: 27, font: AppTheme.inputFont)
                                    Text(option).font(AppTheme.bodyFont).foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading)
                                }.padding(12).background(optionBackground(letter: letter, correct: correctOption), in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(ReviewLockedAnswerButtonStyle()).disabled(answer != nil)
                        }
                    }
                }
                if let answer {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(answer.correct ? "回答正确" : "回答错误").font(AppTheme.cardTitleFont).foregroundStyle(answer.correct ? AppTheme.success : AppTheme.danger)
                        Text("正确答案：\(correctOption.isEmpty ? "未记录" : correctOption)").font(AppTheme.bodyFont)
                        if let cause = object["errorCause"] as? String, !cause.isEmpty {
                            Text("\(ManagedTagKind.errorCause.displayTitle)：\(cause)")
                                .font(AppTheme.auxiliaryFont)
                                .foregroundStyle(.secondary)
                        }
                    }.nativeCard()
                    Button(index + 1 >= queue.count ? "完成本轮" : "下一题") { index += 1; self.answer = nil }.buttonStyle(NativePrimaryButtonStyle())
                }
            }.padding(20)
        }
    }

    private var finishedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(AppTheme.success)
            Text("本轮复习完成").font(AppTheme.pageTitleFont)
            Text("这组错题已经重新训练一遍。" ).font(AppTheme.bodyFont).foregroundStyle(.secondary)
            Button("返回复习首页", action: exitSession).buttonStyle(NativePrimaryButtonStyle()).frame(maxWidth: 260)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func overviewCard(_ title: String, _ value: Int, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(value)").font(.system(size: 23, weight: .semibold)).monospacedDigit(); Text(title).font(AppTheme.inputFont.weight(.semibold)); Text(detail).font(AppTheme.auxiliaryFont).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).nativeCard()
    }
    private func start(subject: String?, module: String? = nil) {
        queueIDs = reviewPool.filter {
            (subject == nil || reviewSubject($0) == subject) && (module == nil || ($0.module ?? "") == module)
        }.map(\.recordID)
        index = 0
        answer = nil
        isSession = true
        persistSession()
    }

    private func reviewSubject(_ record: StoredRecord) -> String {
        if let subject = record.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
            return subject
        }
        if let subject = (record.indexObject?["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty {
            return subject
        }
        return isShenlunRecord(record) ? "申论" : "未分类"
    }

    private func isShenlunRecord(_ record: StoredRecord) -> Bool {
        record.isShenlunRecord
    }
    private func exitSession() { isSession = false; queueIDs = []; index = 0; answer = nil; UserDefaults.standard.removeObject(forKey: sessionKey) }

    private func persistSession() {
        guard isSession, !queueIDs.isEmpty, index < queueIDs.count else {
            if !isSession { UserDefaults.standard.removeObject(forKey: sessionKey) }
            return
        }
        let snapshot = ReviewSessionSnapshot(queueIDs: queueIDs, index: index)
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    private func restoreSession() {
        guard !isSession,
              let data = UserDefaults.standard.data(forKey: sessionKey),
              let snapshot = try? JSONDecoder().decode(ReviewSessionSnapshot.self, from: data)
        else { return }
        let existingIDs = Set(errors.map(\.recordID))
        let validQueue = snapshot.queueIDs.filter(existingIDs.contains)
        guard !validQueue.isEmpty, snapshot.index < validQueue.count else {
            UserDefaults.standard.removeObject(forKey: sessionKey)
            return
        }
        queueIDs = validQueue
        index = max(0, snapshot.index)
        answer = nil
        isSession = true
    }
    private func submit(record: StoredRecord, selected: String) {
        guard answer == nil else { return }
        var object = record.jsonObject ?? [:]
        let correctOption = object["correctOption"] as? String ?? ""
        let correct = !correctOption.isEmpty && selected == correctOption
        object["userOption"] = selected; object["reviewCount"] = ((object["reviewCount"] as? NSNumber)?.intValue ?? 0) + 1
        object["lastReviewDate"] = ISO8601DateFormatter().string(from: .now); object["updatedAt"] = ISO8601DateFormatter().string(from: .now); object["status"] = correct ? "已掌握" : "未掌握"
        if let payload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) { record.replacePayload(payload); record.updatedAt = .now; try? modelContext.save() }
        UINotificationFeedbackGenerator().notificationOccurred(correct ? .success : .error); answer = ReviewAnswer(selected: selected, correct: correct)
    }

    private func completeShenlunReview(_ record: StoredRecord) {
        var object = record.jsonObject ?? [:]
        let count = (object["reviewCount"] as? NSNumber)?.intValue ?? Int(object["reviewCount"] as? String ?? "") ?? 0
        object["reviewCount"] = count + 1
        object["lastReviewDate"] = ISO8601DateFormatter().string(from: .now)
        object["updatedAt"] = ISO8601DateFormatter().string(from: .now)
        // Keep the Shenlun workflow status unchanged; a review is not a correctness judgment.
        if let payload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            record.replacePayload(payload)
            record.updatedAt = .now
            try? modelContext.save()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        answer = nil
        index += 1
    }
    private func optionBackground(letter: String, correct: String) -> Color {
        guard let answer else { return AppTheme.secondaryBackground }; if letter == correct { return AppTheme.success.opacity(0.10) }; if letter == answer.selected { return AppTheme.danger.opacity(0.10) }; return AppTheme.secondaryBackground
    }
    private func reviewDate(_ record: StoredRecord) -> Date {
        parseDate(record.indexObject?["lastReviewDate"]) ?? record.createdAt ?? .distantPast
    }
    private func parseDate(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            let seconds = number.doubleValue > 10_000_000_000 ? number.doubleValue / 1_000 : number.doubleValue
            return Date(timeIntervalSince1970: seconds)
        }
        guard let value = value as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private struct ReviewLockedAnswerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed && isEnabled ? 0.86 : 1)
    }
}
