import SwiftData
import SwiftUI

private struct ExamRecordTarget: Hashable { let recordID: String }
private enum ExamTypeFilter: String, CaseIterable, Identifiable { case all = "全部", real = "真题", mock = "模拟卷"; var id: String { rawValue } }
private enum ExamSort: String, CaseIterable, Identifiable { case latest = "最新", accuracyHigh = "正确率高→低", accuracyLow = "正确率低→高"; var id: String { rawValue } }

private struct ExamScoreEntry {
    let id: String
    let score: Double
    let maximum: Double
    let date: Date
}

private struct ExamAccuracyEntry {
    let record: StoredRecord
    let accuracy: Double
}

private enum ExamDisplayFormatting {
    static func score(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        let raw = (value as? NSNumber)?.stringValue ?? (value as? String ?? "")
        guard let decimal = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")) else { return raw }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 16
        return formatter.string(from: NSDecimalNumber(decimal: decimal)) ?? raw
    }

    static func compactDuration(_ seconds: Int) -> String {
        guard seconds >= 0 else { return "—" }
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
        if minutes > 0 { return "\(minutes)′\(String(format: "%02d", remainder))″" }
        return "\(remainder)″"
    }
}

@MainActor
struct ExamsView: View {
    @Query(filter: #Predicate<StoredRecord> { $0.collection == "exams" }) private var records: [StoredRecord]
    @AppStorage("native.exams.showsReviewNotes") private var showsReviewNotes = true
    @State private var selectedType: ExamTypeFilter = .all
    @State private var selectedSort: ExamSort = .latest
    @State private var showNewExam = false
    @State private var attemptTarget: ExamRecordTarget?
    @State private var expandedNotes: Set<String> = []
    @State private var reviewDrafts = ExamReviewNoteDrafts()

    private var statisticsExams: [StoredRecord] {
        records.filter(matchesSelectedType)
    }
    private var exams: [StoredRecord] {
        if selectedSort == .latest {
            return statisticsExams.sorted { examDate($0) > examDate($1) }
        }
        return accuracySortedExams
    }

    private var accuracySortedExams: [StoredRecord] {
        let entries = statisticsExams.map { record in
            let accuracy = questionCounts(in: record).map { counts in
                Double(counts.correct) / Double(counts.total)
            } ?? -1
            return ExamAccuracyEntry(record: record, accuracy: accuracy)
        }
        return entries.sorted(by: compareAccuracy).map(\.record)
    }

    private func compareAccuracy(_ lhs: ExamAccuracyEntry, _ rhs: ExamAccuracyEntry) -> Bool {
        switch selectedSort {
        case .accuracyHigh:
            return lhs.accuracy > rhs.accuracy
        case .accuracyLow, .latest:
            return lhs.accuracy < rhs.accuracy
        }
    }

    private func matchesSelectedType(_ record: StoredRecord) -> Bool {
        let type = LibraryReviewSource.explicitValue(in: record.indexObject ?? [:]) ?? .pending
        switch selectedType {
        case .all: return true
        case .real: return type == .real
        case .mock: return type == .mock
        }
    }

    var body: some View {
        let visibleExams = exams
        let comparableScores = comparableScoreEntries
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                listFilters
                statisticsOverview(comparableScores)
                if visibleExams.isEmpty {
                    NativeStatusCard(title: "暂无套卷", detail: "点「记录套卷」添加一次考试", systemImage: "doc.text", color: AppTheme.accent)
                } else {
                    HStack {
                        Text("套卷记录")
                            .font(.system(size: 15, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        filterMenu(title: selectedSort.rawValue) {
                            ForEach(ExamSort.allCases) { value in Button(value.rawValue) { selectedSort = value } }
                        }
                    }
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(visibleExams, id: \.recordID) { exam in
                            examCard(exam)
                        }
                    }
                }
            }
            .frame(maxWidth: 900)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.groupedBackground)
        .navigationTitle("套卷统计")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showNewExam = true } label: {
                    Label("记录套卷", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                }
                .accessibilityLabel("记录新套卷")
                .accessibilityIdentifier("exams-add-record")
            }
        }
        .navigationDestination(isPresented: $showNewExam) {
            ExamEditorView().secondaryPageTabBarHidden()
        }
        .navigationDestination(item: $attemptTarget) { target in
            ExamAttemptDetailView(recordID: target.recordID, reviewDrafts: reviewDrafts)
                .secondaryPageTabBarHidden()
        }
    }

    private func statisticsOverview(_ scores: [ExamScoreEntry]) -> some View {
        let recent = Array(scores.suffix(5))
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                metric("套卷次数", "\(statisticsExams.count)")
                metric("平均得分", averageScoreText(scores), emphasized: true)
                metric("总体正确率", overallAccuracyText)
            }
            if !recent.isEmpty {
                HStack {
                    Text("得分走势")
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text("最近 \(recent.count) 次")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                }
                ExamScoreTrend(entries: recent)
                    .frame(height: 118)
            }
        }
        .padding(15)
        .background {
            RoundedRectangle(cornerRadius: 17).fill(
                LinearGradient(
                    colors: [AppTheme.accent.opacity(0.11), AppTheme.secondaryBackground],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(AppTheme.accent.opacity(0.12), lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }

    private var listFilters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                filterHeader.frame(minWidth: 210)
                reviewNoteVisibility.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 5) {
                filterHeader
                reviewNoteVisibility.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var reviewNoteVisibility: some View {
        Toggle("显示备注", isOn: $showsReviewNotes)
            .font(.system(size: 13))
            .tint(AppTheme.accent)
            .frame(minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("exams-show-review-notes")
    }

    private var filterHeader: some View {
        HStack(spacing: 2) {
            ForEach(ExamTypeFilter.allCases) { value in
                Button { selectedType = value } label: {
                    Text(value.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(selectedType == value ? AppTheme.accent : Color.primary)
                        .background(selectedType == value ? Color.white : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.055), in: Capsule())
    }

    private func examCard(_ exam: StoredRecord) -> some View {
        let object = exam.indexObject ?? [:]
        let examDraft = ExamDraft(record: exam)
        let score = ExamDisplayFormatting.score(object["score"]).nilIfEmpty ?? "—"
        let date = examDate(exam)
        let metrics = examDraft.metrics
        let correctCount = metrics.correctCount.map(String.init) ?? "—"
        let resultCount = metrics.totalQuestions.map(String.init) ?? "—"
        let accuracy = metrics.accuracyPercent.map { String(format: "%.2f%%", $0) } ?? "—"
        let duration = metrics.totalTimeSeconds.map(ExamDisplayFormatting.compactDuration) ?? "—"
        let note = ExamReviewNote(in: examDraft.original)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                attemptTarget = ExamRecordTarget(recordID: exam.recordID)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(examDraft.name.nilIfEmpty ?? "未命名套卷")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        NativeTagFlow(spacing: 6) {
                            Text("答对 \(correctCount)/\(resultCount)")
                            Text("· \(accuracy)")
                            Text("· \(duration)")
                        }
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(score)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel("得分 \(score)")
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exam-open-\(exam.recordID)")
            if date != .distantPast {
                Text(date, format: .dateTime.year().month().day())
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if showsReviewNotes, let summary = note.summary {
                notePreview(note, summary: summary, recordID: exam.recordID)
            }
        }
        .nativeCard(padding: 13)
    }

    private func notePreview(_ note: ExamReviewNote, summary: String, recordID: String) -> some View {
        let expanded = expandedNotes.contains(recordID)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expanded { expandedNotes.remove(recordID) }
                else { expandedNotes.insert(recordID) }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "note.text")
                        .foregroundStyle(AppTheme.accent)
                    Text(summary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("备注，\(summary)")
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityIdentifier("exam-review-preview-\(recordID)")
            if expanded {
                ExamReviewNoteContent(note: note)
                    .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 8)
        .background(AppTheme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func metric(_ title: String, _ value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(emphasized ? AppTheme.accent : Color.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(AppTheme.secondaryBackground.opacity(0.90), in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(AppTheme.accent.opacity(0.12), lineWidth: 0.8)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
    }

    private func filterMenu<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) { Text(title); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
                .font(AppTheme.auxiliaryFont.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AppTheme.secondaryBackground, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private var overallAccuracyText: String {
        let rows = statisticsExams.compactMap(questionCounts)
        let total = rows.reduce(0.0) { $0 + Double($1.total) }
        guard total > 0 else { return "—" }
        let correct = rows.reduce(0.0) { $0 + Double($1.correct) }
        return String(format: "%.2f%%", correct * 100 / total)
    }
    private var comparableScoreEntries: [ExamScoreEntry] {
        let scored = statisticsExams.compactMap { record -> ExamScoreEntry? in
            let object = record.indexObject ?? [:]
            guard let score = Double(numberText(object["score"])), score.isFinite,
                  let maximum = Double(numberText(object["maximumScore"])), maximum.isFinite, maximum > 0 else { return nil }
            return ExamScoreEntry(id: record.recordID, score: score, maximum: maximum, date: examDate(record))
        }
        .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
        guard let latest = scored.last else { return [] }
        return scored.filter { abs($0.maximum - latest.maximum) < 0.0001 }
    }
    private func averageScoreText(_ scores: [ExamScoreEntry]) -> String {
        guard !scores.isEmpty else { return "—" }
        let average = scores.reduce(0) { $0 + $1.score / Double(scores.count) }
        return formatNumber(average)
    }

    private func questionCounts(in record: StoredRecord) -> (total: Int, correct: Int)? {
        guard let object = record.indexObject else { return nil }
        let rows = ExamDraft.moduleResults(in: object)
        if !rows.isEmpty {
            let metrics = ExamReportParser.metrics(for: rows)
            guard let total = metrics.totalQuestions, let correct = metrics.correctCount else { return nil }
            return (total, correct)
        }
        guard let total = intValue(object["totalQuestions"]),
              let correct = intValue(object["correctCount"]),
              total > 0, correct >= 0, correct <= total else { return nil }
        return (total, correct)
    }
    private func examDate(_ record: StoredRecord) -> Date {
        guard let value = record.indexObject?["examDate"] as? String else { return record.createdAt ?? .distantPast }
        return ExamDraft.dayFormatter.date(from: value) ?? ISO8601DateFormatter().date(from: value) ?? record.createdAt ?? .distantPast
    }
    private func numberText(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        return (value as? NSNumber)?.stringValue ?? (value as? String ?? "")
    }
    private func intValue(_ value: Any?) -> Int? { Int(numberText(value)) }
    private func formatNumber(_ value: Double) -> String { String(format: value.rounded() == value ? "%.0f" : "%.2f", value) }
}

private struct ExamScoreTrend: View {
    let entries: [ExamScoreEntry]

    var body: some View {
        Canvas { context, size in
            drawTrend(in: size, context: context)
        }
        .accessibilityLabel("最近 \(entries.count) 次得分走势")
        .accessibilityValue(entries.map { "\(dateLabel($0.date))，\(scoreLabel($0.score)) 分" }.joined(separator: "，"))
        .accessibilityIdentifier("exam-score-trend")
    }

    private func drawTrend(in size: CGSize, context: GraphicsContext) {
        let scores = entries.map(\.score)
        guard let minimum = scores.min(), let maximum = scores.max() else { return }
        let plot = CGRect(x: 34, y: 19, width: max(1, size.width - 56), height: max(1, size.height - 41))
        let lower = floor(minimum / 10) * 10
        let upper = max(lower + 10, ceil(maximum / 10) * 10)
        let range = upper - lower
        guard range.isFinite, range > 0 else { return }
        func y(_ value: Double) -> CGFloat {
            plot.maxY - plot.height * CGFloat((value - lower) / range)
        }

        for value in [lower, lower + range / 2, upper] {
            let position = y(value)
            var rule = Path()
            rule.move(to: CGPoint(x: plot.minX, y: position))
            rule.addLine(to: CGPoint(x: plot.maxX, y: position))
            context.stroke(rule, with: .color(Color.secondary.opacity(0.18)), lineWidth: 0.8)
            context.draw(
                Text(scoreLabel(value)).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary),
                at: CGPoint(x: plot.minX - 6, y: position), anchor: .trailing
            )
        }

        let points = entries.enumerated().map { index, entry in
            let progress = entries.count == 1 ? 0.5 : CGFloat(index) / CGFloat(entries.count - 1)
            return CGPoint(x: plot.minX + plot.width * progress, y: y(entry.score))
        }
        if let first = points.first, let last = points.last, points.count > 1 {
            var line = Path()
            line.move(to: first)
            for point in points.dropFirst() { line.addLine(to: point) }
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: first.x, y: plot.maxY))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [AppTheme.accent.opacity(0.20), AppTheme.accent.opacity(0.02)]),
                startPoint: CGPoint(x: plot.midX, y: plot.minY),
                endPoint: CGPoint(x: plot.midX, y: plot.maxY)
            ))
            context.stroke(line, with: .color(AppTheme.accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }

        let peak = scores.firstIndex(of: maximum)
        for (index, point) in points.enumerated() {
            let isLatest = index == entries.count - 1
            let radius: CGFloat = isLatest ? 4 : 3
            if isLatest {
                let halo = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
                context.fill(Path(ellipseIn: halo), with: .color(AppTheme.accent.opacity(0.16)))
            }
            let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(isLatest ? AppTheme.accent : AppTheme.secondaryBackground))
            context.stroke(dot, with: .color(isLatest ? AppTheme.secondaryBackground : AppTheme.accent), lineWidth: 1.4)
            context.draw(
                Text(dateLabel(entries[index].date)).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary),
                at: CGPoint(x: point.x, y: plot.maxY + 13)
            )
            if isLatest || index == peak {
                context.draw(
                    Text(scoreLabel(entries[index].score)).font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundColor(AppTheme.accent),
                    at: CGPoint(x: point.x, y: point.y - 12)
                )
            }
        }
    }

    private func dateLabel(_ date: Date) -> String {
        guard date != .distantPast else { return "—" }
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        return String(format: "%02d.%02d", day.month ?? 0, day.day ?? 0)
    }

    private func scoreLabel(_ score: Double) -> String {
        if abs(score) > 999_999 { return String(format: "%.1e", score) }
        return ExamDisplayFormatting.score(score)
    }
}

private struct ExamModuleDisplayRow: Identifiable {
    let id: String
    let subject: String
    let parentSubject: String
    let result: ExamModuleResult?
    let isChild: Bool
    let isFoldableParent: Bool
    let startsGroup: Bool
}

private struct ExamSummaryMetric: Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

@MainActor
private struct ExamAttemptDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var records: [StoredRecord]
    @AppStorage("native.exams.detail.verbalExpanded.v1") private var verbalExpanded = true
    @AppStorage("native.exams.detail.reasoningExpanded.v1") private var reasoningExpanded = false
    @State private var showEdit = false
    @State private var showAddError = false
    let recordID: String
    let reviewDrafts: ExamReviewNoteDrafts

    private let foldableSubjects = ["言语理解与表达", "判断推理"]

    private var record: StoredRecord? { records.first { $0.collection == "exams" && $0.recordID == recordID } }
    private var draft: ExamDraft { ExamDraft(record: record) }
    private var object: [String: Any] { record?.indexObject ?? [:] }
    private var type: LibraryReviewSource { record.flatMap { LibraryReviewSource.explicitValue(in: $0.indexObject ?? [:]) } ?? .pending }
    private var linkedErrors: [StoredRecord] {
        records.filter { error in
            guard error.collection == "errors" else { return false }
            let examID = (error.indexObject?["sourceExamId"] as? String)
                ?? (error.reviewSourceMetadata["sourceExamId"] as? String)
            return examID == recordID
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let horizontalPadding: CGFloat = geometry.size.width < 360 ? 12 : (geometry.size.width < 520 ? 16 : 20)
            let cardPadding: CGFloat = geometry.size.width < 360 ? 12 : (geometry.size.width < 520 ? 16 : 20)
            let contentWidth = max(1, min(geometry.size.width, 900) - (horizontalPadding + cardPadding) * 2)

            ScrollView {
                if let record {
                    VStack(alignment: .leading, spacing: 12) {
                        summaryCard(padding: cardPadding, columns: contentWidth >= 380 ? 4 : 2)
                        ExamReviewNoteCard(
                            record: record, note: ExamReviewNote(in: record.jsonObject ?? [:]),
                            padding: cardPadding, drafts: reviewDrafts
                        )
                        resultCard(availableWidth: contentWidth, padding: cardPadding)
                        linkedErrorsCard(padding: cardPadding)
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 14)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                } else {
                    NativeStatusCard(title: "考试记录不存在", detail: "本次考试可能已被删除", systemImage: "doc.text", color: .secondary)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.groupedBackground)
        }
        .navigationTitle("套卷记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("编辑") { showEdit = true }.disabled(record == nil) }
        }
        .navigationDestination(isPresented: $showEdit) {
            if let record { ExamEditorView(record: record).secondaryPageTabBarHidden() }
        }
        .sheet(isPresented: $showAddError) {
            NavigationStack {
                LibraryRecordEditorView(
                    kind: .errors,
                    scope: LibraryScope(reviewSource: .mock),
                    preferredSourceExamID: recordID,
                    dismissAfterSave: true
                )
            }
            .secondaryPageTabBarHidden()
        }
    }

    private var formattedExamDate: String {
        guard let value = object["examDate"] as? String,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let date = ExamDraft.dayFormatter.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
            return "—"
        }
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
    }

    private var scoreValue: String { ExamDisplayFormatting.score(object["score"]).nilIfEmpty ?? "—" }
    private var maximumScoreValue: String { ExamDisplayFormatting.score(object["maximumScore"]).nilIfEmpty ?? "—" }

    private func summaryCard(padding: CGFloat, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text((object["name"] as? String)?.nilIfEmpty ?? "未命名套卷")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(formattedExamDate)
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    let maximum = maximumScoreValue
                    Text(maximum == "100" || maximum == "—" ? "本次得分" : "本次得分 · 满分 \(maximum)")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                    Text(scoreValue)
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .frame(maxWidth: columns == 4 ? 144 : 104, alignment: .trailing)
                .accessibilityElement(children: .combine)
            }
            Divider()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: columns),
                      alignment: .leading, spacing: 10) {
                ForEach(summaryMetrics) { metric in detailMetric(metric.title, metric.value) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, padding)
        .padding(.vertical, 13)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
    }

    private var summaryMetrics: [ExamSummaryMetric] {
        let metrics = draft.metrics
        let correct = metrics.correctCount.map(String.init) ?? "—"
        let total = metrics.totalQuestions.map(String.init) ?? "—"
        return [
            ExamSummaryMetric(
                title: "答对／总题数",
                value: metrics.correctCount == nil && metrics.totalQuestions == nil ? "—" : "\(correct)/\(total)"
            ),
            ExamSummaryMetric(title: "答错", value: metrics.wrongCount.map(String.init) ?? "—"),
            ExamSummaryMetric(title: "正确率", value: metrics.accuracyPercent.map { String(format: "%.2f%%", $0) } ?? "—"),
            ExamSummaryMetric(title: "本次用时", value: metrics.totalTimeSeconds.map(ExamDisplayFormatting.compactDuration) ?? "—")
        ]
    }

    private func resultCard(availableWidth: CGFloat, padding: CGFloat) -> some View {
        let rows = visibleModuleRows
        let metrics = draft.metrics

        return VStack(alignment: .leading, spacing: 8) {
            Text("模块成绩").font(AppTheme.sectionTitleFont)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)

            if rows.isEmpty {
                Text("暂无模块成绩")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                moduleTable(rows, columns: moduleColumnWidths(for: availableWidth))
            }

            if !metrics.conflictModules.isEmpty {
                Text("重复模块有冲突：\(metrics.conflictModules.sorted().joined(separator: "、"))")
                    .font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
            }
            ForEach(metrics.hierarchyWarnings, id: \.self) { warning in
                Text(warning + "；按父项统计，不重复累计子项。")
                    .font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nativeCard(padding: padding)
    }

    private func moduleTable(_ rows: [ExamModuleDisplayRow], columns: ModuleColumnWidths) -> some View {
        VStack(spacing: 3) {
            moduleTableHeader(columns: columns)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if row.startsGroup {
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(height: 0.5)
                    }
                    moduleResultRow(row, columns: columns)
                        .background {
                            if row.isChild {
                                let startsChildren = index == 0 || row.startsGroup || !rows[index - 1].isChild
                                let endsChildren = index == rows.count - 1
                                    || rows[index + 1].startsGroup || !rows[index + 1].isChild
                                UnevenRoundedRectangle(
                                    topLeadingRadius: startsChildren ? 6 : 0,
                                    bottomLeadingRadius: endsChildren ? 6 : 0,
                                    bottomTrailingRadius: endsChildren ? 6 : 0,
                                    topTrailingRadius: startsChildren ? 6 : 0
                                )
                                .fill(AppTheme.groupedBackground.opacity(0.72))
                            }
                        }
                }
            }
        }
    }

    private func moduleColumnWidths(for width: CGFloat) -> ModuleColumnWidths {
        if width < 260 { return ModuleColumnWidths(correct: 50, accuracy: 48, time: 56, spacing: 4, inset: 4) }
        if width < 300 { return ModuleColumnWidths(correct: 54, accuracy: 50, time: 60, spacing: 6, inset: 5) }
        if width < 420 { return ModuleColumnWidths(correct: 64, accuracy: 58, time: 76, spacing: 8, inset: 7) }
        let innerWidth = width - 20
        return ModuleColumnWidths(
            correct: innerWidth * 0.17, accuracy: innerWidth * 0.24 - 12,
            time: innerWidth * 0.20 - 12, spacing: 12, inset: 10,
            showsAccuracyBar: width >= 460
        )
    }

    private func moduleTableHeader(columns: ModuleColumnWidths) -> some View {
        HStack(alignment: .bottom, spacing: columns.spacing) {
            Text("模块")
                .padding(.leading, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("答对/题数")
                .frame(width: columns.correct, alignment: .trailing)
            Text("正确率")
                .frame(width: columns.accuracy, alignment: .trailing)
            Text("用时")
                .frame(width: columns.time, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, columns.inset)
        .padding(.vertical, 6)
        .background(AppTheme.groupedBackground, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }

    private func moduleResultRow(_ row: ExamModuleDisplayRow, columns: ModuleColumnWidths) -> some View {
        let counts = "\(displayValue(row.result?.correctCount))/\(displayValue(row.result?.totalQuestions))"
        let rawAccuracy = displayValue(row.result?.reportedAccuracy)
        let accuracy = rawAccuracy == "—" || rawAccuracy.hasSuffix("%") ? rawAccuracy : "\(rawAccuracy)%"
        let time = Int(row.result?.timeSeconds ?? "").map(ExamDisplayFormatting.compactDuration) ?? "—"
        let percentage = Double(rawAccuracy.trimmingCharacters(in: CharacterSet(charactersIn: " %％")))
        let minimumHeight: CGFloat = row.isFoldableParent ? 44 : (row.isChild ? 29 : 37)

        let content = HStack(alignment: .center, spacing: columns.spacing) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: isExpanded(row.parentSubject) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                    .opacity(row.isFoldableParent ? 1 : 0)
                    .accessibilityHidden(true)
                Text(row.subject)
                    .font(row.isChild ? .system(size: 13) : .system(size: 15, weight: .semibold))
                    .foregroundStyle(row.isChild ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, row.isChild ? 16 : 0)
            .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)

            moduleValue(counts, isChild: row.isChild)
                .frame(width: columns.correct, alignment: .trailing)
            HStack(spacing: 6) {
                if !row.isChild, columns.showsAccuracyBar, let percentage, (0...100).contains(percentage) {
                    accuracyBar(percentage)
                }
                moduleValue(accuracy, isChild: row.isChild, emphasized: !row.isChild)
            }
            .frame(width: columns.accuracy, alignment: .trailing)
            moduleValue(time, isChild: row.isChild)
                .frame(width: columns.time, alignment: .trailing)
        }
        .padding(.horizontal, columns.inset)

        return Group {
            if row.isFoldableParent {
                Button { toggleExpanded(row.parentSubject) } label: {
                    content.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(row.subject)，答对 \(counts)，正确率 \(accuracy)，用时 \(time)")
                .accessibilityValue(isExpanded(row.parentSubject) ? "已展开" : "已收起")
                .accessibilityHint("轻点切换子模块显示")
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func moduleValue(_ value: String, isChild: Bool, emphasized: Bool = false) -> some View {
        Text(value)
            .font(.system(size: isChild ? 13 : 14, weight: emphasized ? .semibold : .regular))
            .foregroundStyle(isChild ? Color.secondary : Color.primary)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func accuracyBar(_ percentage: Double) -> some View {
        Capsule()
            .fill(Color.primary.opacity(0.07))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(AppTheme.accent.opacity(0.48))
                    .frame(width: 34 * CGFloat(percentage / 100))
            }
            .frame(width: 34, height: 4)
            .accessibilityHidden(true)
    }

    private func displayValue(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        return value
    }

    private var moduleDisplayRows: [ExamModuleDisplayRow] {
        let lines = draft.moduleResults.filter { $0.subject != ExamModuleCatalog.placeholderSubject }
        var orderedParents: [String] = []
        for line in lines where !orderedParents.contains(line.parentSubject) {
            orderedParents.append(line.parentSubject)
        }

        var rows: [ExamModuleDisplayRow] = []
        for (groupIndex, parent) in orderedParents.enumerated() {
            let group = lines.filter { $0.parentSubject == parent }
            let parents = group.filter { $0.subject == parent }
            let children = group.filter { $0.subject != parent }
            let isFoldable = foldableSubjects.contains(parent) && !children.isEmpty
            let beginsGroup = groupIndex > 0

            if parents.isEmpty, !children.isEmpty, ExamModuleCatalog.topLevel.contains(parent) {
                rows.append(ExamModuleDisplayRow(
                    id: "module-parent-\(parent)", subject: parent, parentSubject: parent, result: nil,
                    isChild: false, isFoldableParent: isFoldable, startsGroup: beginsGroup
                ))
            } else {
                for (parentIndex, line) in parents.enumerated() {
                    rows.append(ExamModuleDisplayRow(
                        id: line.id, subject: line.subject, parentSubject: parent, result: line,
                        isChild: false, isFoldableParent: isFoldable, startsGroup: beginsGroup && parentIndex == 0
                    ))
                }
            }

            for (childIndex, line) in children.enumerated() {
                rows.append(ExamModuleDisplayRow(
                    id: line.id, subject: line.subject, parentSubject: parent, result: line,
                    isChild: true, isFoldableParent: false,
                    startsGroup: beginsGroup && parents.isEmpty && !(ExamModuleCatalog.topLevel.contains(parent)) && childIndex == 0
                ))
            }
        }
        return rows
    }

    private var visibleModuleRows: [ExamModuleDisplayRow] {
        moduleDisplayRows.filter { row in
            !row.isChild || !foldableSubjects.contains(row.parentSubject) || isExpanded(row.parentSubject)
        }
    }

    private func isExpanded(_ parent: String) -> Bool {
        switch parent {
        case "言语理解与表达": verbalExpanded
        case "判断推理": reasoningExpanded
        default: true
        }
    }

    private func toggleExpanded(_ parent: String) {
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.22)
        withAnimation(animation) {
            switch parent {
            case "言语理解与表达": verbalExpanded.toggle()
            case "判断推理": reasoningExpanded.toggle()
            default: break
            }
        }
    }

    private func linkedErrorsCard(padding: CGFloat) -> some View {
        let linkedErrors = self.linkedErrors
        let header = linkedErrorHeader(count: linkedErrors.count)
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    header
                    Spacer(minLength: 0)
                    linkedErrorActions
                }
                VStack(alignment: .leading, spacing: 4) {
                    header
                    linkedErrorActions
                }
            }

            ForEach(linkedErrors, id: \.recordID) { error in
                VStack(alignment: .leading, spacing: 3) {
                    Text(error.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    let metadata = [error.subject, error.moduleDisplayTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    if !metadata.isEmpty {
                        Text(metadata)
                            .font(AppTheme.auxiliaryFont)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    if error.recordID != linkedErrors.last?.recordID {
                        Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, padding)
        .padding(.vertical, 13)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
    }

    private func linkedErrorHeader(count: Int) -> some View {
        let wrongCount = draft.metrics.wrongCount.map(String.init) ?? "—"
        return VStack(alignment: .leading, spacing: 5) {
            Text("关联错题")
                .font(AppTheme.sectionTitleFont)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            Text("本次答错 \(wrongCount) 题 · 已关联 \(count) 题")
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var linkedErrorActions: some View {
        Menu {
            Button("选择已有错题") { showEdit = true }
            if type == .mock {
                Button("新增并关联错题") { showAddError = true }
            }
        } label: {
            ExamDetailActionLabel(title: "选择错题")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择错题")
    }

    private func detailMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleColumnWidths {
    let correct: CGFloat
    let accuracy: CGFloat
    let time: CGFloat
    let spacing: CGFloat
    let inset: CGFloat
    var showsAccuracyBar = false
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
