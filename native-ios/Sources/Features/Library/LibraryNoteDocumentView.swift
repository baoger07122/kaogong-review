import SwiftData
import SwiftUI

@MainActor
struct LibraryNoteDocumentView: View {
    private struct Fields: Equatable {
        var title: String
        var content: String
        var subject: String
        var module: String

        init(_ draft: LibraryRecordDraft) {
            title = draft.title
            content = draft.content
            subject = draft.subject
            module = draft.module
        }

        var hasContent: Bool {
            if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
            if content.contains("[[NATIVE_")
                || content.range(of: #"(?i)<(?:img|table|hr)\b"#, options: .regularExpression) != nil { return true }
            return !content
                .replacingOccurrences(
                    of: #"(?is)<(?:head|style|script)\b[^>]*>.*?</(?:head|style|script)\s*>|<[^>]*>|&nbsp;|&#160;|&#xA0;"#,
                    with: "", options: .regularExpression
                )
                .replacingOccurrences(of: "\u{200B}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        func applying(to baseline: LibraryRecordDraft) -> LibraryRecordDraft {
            var draft = baseline
            let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.title = cleanedTitle.isEmpty ? "未命名笔记" : cleanedTitle
            draft.content = content
            draft.subject = subject
            draft.module = module
            return draft
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isTitleFocused: Bool
    @StateObject private var editorSession = NativeRichTextEditorSession()
    @State private var editorSessionID = UUID()
    @State private var baseline: LibraryRecordDraft
    @State private var fields: Fields
    @State private var savedFields: Fields
    @State private var preparedBody: (html: String, text: NSAttributedString)?
    @State private var readableBody: NativeRichTextDisplayRenderResult?
    @State private var quantityModules: [String] = []
    @State private var saveTask: Task<Bool, Never>?
    @State private var saveError: String?
    @State private var isLeaving = false
    @State private var confirmsDelete = false
    @State private var confirmsDiscard = false
    private let scope: LibraryScope

    init(scope: LibraryScope, record: StoredRecord? = nil) {
        self.scope = scope
        var draft = LibraryRecordDraft(kind: .notes, scope: scope, record: record)
        if record == nil { draft.id = "note_\(UUID().uuidString.lowercased())" }
        _baseline = State(initialValue: draft)
        _savedFields = State(initialValue: Fields(draft))
        if record == nil, let previous = LibraryDraftStore.load(kind: .notes, scope: scope) {
            previous.applying(to: &draft)
        }
        _fields = State(initialValue: Fields(draft))
    }

    private var hasSavedRecord: Bool { baseline.originalPayload != nil }
    private var needsSave: Bool {
        fields != savedFields && (hasSavedRecord || fields.hasContent)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("笔记标题", text: $fields.title, axis: .vertical)
                    .font(.system(size: 23, weight: .semibold))
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .focused($isTitleFocused)
                    .accessibilityIdentifier("library-note-document-title")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { classification(fitsSingleRow: true) }
                    VStack(alignment: .leading, spacing: 2) { classification(fitsSingleRow: false) }
                }
                if let saveError {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(saveError).foregroundStyle(AppTheme.warning)
                        Button("重试") { Task { await savePending() } }
                    }
                    .font(AppTheme.auxiliaryFont)
                }
                noteBody
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .disabled(isLeaving)
        }
        .background(Color.white.ignoresSafeArea())
        .toolbarBackground(Color.white, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .environment(\.colorScheme, .light)
        .toolbarColorScheme(.light, for: .navigationBar)
        .navigationTitle("笔记")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(needsSave || saveTask != nil)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: leave) { Label("返回", systemImage: "chevron.left").labelStyle(.iconOnly) }
                    .disabled(isLeaving)
                    .accessibilityIdentifier("library-note-document-back")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Text(saveStatus)
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("library-note-document-save-status")
                if hasSavedRecord {
                    Menu {
                        Button("删除笔记", role: .destructive) { confirmsDelete = true }
                    } label: {
                        Label("笔记选项", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .disabled(saveTask != nil || isLeaving)
                }
            }
        }
        .confirmationDialog("删除笔记？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除笔记", role: .destructive, action: deleteNote)
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("笔记还有未保存的修改", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("放弃未保存的修改并返回", role: .destructive, action: discardAndLeave)
            Button("继续编辑", role: .cancel) {}
        }
        .task { await prepareBody() }
        .task(id: fields.subject) {
            guard fields.subject == "数量关系" else { return }
            let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
                $0.collection == "keyvalue" || ($0.collection == "errors" && $0.subject == "数量关系")
            })
            quantityModules = QuantityQuestionTypeRepository.types(records: (try? modelContext.fetch(descriptor)) ?? [])
        }
        .task(id: fields) {
            guard needsSave, !isLeaving else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard !isLeaving else { return }
            await savePending()
        }
        .onChange(of: fields) { previous, value in
            guard !hasSavedRecord else { return }
            if value.hasContent {
                var draft = value.applying(to: baseline)
                draft.title = value.title
                LibraryDraftStore.save(LibraryDraftSnapshot(draft), kind: .notes, scope: scope)
            } else if previous.hasContent {
                LibraryDraftStore.clear(kind: .notes, scope: scope)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background, !isLeaving else { return }
            isTitleFocused = false
            editorSession.commitCompositionIfNeeded()
            if editorSession.canFinishEditing {
                editorSession.endEditing { html in
                    if let html { fields.content = html }
                    Task { await savePending() }
                }
            } else {
                Task { await savePending() }
            }
        }
    }

    private var saveStatus: String {
        if saveTask != nil { return "保存中…" }
        if saveError != nil { return "保存失败" }
        if needsSave { return "未保存" }
        return hasSavedRecord ? "已保存" : ""
    }

    @ViewBuilder private func classification(fitsSingleRow: Bool) -> some View {
        Menu {
            ForEach(SubjectDefinition.all) { subject in
                Button(subject.name) {
                    guard subject.name != fields.subject else { return }
                    fields.subject = subject.name
                    fields.module = ""
                }
            }
        } label: {
            classificationLabel(
                "科目", value: fields.subject.isEmpty ? "未设置" : fields.subject,
                icon: "books.vertical", fitsSingleRow: fitsSingleRow
            )
        }
        .accessibilityIdentifier("library-note-subject-picker")

        if fields.subject != SubjectDefinition.dataAnalysisSubject {
            Menu {
                Button("不设置模块") { fields.module = "" }
                ForEach(modules, id: \.self) { module in
                    Button(SubjectDefinition.moduleTitle(module, subject: fields.subject)) { fields.module = module }
                }
            } label: {
                classificationLabel(
                    "模块", value: fields.module.isEmpty ? "未设置" : SubjectDefinition.moduleTitle(fields.module, subject: fields.subject),
                    icon: "square.stack.3d.up", fitsSingleRow: fitsSingleRow
                )
            }
            .accessibilityIdentifier("library-note-module-picker")
        }
    }

    private func classificationLabel(_ label: String, value: String, icon: String, fitsSingleRow: Bool) -> some View {
        Label("\(label) \(value)", systemImage: icon)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: fitsSingleRow, vertical: false)
            .frame(minHeight: 44)
    }

    private var modules: [String] {
        if fields.subject == "数量关系" { return quantityModules }
        return SubjectDefinition.all.first { $0.name == fields.subject }?.libraryModules ?? []
    }

    @ViewBuilder private var noteBody: some View {
        if let preparedBody {
            NativeRichTextEditor(
                html: $fields.content,
                minHeight: 360,
                documentStyle: true,
                noteFormatting: true,
                readableNoteSpacing: true,
                usesStabilizedInlineNoteMeasurement: true,
                tableAppearance: .libraryContent,
                preparedInitialHTML: preparedBody.html,
                preparedInitialAttributedText: preparedBody.text,
                editorSession: editorSession,
                editorSessionID: editorSessionID,
                defersPhotoPickerToParent: false
            )
            .accessibilityIdentifier("library-independent-note-body")
        } else if let readableBody {
            Text("旧正文暂以阅读模式显示，原始内容已保留。")
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
            NativeRichTextDisplay(
                html: fields.content,
                preparedSnapshot: readableBody,
                renderVersion: baseline.id,
                tableAppearance: .libraryContent,
                noteFormatting: true
            )
        } else {
            ProgressView("正在打开笔记…")
        }
    }

    private func prepareBody() async {
        guard preparedBody == nil, readableBody == nil else { return }
        let html = fields.content
        if html.isEmpty {
            preparedBody = (html, NSAttributedString(string: ""))
            return
        }
        let parsed = await Task.detached(priority: .userInitiated) {
            if let runs = NativeRichTextFallbackParser.parseForEditing(html) { return (runs, true) }
            return (NativeRichTextFallbackParser.parse(html), false)
        }.value
        guard !Task.isCancelled else { return }
        if parsed.1, let snapshot = NativeRichTextDisplayRenderer.editableNoteSnapshot(
            from: parsed.0, sourceHTML: html, tableAppearance: .libraryContent, readableNoteSpacing: true
        ) {
            preparedBody = (html, snapshot)
            return
        }
        let rendered = NativeRichTextDisplayRenderer.render(html, tableAppearance: .libraryContent, noteFormatting: true)
        if NativeRichTextDisplayRenderer.supportsNativeEditingSnapshot(sourceHTML: html, rendered: rendered) {
            let snapshot = NativeRichTextDisplayRenderer.applyingNoteFormatting(
                to: rendered, sourceHTML: html, readableNoteSpacing: true
            ).attributedText
            preparedBody = (html, snapshot)
        } else {
            readableBody = NativeRichTextDisplayRenderer.renderFallbackPreview(
                parsed.0, sourceHTML: html, tableAppearance: .libraryContent, noteFormatting: true, readableNoteSpacing: true
            )
        }
    }

    private func leave() {
        guard !isLeaving else { return }
        editorSession.commitCompositionIfNeeded()
        guard editorSession.canFinishEditing else {
            saveError = "请先完成正在输入的内容或关闭当前编辑面板。"
            return
        }
        isLeaving = true
        isTitleFocused = false
        editorSession.endEditing { html in
            guard html != nil || preparedBody == nil else {
                isLeaving = false
                saveError = "当前正文还未提交。请完成输入后再返回。"
                return
            }
            if let html { fields.content = html }
            Task { @MainActor in
                await Task.yield()
                let saved = await savePending()
                isLeaving = false
                if saved {
                    dismiss()
                } else {
                    confirmsDiscard = true
                }
            }
        }
    }

    private func discardAndLeave() {
        if !hasSavedRecord { LibraryDraftStore.clear(kind: .notes, scope: scope) }
        dismiss()
    }

    private func storedNote() throws -> StoredRecord? {
        let compoundID = "notes:\(baseline.id)"
        var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.compoundID == compoundID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    @discardableResult
    private func savePending() async -> Bool {
        while let saveTask {
            guard await saveTask.value else { return false }
        }
        guard !Task.isCancelled else { return false }
        guard needsSave else { return true }
        let snapshot = fields
        let wasNew = !hasSavedRecord
        let task = Task { @MainActor in
            defer { saveTask = nil }
            saveError = nil
            do {
                let stored = try storedNote()
                guard (stored != nil) == !wasNew else { throw LibraryRecordSaveError.recordChanged(baseline.id) }
                let draft = snapshot.applying(to: baseline)
                try await LibraryRecordRepository.save(
                    kind: .notes, draft: draft, records: stored.map { [$0] } ?? [], context: modelContext
                )
                guard let saved = try storedNote() else { throw LibraryRecordSaveError.recordChanged(baseline.id) }
                baseline = LibraryRecordDraft(kind: .notes, scope: scope, record: saved)
                savedFields = snapshot
                if wasNew { LibraryDraftStore.clear(kind: .notes, scope: scope) }
                return true
            } catch {
                saveError = error.localizedDescription
                return false
            }
        }
        saveTask = task
        return await task.value
    }

    private func deleteNote() {
        guard saveTask == nil else { return }
        do {
            guard let record = try storedNote(), record.payload == baseline.originalPayload else {
                throw LibraryRecordSaveError.recordChanged(baseline.id)
            }
            let errors = try modelContext.fetch(FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.collection == "errors" }))
            try LibraryRecordRepository.remove(kind: .notes, id: record.recordID, records: errors + [record], context: modelContext)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
