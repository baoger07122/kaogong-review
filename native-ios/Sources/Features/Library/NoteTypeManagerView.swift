import SwiftData
import SwiftUI

private struct NoteTypeEditorState: Identifiable {
    let id = UUID()
    let original: NoteTypeDefinition?
}

struct NoteTypeManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: NoteTypeRepository.catalogPredicate) private var records: [StoredRecord]
    @State private var subject = SubjectDefinition.all[0]
    @State private var module = SubjectDefinition.all[0].modules[0]
    @State private var editor: NoteTypeEditorState?
    @State private var draftName = ""
    @State private var draftColor = NoteTypeRepository.colors[0]
    @State private var deleting: NoteTypeDefinition?
    @State private var operationError: String?

    private var types: [NoteTypeDefinition] {
        NoteTypeRepository.types(subject: noteScope.subject, module: noteScope.module, records: records, includeDisabled: true)
    }
    private var noteScope: NoteTypeScope { NoteTypeScope(subject: subject.name, module: module) }
    private var hasModules: Bool { !subject.libraryModules.isEmpty }
    private var moduleTitle: String {
        if !hasModules { return "全部" }
        return module.isEmpty ? "无模块" : SubjectDefinition.moduleTitle(module, subject: subject.name)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("笔记类型按科目和模块管理。删除类型后，原笔记仍显示在“全部”中。")
                    .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                contextSelectors
                HStack {
                    Text("\(subject.name) · \(moduleTitle)").font(AppTheme.sectionTitleFont)
                    Spacer()
                    Button { beginEdit(nil) } label: { Label("新增", systemImage: "plus") }
                        .font(AppTheme.inputFont.weight(.semibold))
                }
                typeList
            }
            .padding(20)
        }
        .background(Color.white)
        .navigationTitle("笔记类型")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if editor != nil { editorDialog }
            if let deleting {
                NativeDeleteDialog(
                    title: "删除笔记类型",
                    message: "确定删除“\(deleting.name)”？所属笔记不会删除，将统一显示在“全部”中。",
                    onDelete: { remove(deleting) },
                    onCancel: { self.deleting = nil }
                )
            }
        }
        .alert("无法更新笔记类型", isPresented: Binding(
            get: { operationError != nil },
            set: { if !$0 { operationError = nil } }
        )) {
            Button("好", role: .cancel) { operationError = nil }
        } message: {
            Text(operationError ?? "")
        }
    }

    private var contextSelectors: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(SubjectDefinition.all) { value in
                    Button(value.name) { subject = value; module = value.libraryModules.first ?? "" }
                }
            } label: { selector(title: "科目", value: subject.name) }
            if hasModules {
                Menu {
                    Button("无模块") { module = "" }
                    ForEach(subject.libraryModules, id: \.self) { value in
                        Button(SubjectDefinition.moduleTitle(value, subject: subject.name)) { module = value }
                    }
                } label: { selector(title: "模块", value: moduleTitle) }
            }
        }
    }

    private var typeList: some View {
        VStack(spacing: 0) {
            ForEach(Array(types.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 10) {
                    Circle().fill(Color(homeHex: item.color)).frame(width: 10, height: 10)
                    Text(item.name).font(AppTheme.bodyFont).foregroundStyle(item.enabled ? .primary : .secondary)
                    if !item.enabled { Text("已停用").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary) }
                    Spacer()
                    Button { move(item, -1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0)
                    Button { move(item, 1) } label: { Image(systemName: "chevron.down") }.disabled(index == types.count - 1)
                    Button { toggle(item) } label: { Image(systemName: item.enabled ? "pause.circle" : "play.circle") }
                    Button { beginEdit(item) } label: { Image(systemName: "pencil") }
                    Button { deleting = item } label: { Image(systemName: "trash").foregroundStyle(AppTheme.danger) }
                }
                .font(.system(size: 12, weight: .medium))
                .frame(minHeight: 46)
                if index < types.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 14)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    private var editorDialog: some View {
        NativeEditorDialog(
            title: editor?.original == nil ? "新增笔记类型" : "修改笔记类型",
            canSave: !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: { editor = nil }, onSave: saveEditor
        ) {
            TextField("类型名称", text: $draftName).textFieldStyle(NativeTextFieldStyle())
            HStack(spacing: 12) {
                ForEach(NoteTypeRepository.colors, id: \.self) { color in
                    Button { draftColor = color } label: {
                        Circle().fill(Color(homeHex: color)).frame(width: 28, height: 28)
                            .overlay(Circle().stroke(draftColor == color ? Color.primary : .clear, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
            Text("保存范围：\(subject.name) → \(moduleTitle)")
                .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
        }
    }

    private func selector(title: String, value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                Text(value).font(AppTheme.inputFont).foregroundStyle(.primary)
            }
            Spacer(); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
    }

    private func beginEdit(_ item: NoteTypeDefinition?) {
        draftName = item?.name ?? ""
        draftColor = item?.color ?? NoteTypeRepository.colors[0]
        editor = NoteTypeEditorState(original: item)
    }

    private func saveEditor() {
        guard let editor else { return }
        if perform({
            if let original = editor.original {
                try NoteTypeRepository.rename(original.name, to: draftName, color: draftColor, scope: noteScope, context: modelContext)
            } else {
                try NoteTypeRepository.add(draftName, color: draftColor, scope: noteScope, context: modelContext)
            }
        }) { self.editor = nil }
    }

    private func move(_ item: NoteTypeDefinition, _ offset: Int) {
        perform { try NoteTypeRepository.move(item.name, offset: offset, scope: noteScope, context: modelContext) }
    }
    private func toggle(_ item: NoteTypeDefinition) {
        perform { try NoteTypeRepository.setEnabled(item.name, enabled: !item.enabled, scope: noteScope, context: modelContext) }
    }
    private func remove(_ item: NoteTypeDefinition) {
        if perform({ try NoteTypeRepository.delete(item.name, scope: noteScope, context: modelContext) }) {
            deleting = nil
        }
    }

    @discardableResult
    private func perform(_ action: () throws -> Void) -> Bool {
        do {
            try action()
            return true
        } catch {
            operationError = error.localizedDescription
            return false
        }
    }
}
