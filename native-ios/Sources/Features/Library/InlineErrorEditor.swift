import SwiftData
import SwiftUI
import UIKit

struct InlineErrorEditor: View {
    @Environment(\.modelContext) private var modelContext
    let record: StoredRecord
    let scope: LibraryScope
    let records: [StoredRecord]
    let onClose: () -> Void
    let onFullEdit: () -> Void
    @State private var draft: LibraryRecordDraft
    @State private var editBaseline: LibraryRecordDraft
    @State private var saveMessage = ""
    @State private var isSaving = false

    init(
        record: StoredRecord,
        scope: LibraryScope,
        records: [StoredRecord],
        onClose: @escaping () -> Void,
        onFullEdit: @escaping () -> Void
    ) {
        self.record = record
        self.scope = scope
        self.records = records
        self.onClose = onClose
        self.onFullEdit = onFullEdit
        let subject = record.subject ?? record.indexObject?["subject"] as? String ?? scope.subject ?? "言语理解"
        let module = record.module ?? record.indexObject?["module"] as? String ?? scope.module ?? ""
        var knownNames = Set(TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: records))
        if let typeSubject = LibraryErrorTypeSubject(rawValue: subject) {
            for type in LibraryErrorTypeRepository.types(for: typeSubject, records: records)
                .filter({ $0.isAvailable(in: module) }) {
                knownNames.formUnion(VerbalReasoningKnowledgePointRepository.tags(
                    module: module, typeID: type.id, records: records, subject: subject
                ))
            }
        }
        let initialDraft = LibraryRecordDraft(
            kind: .errors,
            scope: scope,
            record: record,
            knownKnowledgePointNames: knownNames
        )
        _draft = State(initialValue: initialDraft)
        _editBaseline = State(initialValue: initialDraft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("就地编辑错题", systemImage: "pencil.line")
                    .font(AppTheme.cardTitleFont)
                Spacer()
                Button("完整编辑", action: onFullEdit)
                    .font(AppTheme.auxiliaryFont.weight(.semibold))
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28).background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            TextEditor(text: $draft.title)
                .modifier(NativeDirectionalTextFieldNavigation())
                .font(AppTheme.inputFont)
                .frame(minHeight: 76)
                .padding(7)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))

            HStack(spacing: 8) {
                TextField("正确答案", text: $draft.correctOption).textFieldStyle(NativeTextFieldStyle())
                TextField("我的答案", text: $draft.userOption).textFieldStyle(NativeTextFieldStyle())
                Picker("状态", selection: $draft.status) {
                    Text("未掌握").tag("未掌握")
                    Text("已掌握").tag("已掌握")
                }
                .labelsHidden()
                .frame(maxWidth: 110)
            }

            LibraryMultilinePlainTextInput(label: ManagedTagKind.errorCause.displayTitle, text: $draft.errorCause)
            NativeRichTextEditor(html: $draft.content, minHeight: 92, mode: .compact)

            HStack {
                if !saveMessage.isEmpty {
                    Text(saveMessage).font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.success)
                }
                Spacer()
                Button(isSaving ? "保存中…" : "保存修改", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.22), lineWidth: 1)
        }
    }

    private func save() {
        guard !isSaving else { return }
        let saveDraft = draft
        guard !saveDraft.hasSameEditableValues(as: editBaseline) else {
            saveMessage = "已保存"
            return
        }
        isSaving = true
        Task { @MainActor in
            do {
                try await LibraryRecordRepository.save(
                    kind: .errors,
                    draft: saveDraft,
                    records: records,
                    context: modelContext
                )
                saveMessage = "已保存"
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } catch {
                saveMessage = "保存失败：\(error.localizedDescription)"
            }
            isSaving = false
        }
    }
}
