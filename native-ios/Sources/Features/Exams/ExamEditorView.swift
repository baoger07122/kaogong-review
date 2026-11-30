import Observation
import SwiftData
import SwiftUI
import UIKit

struct ExamEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    let recordID: String?
    @State private var draft: ExamDraft
    @State private var metricsState: ExamModuleMetricsState
    @State private var moduleEdit: ExamModuleEditDraft?
    @State private var moduleEditError: String?
    @State private var reviewNoteHTML: String
    @State private var reviewNoteEditorSession = NativeRichTextEditorSession()
    @State private var reviewNoteEditorSessionID = UUID()
    @State private var showDelete = false
    @State private var showReportParser = false
    @State private var reparseMessage: String?
    @State private var editorErrorMessage: String?

    init(record: StoredRecord? = nil) {
        recordID = record?.recordID
        let value = ExamDraft(record: record)
        if record == nil { value.maximumScore = "100" }
        _draft = State(initialValue: value)
        _metricsState = State(initialValue: ExamModuleMetricsState(lines: value.moduleResults))
        _reviewNoteHTML = State(initialValue: value.reviewNote)
    }

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = geometry.size.width < 520 ? 16 : 20
            ScrollView {
                formContent(compact: geometry.size.width < 450)
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(AppTheme.groupedBackground)
        .navigationTitle(recordID == nil ? "记录套卷" : "编辑套卷")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                ExamSaveToolbarButton(draft: draft, action: save)
            }
            if recordID != nil {
                ToolbarItem(placement: .bottomBar) {
                    Button("删除", role: .destructive) { showDelete = true }
                }
            }
        }
        .confirmationDialog("删除本次考试记录", isPresented: $showDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: remove)
            Button("取消", role: .cancel) {}
        } message: {
            Text("关联错题会保留，只解除与本次考试的关系。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { editorErrorMessage != nil },
            set: { if !$0 { editorErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) { editorErrorMessage = nil }
        } message: {
            Text(editorErrorMessage ?? "")
        }
        .sheet(isPresented: $showReportParser) {
            ExamReportParserSheet(
                draft: draft,
                onSaveText: { rawText in
                    draft.rawReport = rawText
                    showReportParser = false
                },
                onApplyParsed: { rawText, result, replacing in
                    applyParsedReport(rawText, result: result, replacing: replacing)
                }
            )
        }
    }

    @ViewBuilder
    private func formContent(compact: Bool) -> some View {
        let groups = ExamEntryModuleGroup.make(from: draft.moduleResults)
        VStack(alignment: .leading, spacing: 12) {
            ExamAttemptSection(draft: draft, compact: compact)
            ExamReportSummarySection(
                rawReport: draft.rawReport,
                moduleCount: groups.count,
                reparseMessage: reparseMessage,
                onEdit: {
                    guard commitModuleEdit() else { return }
                    showReportParser = true
                }
            )
            ExamResultSection(
                groups: groups, metricsState: metricsState, compact: compact,
                edit: $moduleEdit, editError: moduleEditError,
                onEdit: beginModuleEdit, onFinish: { _ = commitModuleEdit() },
                onCancel: cancelModuleEdit, onDelete: removeEditedModule
            )
            ExamEditorCard {
                VStack(alignment: .leading, spacing: 0) {
                    ExamScoreSection(draft: draft)
                    Divider()
                    ExamReviewNoteSection(
                        html: $reviewNoteHTML,
                        documentID: "exam-review-note:\(recordID ?? "new")",
                        sessionID: reviewNoteEditorSessionID,
                        session: reviewNoteEditorSession
                    )
                }
            }
            if recordID != nil {
                ExamLinkedErrorsSection(draft: draft, metricsState: metricsState)
            }
            ExamModuleMetricsObserver(draft: draft, metricsState: metricsState)
        }
    }

    private func beginModuleEdit(_ line: ExamModuleResult?) {
        guard commitModuleEdit() else { return }
        moduleEdit = ExamModuleEditDraft(line)
    }

    private func cancelModuleEdit() {
        moduleEdit = nil
        moduleEditError = nil
    }

    private func removeEditedModule() {
        guard let edit = moduleEdit, !edit.isNew else { return }
        draft.moduleResults.removeAll { $0.id == edit.id }
        cancelModuleEdit()
    }

    @discardableResult
    private func commitModuleEdit() -> Bool {
        guard let edit = moduleEdit else { return true }
        do {
            let line = try edit.finalized()
            if edit.isNew {
                draft.moduleResults.append(line)
            } else if let index = draft.moduleResults.firstIndex(where: { $0.id == edit.id }) {
                draft.moduleResults[index] = line
            }
            cancelModuleEdit()
            return true
        } catch {
            moduleEditError = error.localizedDescription
            return false
        }
    }

    private func applyParsedReport(
        _ rawText: String,
        result: ExamReportParser.Result,
        replacing: Bool
    ) {
        draft.rawReport = rawText
        var conflicts = result.duplicateConflicts
        if replacing {
            draft.moduleResults = result.lines
        } else {
            let merged = ExamReportMergePolicy.merge(
                result.lines,
                into: draft.moduleResults,
                carrying: result.duplicateConflicts
            )
            draft.moduleResults = merged.lines
            conflicts = merged.conflicts
        }

        var parts: [String] = []
        if !conflicts.isEmpty { parts.append("重复或冲突项：\(conflicts.joined(separator: "、"))，请检查") }
        if !result.unparsedLines.isEmpty { parts.append("未识别 \(result.unparsedLines.count) 行，原文已保留") }
        if !result.warnings.isEmpty { parts.append(contentsOf: result.warnings) }
        if parts.isEmpty {
            reparseMessage = replacing
                ? "已载入 \(draft.moduleResults.count) 项成绩，可逐项核对。"
                : "已合并空缺字段，原有手工内容保留。"
        } else {
            reparseMessage = parts.joined(separator: "；")
        }
        showReportParser = false
    }

    private func save() {
        guard commitModuleEdit() else {
            editorErrorMessage = moduleEditError
            return
        }
        metricsState.updateIfNeeded(from: draft.moduleResults)

        let noteCaptureStart = ProcessInfo.processInfo.systemUptime
        reviewNoteEditorSession.commitCompositionIfNeeded()
        draft.reviewNote = reviewNoteEditorSession.captureSnapshot()?.html
            ?? reviewNoteEditorSession.latestHTML()
            ?? reviewNoteHTML
        LibraryPerformanceLog.markIfSlow("exam.editor.note-capture", since: noteCaptureStart)

        do {
            let records = try modelContext.fetch(FetchDescriptor<StoredRecord>())
            _ = try ExamRepository.save(
                draft,
                derivedMetrics: metricsState.metrics,
                records: records,
                context: modelContext
            )
            dismiss()
        } catch {
            editorErrorMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func remove() {
        guard let recordID else { return }
        do {
            let records = try modelContext.fetch(FetchDescriptor<StoredRecord>())
            try ExamRepository.remove(id: recordID, records: records, context: modelContext)
            dismiss()
        } catch {
            editorErrorMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}

@MainActor
@Observable
private final class ExamModuleMetricsState {
    private(set) var metrics: ExamDerivedMetrics
    @ObservationIgnored private var sourceLines: [ExamModuleResult]

    init(lines: [ExamModuleResult]) {
        sourceLines = lines
        metrics = ExamReportParser.metrics(for: lines)
    }

    func updateIfNeeded(from lines: [ExamModuleResult]) {
        guard sourceLines != lines else { return }
        sourceLines = lines
        let started = ProcessInfo.processInfo.systemUptime
        metrics = ExamReportParser.metrics(for: lines)
        LibraryPerformanceLog.markIfSlow("exam.editor.module-metrics", since: started)
    }
}

private struct ExamModuleMetricsObserver: View {
    let draft: ExamDraft
    let metricsState: ExamModuleMetricsState

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear { metricsState.updateIfNeeded(from: draft.moduleResults) }
            .onChange(of: draft.moduleResults) { _, lines in
                metricsState.updateIfNeeded(from: lines)
            }
    }
}

private struct ExamSaveToolbarButton: View {
    let draft: ExamDraft
    let action: () -> Void

    var body: some View {
        Button("保存", action: action)
            .disabled(
                draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || draft.moduleResults.contains { $0.subject == ExamModuleCatalog.placeholderSubject }
            )
    }
}

private struct ExamAttemptSection: View {
    @Bindable var draft: ExamDraft
    let compact: Bool

    var body: some View {
        ExamEditorCard {
            VStack(alignment: .leading, spacing: 9) {
                ExamEditorSectionTitle(title: "套卷信息")
                TextField("套卷名称", text: $draft.name)
                    .textFieldStyle(ErrorFormTextFieldStyle())
                if compact {
                    VStack(alignment: .leading, spacing: 9) {
                        typeField
                        dateField
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        typeField.frame(maxWidth: .infinity)
                        dateField
                    }
                }
            }
        }
    }

    private var typeField: some View {
        VStack(alignment: .leading, spacing: 5) {
            ExamEditorFieldLabel(title: "考试类型")
            Picker("考试类型", selection: $draft.examType) {
                Text("真题").tag(LibraryReviewSource.real)
                Text("模拟卷").tag(LibraryReviewSource.mock)
                if draft.examType == .pending { Text("未分类").tag(LibraryReviewSource.pending) }
            }
            .pickerStyle(.segmented)
        }
    }

    private var dateField: some View {
        VStack(alignment: .leading, spacing: 5) {
            ExamEditorFieldLabel(title: "考试日期")
            DatePicker("考试日期", selection: $draft.examDate, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
        }
    }
}

private struct ExamReportSummarySection: View {
    let rawReport: String
    let moduleCount: Int
    let reparseMessage: String?
    let onEdit: () -> Void
    @State private var showsReport = false

    var body: some View {
        ExamEditorCard {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        status.fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        actions.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        status
                        actions
                    }
                }
                if !rawReport.isEmpty && showsReport {
                    Text(rawReport)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                }
                if let reparseMessage {
                    Text(reparseMessage).font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            ExamEditorSectionTitle(title: "成绩报告")
            if rawReport.isEmpty {
                Text("尚未粘贴成绩报告").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
            } else {
                Text(moduleCount > 0 ? "已录入 \(moduleCount) 个模块" : "已保留原文")
                    .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if !rawReport.isEmpty {
                Button(showsReport ? "收起原文" : "查看原文") { showsReport.toggle() }
                    .frame(minHeight: 44)
            }
            Button(rawReport.isEmpty ? "粘贴成绩报告" : "重新粘贴", action: onEdit)
                .frame(minHeight: 44)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.accent)
        .buttonStyle(.plain)
    }
}

private struct ExamScoreSection: View {
    @Bindable var draft: ExamDraft

    var body: some View {
        HStack(spacing: 6) {
            ExamEditorSectionTitle(title: "实际得分")
            Spacer(minLength: 4)
            scoreField("得分", text: $draft.score)
            Text("/").foregroundStyle(.secondary)
            scoreField("满分", text: $draft.maximumScore)
        }
        .padding(.bottom, 9)
    }

    private func scoreField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .textFieldStyle(ErrorFormTextFieldStyle())
            .frame(maxWidth: 68)
            .accessibilityLabel(title)
    }
}

private struct ExamResultSection: View {
    let groups: [ExamEntryModuleGroup]
    let metricsState: ExamModuleMetricsState
    let compact: Bool
    @Binding var edit: ExamModuleEditDraft?
    let editError: String?
    let onEdit: (ExamModuleResult?) -> Void
    let onFinish: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    @State private var expandedGroups: Set<String> = []

    var body: some View {
        ExamEditorCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ExamEditorSectionTitle(title: "模块成绩")
                    Spacer()
                    Button { onEdit(nil) } label: {
                        Label("添加模块", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(edit?.isNew == true)
                }
                ExamDerivedMetricsSummary(metrics: metricsState.metrics, compact: compact)
                if edit?.isNew == true { moduleEditor }
                if groups.isEmpty && edit == nil {
                    Text("粘贴成绩报告导入，或手动添加模块。")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                }
                if !groups.isEmpty {
                    VStack(spacing: 0) {
                        if !compact {
                            HStack(spacing: 8) {
                                Text("模块").frame(maxWidth: .infinity, alignment: .leading)
                                ExamEntryModuleValues(counts: "答对 / 题数", accuracy: "正确率", time: "用时")
                                Color.clear.frame(width: 44, height: 0).accessibilityHidden(true)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 5)
                        }
                        ForEach(groups) { group in
                            moduleGroup(group)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func moduleGroup(_ group: ExamEntryModuleGroup) -> some View {
        let isExpanded = expandedGroups.contains(group.id) || group.children.contains { $0.id == edit?.id }
        let toggle: (() -> Void)? = group.children.isEmpty ? nil : {
            if expandedGroups.contains(group.id) { expandedGroups.remove(group.id) }
            else { expandedGroups.insert(group.id) }
        }
        if group.parents.isEmpty {
            let metrics = ExamReportParser.metrics(for: group.children)
            ExamEntryModuleRow(
                title: group.id, counts: counts(correct: metrics.correctCount, total: metrics.totalQuestions),
                accuracy: metrics.accuracyPercent, seconds: metrics.totalTimeSeconds,
                compact: compact, expanded: isExpanded, onToggle: toggle
            )
        } else {
            ForEach(group.parents) { line in
                moduleRow(line, isChild: false, expanded: isExpanded, onToggle: line.id == group.parents.first?.id ? toggle : nil)
            }
        }
        if isExpanded {
            ForEach(group.children) { line in
                moduleRow(line, isChild: true)
            }
        }
    }

    private func moduleRow(
        _ line: ExamModuleResult, isChild: Bool, expanded: Bool = false, onToggle: (() -> Void)? = nil
    ) -> some View {
        let accuracy = line.validCounts.map { Double($0.correct) / Double($0.total) * 100 }
        return VStack(spacing: 0) {
            ExamEntryModuleRow(
                title: line.subject, counts: counts(correct: Int(line.correctCount), total: Int(line.totalQuestions)),
                accuracy: accuracy ?? Double(line.reportedAccuracy), seconds: Int(line.timeSeconds),
                compact: compact, isChild: isChild, expanded: expanded, onToggle: onToggle,
                onEdit: { onEdit(line) }, isEditing: edit?.id == line.id
            )
            if edit?.id == line.id { moduleEditor }
        }
    }

    @ViewBuilder
    private var moduleEditor: some View {
        if let editBinding = Binding($edit) {
            ExamModuleInlineEditor(
                edit: editBinding, compact: compact, error: editError,
                onFinish: onFinish, onCancel: onCancel, onDelete: onDelete
            )
            .id(editBinding.wrappedValue.id)
            .padding(.vertical, 5)
        }
    }

    private func counts(correct: Int?, total: Int?) -> String {
        "\(correct.map(String.init) ?? "—") / \(total.map(String.init) ?? "—")"
    }
}

private struct ExamEntryModuleGroup: Identifiable {
    let id: String
    var parents: [ExamModuleResult] = []
    var children: [ExamModuleResult] = []

    static func make(from lines: [ExamModuleResult]) -> [Self] {
        var groups: [String: Self] = [:]
        var order: [String] = []
        for line in lines {
            let canonical = ExamModuleCatalog.canonicalSubject(line.subject)
            let parent = canonical.map(ExamModuleCatalog.parentSubject(for:)) ?? line.parentSubject
            let groupID = parent.isEmpty ? line.subject : parent
            if groups[groupID] == nil { order.append(groupID) }
            if (canonical ?? line.subject) == groupID {
                groups[groupID, default: Self(id: groupID)].parents.append(line)
            } else {
                groups[groupID, default: Self(id: groupID)].children.append(line)
            }
        }
        let standard = ExamModuleCatalog.topLevel
        return (standard + order.filter { !standard.contains($0) }).compactMap { groups[$0] }
    }
}

private struct ExamEntryModuleValues: View {
    let counts: String
    let accuracy: String
    let time: String

    var body: some View {
        HStack(spacing: 8) {
            Text(counts).frame(width: 78, alignment: .trailing)
            Text(accuracy).frame(width: 58, alignment: .trailing)
            Text(time).frame(width: 63, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .monospacedDigit()
    }
}

private struct ExamEntryModuleRow: View {
    let title: String
    let counts: String
    let accuracy: Double?
    let seconds: Int?
    let compact: Bool
    var isChild = false
    var expanded = false
    var onToggle: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var isEditing = false

    private var percent: String {
        guard let accuracy, (0...100).contains(accuracy) else { return "—" }
        return String(format: "%.0f%%", accuracy)
    }

    private var time: String {
        guard let seconds, seconds >= 0 else { return "—" }
        return ExamModuleEditDraft.editableTime(String(seconds))
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                if let onToggle {
                    Button(action: onToggle) {
                        titleBlock(icon: expanded ? "chevron.down" : "chevron.right")
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(expanded ? "收起子模块" : "展开子模块")
                } else {
                    titleBlock(icon: nil)
                }
                if !compact {
                    ExamEntryModuleValues(counts: counts, accuracy: percent, time: time)
                        .font(.system(size: 14))
                }
                if let onEdit {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .disabled(isEditing)
                    .accessibilityLabel("编辑\(title)")
                } else {
                    Color.clear.frame(width: 44, height: 0).accessibilityHidden(true)
                }
            }
            .padding(.leading, isChild ? 16 : 0)
            .background(isChild ? Color.primary.opacity(0.025) : Color.clear)
        }
    }

    private func titleBlock(icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: isChild ? .regular : .medium))
                if compact {
                    Text("\(counts) · \(percent) · \(time)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

private struct ExamModuleInlineEditor: View {
    @Binding var edit: ExamModuleEditDraft
    let compact: Bool
    let error: String?
    let onFinish: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ExamEditorSectionTitle(title: edit.isNew ? "添加模块" : "编辑模块")
                Spacer()
                if !edit.isNew {
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.danger)
                    .accessibilityLabel("移除本行")
                }
            }
            Picker("模块", selection: $edit.line.subject) {
                if !ExamModuleCatalog.selectableSubjects.contains(edit.line.subject) {
                    Text(edit.line.subject).tag(edit.line.subject)
                }
                ForEach(ExamModuleCatalog.topLevel, id: \.self) { parent in
                    if let children = ExamModuleCatalog.children[parent], !children.isEmpty {
                        Section(parent) {
                            Text(parent).tag(parent)
                            ForEach(children, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        Text(parent).tag(parent)
                    }
                }
            }
            .pickerStyle(.menu)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: compact ? 2 : 4), spacing: 8) {
                field("总题数", text: $edit.line.totalQuestions, keyboard: .numberPad)
                field("答对", text: $edit.line.correctCount, keyboard: .numberPad)
                field("报告率 %", text: $edit.line.reportedAccuracy, keyboard: .decimalPad)
                field("用时", placeholder: "分:秒", text: $edit.timeText, keyboard: .numbersAndPunctuation)
            }
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(AppTheme.danger)
            }
            HStack(spacing: 14) {
                Spacer()
                Button("取消", action: onCancel).frame(minHeight: 44)
                Button("完成", action: onFinish).frame(minHeight: 44)
                    .fontWeight(.semibold)
            }
            .font(.system(size: 13))
            .foregroundStyle(AppTheme.accent)
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(AppTheme.accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(AppTheme.accent.opacity(0.24), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func field(_ title: String, placeholder: String = "—", text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ExamEditorFieldLabel(title: title)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .textFieldStyle(ErrorFormTextFieldStyle())
                .accessibilityLabel(title)
        }
    }
}

private struct ExamDerivedMetricsSummary: View {
    let metrics: ExamDerivedMetrics
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: compact ? 3 : 5), alignment: .leading, spacing: 10) {
                metricText("总题数", metrics.totalQuestions.map(String.init) ?? "—")
                metricText("答对", metrics.correctCount.map(String.init) ?? "—")
                metricText("答错", metrics.wrongCount.map(String.init) ?? "—")
                metricText("正确率", metrics.accuracyPercent.map { String(format: "%.2f%%", $0) } ?? "—")
                metricText("总用时", metrics.totalTimeSeconds.map { ExamModuleEditDraft.editableTime(String($0)) } ?? "—")
            }
            .padding(10)
            .background(AppTheme.accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
            if !metrics.conflictModules.isEmpty {
                Text("以下模块存在互相矛盾的重复数据，请核对：\(metrics.conflictModules.sorted().joined(separator: "、"))")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(AppTheme.warning)
            }
            ForEach(metrics.hierarchyWarnings, id: \.self) { warning in
                Text(warning + "，请人工核对；统计仍只取总项，不重复累计子项。")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(AppTheme.warning)
            }
        }
    }

    private func metricText(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ExamEditorFieldLabel(title: title)
            Text(value)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityLabel("\(title) \(value)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExamLinkedErrorsSection: View {
    @Query private var records: [StoredRecord]
    let draft: ExamDraft
    let metricsState: ExamModuleMetricsState
    @State private var classificationCache = LibraryReviewSourceClassificationCache()
    @State private var projection = ExamLinkedErrorProjection()

    var body: some View {
        ExamEditorCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    ExamEditorSectionTitle(title: "关联错题")
                    Spacer()
                    Text("已关联 \(projection.linkedCount) 条 · 本次做错 \(metricsState.metrics.wrongCount.map(String.init) ?? "未知") 题")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                }
                if draft.examType != .mock {
                    Text("仅模拟卷可从本次记录直接添加关联错题；正确题数和错题记录数分别统计。")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                }
                if projection.candidates.isEmpty {
                    Text("当前来源下暂无可关联错题")
                        .font(AppTheme.bodyFont)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(projection.candidates) { error in
                        Button { toggleError(error.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: draft.linkedErrorIDs.contains(error.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(draft.linkedErrorIDs.contains(error.id) ? AppTheme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(error.title).font(AppTheme.inputFont).foregroundStyle(.primary).lineLimit(1)
                                    Text(error.displayMetadata)
                                        .font(AppTheme.auxiliaryFont)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear(perform: refreshProjection)
        .onChange(of: draft.examType) { _, _ in refreshProjection() }
        .onChange(of: draft.id) { _, _ in refreshProjection() }
        .onChange(of: recordRevision) { _, _ in refreshProjection() }
    }

    private var recordRevision: [ExamEditorRecordRevision] {
        records
            .filter { $0.collection == "errors" || $0.collection == "exams" }
            .map(ExamEditorRecordRevision.init)
            .sorted { $0.compoundID < $1.compoundID }
    }

    private func refreshProjection() {
        let started = ProcessInfo.processInfo.systemUptime
        let errorRecords = records.filter { $0.collection == "errors" }
        let classifications = classificationCache.classifications(for: records)
        let candidates = errorRecords
            .filter { classifications[$0.compoundID] == draft.examType }
            .sorted {
                ($0.createdAt ?? $0.updatedAt ?? .distantPast)
                    > ($1.createdAt ?? $1.updatedAt ?? .distantPast)
            }
            .prefix(100)
            .map {
                ExamLinkedErrorCandidate(
                    id: $0.recordID,
                    title: $0.title,
                    subject: $0.subject,
                    module: $0.module
                )
            }
        let linkedCount = errorRecords.filter {
            $0.reviewSourceMetadata["sourceExamId"] as? String == draft.id
        }.count
        projection = ExamLinkedErrorProjection(candidates: Array(candidates), linkedCount: linkedCount)
        LibraryPerformanceLog.markIfSlow("exam.editor.linked-error-projection", since: started)
    }

    private func toggleError(_ id: String) {
        if draft.linkedErrorIDs.contains(id) { draft.linkedErrorIDs.remove(id) }
        else { draft.linkedErrorIDs.insert(id) }
    }
}

private struct ExamEditorRecordRevision: Equatable {
    let identity: ObjectIdentifier
    let compoundID: String
    let updatedAt: Date?
    let payloadCount: Int
    let indexPayloadCount: Int

    init(_ record: StoredRecord) {
        identity = ObjectIdentifier(record)
        compoundID = record.compoundID
        updatedAt = record.updatedAt
        payloadCount = record.payload.count
        indexPayloadCount = record.indexPayload?.count ?? 0
    }
}

private struct ExamLinkedErrorCandidate: Identifiable {
    let id: String
    let title: String
    let subject: String?
    let module: String?

    var displayMetadata: String {
        [subject, SubjectDefinition.libraryModuleTitle(module, subject: subject)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

private struct ExamLinkedErrorProjection {
    var candidates: [ExamLinkedErrorCandidate] = []
    var linkedCount = 0
}

private struct ExamReviewNoteSection: View {
    @Binding var html: String
    let documentID: String
    let sessionID: UUID
    let session: NativeRichTextEditorSession
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if isExpanded {
                    session.commitCompositionIfNeeded()
                    html = session.captureSnapshot()?.html ?? session.latestHTML() ?? html
                }
                isExpanded.toggle()
            } label: {
                HStack(spacing: 8) {
                    ExamEditorSectionTitle(title: "复盘备注").foregroundStyle(.primary)
                    Spacer()
                    Text(isExpanded ? "收起" : (html.isEmpty ? "选填" : "查看"))
                        .font(.system(size: 12))
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(AppTheme.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                NativeRichTextEditor(
                    html: $html,
                    minHeight: 140,
                    editorSession: session,
                    editorDocumentID: documentID,
                    editorSessionID: sessionID,
                    defersPhotoPickerToParent: false
                )
            }
        }
    }
}

private struct ExamReportParserSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reportTextDraft = ""
    @State private var reportPreview: ExamReportParser.Result?
    @State private var parseMessage: String?
    @State private var showReplaceConfirmation = false
    let draft: ExamDraft
    let onSaveText: (String) -> Void
    let onApplyParsed: (String, ExamReportParser.Result, Bool) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button {
                        if let clipboard = UIPasteboard.general.string, !clipboard.isEmpty {
                            reportTextDraft = clipboard
                            reportPreview = nil
                            parseMessage = nil
                        } else {
                            parseMessage = "剪贴板中没有可粘贴的文字。"
                        }
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(NativeSecondaryButtonStyle())

                    Button {
                        reportTextDraft = ""
                        reportPreview = nil
                        parseMessage = nil
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                    .buttonStyle(NativeSecondaryButtonStyle())

                    Spacer()
                    Button(action: parseReportDraft) {
                        Label("解析", systemImage: "text.magnifyingglass")
                    }
                    .buttonStyle(NativePrimaryButtonStyle())
                    .disabled(reportTextDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                TextEditor(text: $reportTextDraft)
                    .modifier(NativeDirectionalTextFieldNavigation())
                    .font(AppTheme.inputFont)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 190)
                    .padding(8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 0.7))
                    .onChange(of: reportTextDraft) { _, _ in
                        reportPreview = nil
                        parseMessage = nil
                    }

                if let parseMessage {
                    Text(parseMessage).font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
                }
                if let reportPreview {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("识别到 \(reportPreview.lines.count) 项成绩")
                                .font(AppTheme.inputFont.weight(.semibold))
                            ForEach(reportPreview.lines) { line in
                                Text("\(line.subject) · \(line.totalQuestions) 题 · 答对 \(line.correctCount) · \(line.timeSeconds.isEmpty ? "用时未知" : examFormatDuration(seconds: Int(line.timeSeconds) ?? 0))")
                                    .font(AppTheme.auxiliaryFont)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(reportPreview.duplicateConflicts, id: \.self) { subject in
                                Text("重复数据有冲突：\(subject)，请核对。")
                                    .font(AppTheme.auxiliaryFont)
                                    .foregroundStyle(AppTheme.warning)
                            }
                            ForEach(reportPreview.warnings, id: \.self) { warning in
                                Text(warning).font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
                            }
                            if !reportPreview.unparsedLines.isEmpty {
                                Text("未识别 \(reportPreview.unparsedLines.count) 行，原文会保留：\(reportPreview.unparsedLines.prefix(6).joined(separator: "；"))")
                                    .font(AppTheme.auxiliaryFont)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }

                Spacer(minLength: 0)
                if let reportPreview, !reportPreview.lines.isEmpty {
                    if draft.moduleResults.isEmpty {
                        VStack(spacing: 7) {
                            Button("载入解析结果") { saveParsedReport(replacing: true) }
                                .buttonStyle(NativePrimaryButtonStyle())
                            Button("仅保存原文", action: saveReportTextOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(spacing: 7) {
                            HStack {
                                Button("合并空缺字段") { saveParsedReport(replacing: false) }
                                    .buttonStyle(NativeSecondaryButtonStyle())
                                    .frame(maxWidth: .infinity)
                                Button("替换现有明细", role: .destructive) {
                                    showReplaceConfirmation = true
                                }
                                .buttonStyle(NativeDangerButtonStyle())
                                .frame(maxWidth: .infinity)
                            }
                            Button("仅保存原文", action: saveReportTextOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    Button("仅保存原文", action: saveReportTextOnly)
                        .buttonStyle(NativePrimaryButtonStyle())
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
            .background(AppTheme.groupedBackground)
            .navigationTitle("成绩报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .confirmationDialog("替换现有成绩明细？", isPresented: $showReplaceConfirmation, titleVisibility: .visible) {
                Button("替换明细", role: .destructive) { saveParsedReport(replacing: true) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("替换会覆盖当前编辑中的明细；合并只补空字段。成绩记录尚未保存到数据库。")
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { reportTextDraft = draft.rawReport }
    }

    private func parseReportDraft() {
        let result = ExamReportParser.parse(reportTextDraft)
        reportPreview = result
        if result.lines.isEmpty {
            parseMessage = result.unparsedLines.isEmpty
                ? "没有解析出可识别的成绩行。原文不会丢失。"
                : "没有识别到成绩。未识别内容会保留：\(result.unparsedLines.prefix(3).joined(separator: "；"))"
        } else {
            parseMessage = nil
        }
    }

    private func saveReportTextOnly() {
        onSaveText(reportTextDraft)
        dismiss()
    }

    private func saveParsedReport(replacing: Bool) {
        guard let reportPreview, !reportPreview.lines.isEmpty else { return }
        onApplyParsed(reportTextDraft, reportPreview, replacing)
        dismiss()
    }
}

private struct ExamEditorCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color(red: 0.88, green: 0.88, blue: 0.88), lineWidth: 0.8)
            )
    }
}

private struct ExamEditorSectionTitle: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 13, weight: .medium))
    }
}

private struct ExamEditorFieldLabel: View {
    let title: String

    var body: some View {
        Text(title).font(.system(size: 11, weight: .regular)).foregroundStyle(.secondary)
    }
}

private func examFormatDuration(seconds: Int) -> String {
    if seconds >= 3_600 { return "\(seconds / 3_600)小时\((seconds % 3_600) / 60)分" }
    if seconds >= 60 { return "\(seconds / 60)分\(seconds % 60)秒" }
    return "\(seconds)秒"
}
