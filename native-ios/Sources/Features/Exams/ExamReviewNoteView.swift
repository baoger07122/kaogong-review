import SwiftData
import SwiftUI
import UIKit

@MainActor
final class ExamReviewNoteDrafts {
    struct Draft: Equatable {
        let original: ExamReviewNote
        var note: ExamReviewNote
    }

    var drafts: [String: Draft] = [:]
}

private let examReviewNextActionTitle = "整改重点"

struct ExamReviewNoteContent: View {
    enum Placement: Equatable { case listCard, detail }

    let note: ExamReviewNote
    var placement: Placement = .detail
    @State private var prepared: (html: String, body: NativeRichTextNoteBody?)?

    private let listBodySize: CGFloat = 14

    var body: some View {
        let isListCard = placement == .listCard
        let hasBody = note.hasBody
        let showsAction = note.actionPreview != nil
        let current = prepared.flatMap { $0.html == note.html ? $0 : nil }
        let showsBody = hasBody && (current == nil || current?.body != nil)

        VStack(alignment: .leading, spacing: isListCard ? 9 : 12) {
            if !isListCard || !hasBody || current != nil {
                if isListCard, showsBody || showsAction { Divider().padding(.top, 9) }
                if showsBody {
                    VStack(alignment: .leading, spacing: 6) {
                        if !isListCard { sectionLabel("本套表现") }
                        if let body = current?.body {
                            noteBody(body, isListCard: isListCard)
                        } else {
                            ProgressView("正在读取备注…").font(AppTheme.auxiliaryFont)
                        }
                    }
                }
                if showsAction {
                    if showsBody && !isListCard { Divider() }
                    VStack(alignment: .leading, spacing: isListCard ? 4 : 6) {
                        sectionLabel(examReviewNextActionTitle)
                        if isListCard {
                            noteText(note.nextAction, fontSize: listBodySize)
                        } else {
                            noteText(note.nextAction, fontSize: 15)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("exam-review-note-full-next-action")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: note.html) {
            let html = note.html
            guard hasBody, prepared?.html != html else { return }
            let priority: TaskPriority = isListCard ? .utility : .userInitiated
            let worker = Task.detached(priority: priority) { () -> (runs: [NativeRichTextFallbackRun], editable: Bool) in
                guard !Task.isCancelled else { return ([], false) }
                if let runs = NativeRichTextFallbackParser.parseForEditing(html) { return (runs, true) }
                return (NativeRichTextFallbackParser.parse(html), false)
            }
            let parsed = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            let render: NativeRichTextDisplayRenderResult
            if parsed.editable, let attributed = NativeRichTextDisplayRenderer.editableNoteSnapshot(
                from: parsed.runs, sourceHTML: html, tableAppearance: .libraryContent
            ) {
                render = NativeRichTextDisplayRenderResult(attributedText: attributed, usedSafeFallback: false)
            } else {
                render = NativeRichTextDisplayRenderer.renderFallbackPreview(
                    parsed.runs, sourceHTML: html, tableAppearance: .libraryContent, noteFormatting: true
                )
            }
            let body = NativeRichTextDisplayRenderer.compactNoteBody(from: render, fontSize: isListCard ? listBodySize : 15)
            prepared = (html, body)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: placement == .listCard ? 12 : 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func noteText(_ text: String, fontSize: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: fontSize))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func noteBody(_ body: NativeRichTextNoteBody, isListCard: Bool) -> some View {
        switch body {
        case .plain(let text):
            if isListCard {
                noteText(text, fontSize: listBodySize)
            } else {
                noteText(text, fontSize: 15)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("exam-review-note-full-body")
            }
        case .formatted(let render):
            NativeRichTextDisplay(
                html: note.html, preparedSnapshot: render,
                renderVersion: isListCard ? "exam-review-card" : "exam-review",
                tableAppearance: .libraryContent,
                accessibilityIdentifier: isListCard ? nil : "exam-review-note-full-body",
                noteFormatting: true, requiresPreparedSnapshot: true
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: !isListCard)
        }
    }
}

@MainActor
struct ExamReviewNoteBodyEditor: View {
    @Binding var html: String
    let minHeight: CGFloat
    let documentID: String
    let sessionID: UUID
    let session: NativeRichTextEditorSession

    private enum PreparedContent {
        case editable(String, NSAttributedString)
        case readable(String, NativeRichTextDisplayRenderResult)
    }

    private let contentPadding: CGFloat = 8
    @State private var preparedBody: PreparedContent?

    var body: some View {
        Group {
            switch preparedBody {
            case .editable(let originalHTML, let text):
                NativeRichTextEditor(
                    html: $html,
                    minHeight: minHeight - 2 * contentPadding,
                    documentStyle: true,
                    tableAppearance: .libraryContent,
                    preparedInitialHTML: originalHTML,
                    preparedInitialAttributedText: text,
                    editorSession: session,
                    editorDocumentID: documentID,
                    editorSessionID: sessionID,
                    defersPhotoPickerToParent: false
                )
                .accessibilityIdentifier("exam-review-note-body")
            case .readable(let originalHTML, let render):
                VStack(alignment: .leading, spacing: 6) {
                    Text("这条旧备注的格式暂时无法编辑，已保留原文。")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                    NativeRichTextDisplay(
                        html: originalHTML, preparedSnapshot: render, renderVersion: "exam-review-edit-preview",
                        tableAppearance: .libraryContent, noteFormatting: true, requiresPreparedSnapshot: true
                    )
                }
            case nil:
                ProgressView("正在读取备注…").font(AppTheme.auxiliaryFont)
            }
        }
        .padding(contentPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: AppTheme.controlRadius).stroke(Color.primary.opacity(0.07), lineWidth: 0.7))
        .task { await prepareBody() }
    }

    private func prepareBody() async {
        guard preparedBody == nil else { return }
        let sourceHTML = html
        if sourceHTML.isEmpty {
            preparedBody = .editable(sourceHTML, NSAttributedString(string: ""))
            return
        }
        let worker = Task.detached(priority: .userInitiated) {
            if let runs = NativeRichTextFallbackParser.parseForEditing(sourceHTML) { return (runs, true) }
            return (NativeRichTextFallbackParser.parse(sourceHTML), false)
        }
        let (runs, supportsEditing) = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        if supportsEditing, let text = NativeRichTextDisplayRenderer.editableNoteSnapshot(
            from: runs, sourceHTML: sourceHTML, tableAppearance: .libraryContent
        ) {
            preparedBody = .editable(sourceHTML, NativeRichTextDisplayRenderer.compactNoteParagraphs(in: text))
            return
        }
        let render = NativeRichTextDisplayRenderer.render(sourceHTML, tableAppearance: .libraryContent)
        let compact = NativeRichTextDisplayRenderer.compactNoteParagraphs(in: render.attributedText)
        if NativeRichTextDisplayRenderer.supportsNativeEditingSnapshot(sourceHTML: sourceHTML, rendered: render) {
            preparedBody = .editable(sourceHTML, compact)
        } else {
            preparedBody = .readable(sourceHTML, NativeRichTextDisplayRenderResult(
                attributedText: compact, usedSafeFallback: render.usedSafeFallback
            ))
        }
    }
}

struct ExamReviewNoteListContent: View {
    let record: StoredRecord
    @State private var loaded: (payload: Data, note: ExamReviewNote)?

    var body: some View {
        let payload = record.payload
        VStack(spacing: 0) {
            if let loaded, loaded.payload == payload, loaded.note.hasContent {
                ExamReviewNoteContent(note: loaded.note, placement: .listCard)
            }
        }
        .task(id: payload) {
            guard loaded?.payload != payload else { return }
            guard let note = await ExamReviewNote.read(from: payload, priority: .utility),
                  !Task.isCancelled, record.payload == payload else { return }
            loaded = (payload, note)
        }
    }
}

struct ExamDetailActionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

@MainActor
struct ExamReviewNoteCard: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var session = NativeRichTextEditorSession()
    @State private var sessionID = UUID()
    @State private var edit: ExamReviewNoteDrafts.Draft?
    @State private var errorMessage: String?
    @State private var saved = false
    @State private var isSaving = false
    @State private var loaded: (payload: Data, note: ExamReviewNote)?
    @State private var didFailReading = false
    let record: StoredRecord
    let padding: CGFloat
    let drafts: ExamReviewNoteDrafts

    init(record: StoredRecord, padding: CGFloat, drafts: ExamReviewNoteDrafts) {
        self.record = record
        self.padding = padding
        self.drafts = drafts
        _edit = State(initialValue: drafts.drafts[record.recordID])
    }

    var body: some View {
        let payload = record.payload
        let note = loaded?.note
        let showsEmptyNote = edit == nil && note?.hasContent == false
        VStack(alignment: .leading, spacing: 8) {
            if showsEmptyNote {
                emptyNoteHeader
            } else {
                HStack {
                    noteTitle
                    Spacer()
                    if edit == nil, note != nil, !didFailReading { editNoteButton("编辑备注") }
                }
                if let edit {
                    noteForm(edit.note)
                        .disabled(isSaving)
                } else if let note {
                    ExamReviewNoteContent(note: note)
                } else if !didFailReading {
                    ProgressView("正在读取备注…").font(AppTheme.auxiliaryFont)
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.warning)
            } else if didFailReading {
                Text("备注暂时无法读取。").font(.system(size: 12)).foregroundStyle(AppTheme.warning)
            } else if saved {
                Text("备注已保存")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, padding)
        .padding(.vertical, showsEmptyNote ? 11 : padding)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
        .task(id: payload) {
            guard loaded?.payload != payload else { return }
            didFailReading = false
            let note = await ExamReviewNote.read(from: payload)
            guard !Task.isCancelled, record.payload == payload else { return }
            if let note { loaded = (payload, note) }
            else { didFailReading = true }
        }
        .onChange(of: edit) { _, draft in drafts.drafts[record.recordID] = draft }
        .onDisappear {
            if edit != nil, !isSaving, let snapshot = session.captureSnapshot(), snapshot.userEditRevision > 0 {
                edit?.note.html = snapshot.html
            }
            drafts.drafts[record.recordID] = edit
        }
    }

    private var noteTitle: some View {
        Text("复盘备注")
            .font(AppTheme.sectionTitleFont)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyNoteHeader: some View {
        let label = VStack(alignment: .leading, spacing: 5) {
            noteTitle
            Text("还没有复盘备注")
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                label
                Spacer(minLength: 0)
                editNoteButton("写备注")
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                editNoteButton("写备注")
            }
        }
    }

    private func editNoteButton(_ title: String) -> some View {
        Button(action: beginEditing) {
            ExamDetailActionLabel(title: title)
        }
        .buttonStyle(.plain)
        .disabled(didFailReading || loaded?.payload != record.payload)
        .accessibilityIdentifier("exam-review-note-edit")
    }

    private func noteForm(_ startingNote: ExamReviewNote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            fieldLabel("本套表现")
            ExamReviewNoteBodyEditor(
                html: Binding(
                    get: { edit?.note.html ?? startingNote.html },
                    set: { edit?.note.html = $0 }
                ),
                minHeight: 84,
                documentID: "exam-review:\(record.recordID)",
                sessionID: sessionID,
                session: session
            )

            fieldLabel(examReviewNextActionTitle)
            TextField(
                "记录需要整改的事项",
                text: Binding(
                    get: { edit?.note.nextAction ?? startingNote.nextAction },
                    set: { edit?.note.nextAction = $0 }
                ),
                axis: .vertical
            )
            .font(.system(size: 15))
            .lineLimit(2...)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .background(AppTheme.groupedBackground, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("exam-review-note-next-action")

            HStack {
                Spacer()
                Button("取消", action: cancelEditing)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                Button(action: save) {
                    Text(isSaving ? "保存中…" : "保存备注")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .foregroundStyle(.white)
                        .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("exam-review-note-save")
            }
            .font(.system(size: 13, weight: .semibold))
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
    }

    private func beginEditing() {
        guard let loaded, loaded.payload == record.payload else { return }
        sessionID = UUID()
        edit = .init(original: loaded.note, note: loaded.note)
        saved = false
        errorMessage = nil
    }

    private func cancelEditing() {
        edit = nil
        drafts.drafts[record.recordID] = nil
        errorMessage = nil
    }

    private func save() {
        guard let edit, !isSaving else { return }
        session.commitCompositionIfNeeded()
        guard session.canFinishEditing else {
            errorMessage = "请完成当前输入或附件操作后再保存。"
            return
        }
        isSaving = true
        errorMessage = nil
        Task { @MainActor in
            await Task.yield()
            await saveDraft(edit)
            isSaving = false
        }
    }

    private func saveDraft(_ startingDraft: ExamReviewNoteDrafts.Draft) async {
        var draft = startingDraft
        if let snapshot = session.captureSnapshot(), snapshot.userEditRevision > 0 {
            draft.note.html = snapshot.html
        }
        draft.note.nextAction = draft.note.nextAction.trimmingCharacters(in: .whitespacesAndNewlines)
        edit = draft
        drafts.drafts[record.recordID] = draft
        do {
            let payload = try await ExamRepository.saveReviewNote(
                draft.note, replacing: draft.original, in: record, context: modelContext
            )
            if record.payload == payload { loaded = (payload, draft.note) }
            edit = nil
            drafts.drafts[record.recordID] = nil
            errorMessage = nil
            saved = true
        } catch {
            errorMessage = "保存失败。\(error.localizedDescription)"
        }
    }
}
