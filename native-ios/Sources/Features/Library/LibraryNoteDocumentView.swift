import SwiftData
import SwiftUI

@MainActor
struct LibraryNoteDocumentView: View {
    private struct BodyRequest: Equatable {
        let pageID: UUID?
        let isEditing: Bool
    }

    private struct Fields: Equatable {
        var title: String
        var content: String
        var pages: LibraryNotePages
        var subject: String
        var module: String
        var type: String

        init(_ draft: LibraryRecordDraft) {
            title = draft.title
            content = draft.content
            pages = draft.notePages
            subject = draft.subject
            module = draft.module
            type = draft.type
        }

        func content(for pageID: UUID?) -> String {
            guard let pageID else { return content }
            return pages.additional.first { $0.id == pageID }?.content ?? ""
        }

        mutating func setContent(_ html: String, for pageID: UUID?) {
            if let pageID {
                guard let index = pages.additional.firstIndex(where: { $0.id == pageID }) else { return }
                pages.additional[index].content = html
            } else {
                content = html
            }
        }

        var hasContent: Bool {
            if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || pages != LibraryNotePages() { return true }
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
            draft.notePages = pages
            draft.subject = subject
            draft.module = module
            draft.type = type
            return draft
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: NoteTypeRepository.catalogPredicate) private var noteTypeCatalog: [StoredRecord]
    @FocusState private var isTitleFocused: Bool
    @StateObject private var editorSession = NativeRichTextEditorSession()
    @State private var editorSessionID = UUID()
    @State private var tablePresentationRevision: UInt64 = 0
    @State private var documentMaximumWidth: CGFloat = 860
    @State private var baseline: LibraryRecordDraft
    @State private var fields: Fields
    @State private var savedFields: Fields
    @State private var isEditing: Bool
    @State private var restoredDraft: Bool
    @State private var preparedBody: (html: String, text: NSAttributedString)?
    @State private var readableBody: NativeRichTextDisplayRenderResult?
    @State private var showsReadOnlyFallback = false
    @State private var activePageID: UUID?
    @State private var documentEditingTools: AnyView?
    @State private var pageToRename: UUID?
    @State private var pageNameDraft = ""
    @State private var showsPageRename = false
    @State private var showsPageOrder = false
    @State private var quantityModules: [String] = []
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var isResolvingInput = false
    @State private var confirmsDelete = false
    @State private var confirmsDiscard = false
    private let scope: LibraryScope

    init(scope: LibraryScope, record: StoredRecord? = nil, preferredType: String = "") {
        self.scope = scope
        var draft = LibraryRecordDraft(kind: .notes, scope: scope, record: record)
        if record == nil {
            draft.id = "note_\(UUID().uuidString.lowercased())"
            draft.type = preferredType
        }
        _baseline = State(initialValue: draft)
        _savedFields = State(initialValue: Fields(draft))
        _isEditing = State(initialValue: record == nil)
        let previous = record == nil ? LibraryDraftStore.load(kind: .notes, scope: scope) : nil
        _restoredDraft = State(initialValue: previous != nil)
        previous?.applying(to: &draft)
        _fields = State(initialValue: Fields(draft))
        _activePageID = State(initialValue: draft.notePages.orderedPageIDs.first ?? nil)
    }

    private var hasSavedRecord: Bool { baseline.originalPayload != nil }
    private var isBusy: Bool { isResolvingInput || isSaving }
    private var needsSave: Bool {
        fields != savedFields && (hasSavedRecord || fields.hasContent)
    }

    var body: some View {
        documentPresentation
            .confirmationDialog("删除笔记？", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("删除笔记", role: .destructive, action: deleteNote)
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("笔记还有未保存的修改", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("放弃未保存的修改并返回", role: .destructive, action: discardAndLeave)
                Button("继续编辑", role: .cancel) {}
            }
            .alert("重命名页面", isPresented: $showsPageRename) {
                TextField("页面名称", text: $pageNameDraft)
                Button("取消", role: .cancel) {}
                Button("确定", action: applyPageName)
                    .disabled(pageNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .sheet(isPresented: $showsPageOrder) {
                LibraryNotePageOrderSheet(pages: fields.pages, onApply: applyPageOrder)
            }
            .task(id: BodyRequest(pageID: activePageID, isEditing: isEditing)) { await prepareBody() }
            .onAppear { tablePresentationRevision &+= 1 }
            .onDisappear { documentEditingTools = nil }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { tablePresentationRevision &+= 1 }
            }
            .task(id: fields.subject) { await loadQuantityModules(for: fields.subject) }
    }

    private var documentPresentation: some View {
        VStack(spacing: 0) {
            documentScrollContent
                .frame(maxHeight: .infinity)
            if isEditing || !fields.pages.additional.isEmpty {
                documentBottomBar
            }
        }
            .background { documentGeometryReader }
            .background(Color.white.ignoresSafeArea())
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .environment(\.colorScheme, .light)
            .toolbarColorScheme(.light, for: .navigationBar)
            .navigationTitle(subjectTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .interactiveDismissDisabled(needsSave || isBusy)
            .toolbar { documentToolbar }
    }

    private var documentScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                documentHeader
                if let saveError {
                    Text(saveError)
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(AppTheme.warning)
                }
                noteBody
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .frame(maxWidth: documentMaximumWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .disabled(isBusy)
        }
        .id(activePageID)
    }

    private var documentGeometryReader: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { geometry in
                let size = geometry.size
                guard size.width >= 960, size.width > size.height else { return 860 }
                // Match the measured wide-layout content ratio, then add the horizontal document padding.
                return size.width * (1944.0 / 2360.0) + 40
            } action: { width in
                documentMaximumWidth = width
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    @ToolbarContentBuilder
    private var documentToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if isEditing {
                subjectPicker
            } else {
                Text(subjectTitle).font(.headline).lineLimit(1)
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            Button(action: leave) { Label("返回", systemImage: "chevron.left").labelStyle(.iconOnly) }
                .disabled(isBusy)
                .accessibilityIdentifier("library-note-document-back")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if isEditing {
                Button("完成", action: finishEditing)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .disabled(isBusy || (preparedBody == nil && readableBody == nil)
                        || editorSession.isMediaOperationInProgress || editorSession.isAuxiliaryPanelPresented)
                    .accessibilityIdentifier("library-note-document-done")
            } else if hasSavedRecord {
                Menu {
                    Button("编辑笔记", systemImage: "pencil", action: beginEditing)
                        .accessibilityIdentifier("library-note-document-edit")
                    Button(role: .destructive) { confirmsDelete = true } label: {
                        Label("删除笔记", systemImage: "trash")
                    }
                } label: {
                    Label("笔记选项", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(isBusy)
                .accessibilityIdentifier("library-note-document-menu")
            }
        }
    }

    private func loadQuantityModules(for subject: String) async {
        guard subject == "数量关系" else { return }
        let descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == "keyvalue" || ($0.collection == "errors" && $0.subject == "数量关系")
        })
        quantityModules = QuantityQuestionTypeRepository.types(records: (try? modelContext.fetch(descriptor)) ?? [])
    }

    private var documentBottomBar: some View {
        VStack(spacing: 0) {
            if isEditing, let documentEditingTools {
                documentEditingTools
                    .frame(height: 54)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            Divider()
            pageBar
        }
        .background(Color.white.ignoresSafeArea(.container, edges: .bottom))
        .disabled(isBusy)
    }

    private var pageBar: some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(fields.pages.orderedPageIDs, id: \.self) { pageID in
                            pageTab(fields.pages.title(for: pageID), pageID: pageID)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: activePageID) { _, pageID in
                    scroll.scrollTo(pageID, anchor: .center)
                }
                .onChange(of: fields.pages.orderedPageIDs) { _, _ in
                    scroll.scrollTo(activePageID, anchor: .center)
                }
                .onGeometryChange(for: Int.self) { geometry in
                    Int(geometry.size.width.rounded())
                } action: { _ in
                    scroll.scrollTo(activePageID, anchor: .center)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            if isEditing {
                Divider().frame(height: 24).padding(.leading, 4)
                Button(action: addPage) {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新增页面")
                .accessibilityIdentifier("library-note-add-page")
            }
        }
        .padding(.leading, 12)
        .frame(height: 44)
        .frame(maxWidth: documentMaximumWidth)
        .frame(maxWidth: .infinity)
    }

    private func pageTab(_ title: String, pageID: UUID?) -> some View {
        let selected = pageID == activePageID
        return Button {
            selectPage(pageID)
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: 160)
                .foregroundStyle(selected ? AppTheme.accent : Color.secondary)
                .padding(.horizontal, 12)
                .frame(height: 29)
                .background(selected ? AppTheme.accent.opacity(0.10) : Color.clear, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(pageID)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if isEditing {
                Button("重命名", systemImage: "pencil") { renamePage(pageID, title: title) }
            }
            if !fields.pages.additional.isEmpty {
                Button("调整页面顺序", systemImage: "arrow.up.arrow.down", action: openPageOrder)
            }
        }
    }

    private func openPageOrder() {
        guard !isBusy, !fields.pages.additional.isEmpty else { return }
        if isEditing {
            resolveEditorContents { showsPageOrder = true }
        } else {
            showsPageOrder = true
        }
    }

    private func applyPageOrder(_ orderedPageIDs: [UUID?]) {
        guard orderedPageIDs != fields.pages.orderedPageIDs else { return }
        if !isEditing { beginEditing() }
        fields.pages.setOrder(orderedPageIDs)
    }

    private func selectPage(_ pageID: UUID?) {
        guard !isBusy, pageID != activePageID else { return }
        if isEditing { resolveEditorContents { displayPage(pageID) } }
        else { displayPage(pageID) }
    }

    private func addPage() {
        resolveEditorContents {
            let newID = fields.pages.appendBlank()
            displayPage(newID)
        }
    }

    private func displayPage(_ pageID: UUID?) {
        saveError = nil
        documentEditingTools = nil
        preparedBody = nil
        readableBody = nil
        showsReadOnlyFallback = false
        editorSessionID = UUID()
        activePageID = pageID
    }

    private func renamePage(_ pageID: UUID?, title: String) {
        resolveEditorContents {
            pageToRename = pageID
            pageNameDraft = title
            showsPageRename = true
        }
    }

    private func applyPageName() {
        let name = pageNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEditing, !name.isEmpty else { return }
        if let pageToRename {
            guard let index = fields.pages.additional.firstIndex(where: { $0.id == pageToRename }) else { return }
            fields.pages.additional[index].title = name
        } else {
            fields.pages.firstTitle = name
        }
    }

    private var documentHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                documentTitle
                if !fields.subject.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { classification(compactModule: false, compactType: false) }
                            .fixedSize(horizontal: true, vertical: false)
                        HStack(spacing: 2) { classification(compactModule: false, compactType: true) }
                            .fixedSize(horizontal: true, vertical: false)
                        HStack(spacing: 2) { classification(compactModule: true, compactType: true) }
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            if let status = saveStatus {
                Text(status.title)
                    .font(.system(size: 11))
                    .foregroundStyle(status.color)
                    .accessibilityIdentifier("library-note-document-save-status")
            }
        }
    }

    @ViewBuilder private var documentTitle: some View {
        Group {
            if isEditing {
                TextField("笔记标题", text: $fields.title, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .focused($isTitleFocused)
                    .accessibilityIdentifier("library-note-document-title")
            } else {
                Text(fields.title.isEmpty ? "未命名笔记" : fields.title)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("library-note-document-rendered-title")
            }
        }
        .font(.system(size: 23, weight: .semibold))
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
    }

    private var saveStatus: (title: String, color: Color)? {
        if !isEditing { return hasSavedRecord ? ("已保存", AppTheme.success) : nil }
        if isSaving { return ("保存中…", .secondary) }
        if editorSession.isMediaOperationInProgress { return ("正在导入图片…", .secondary) }
        if saveError != nil { return ("保存失败", AppTheme.danger) }
        if needsSave { return ("未保存", AppTheme.warning) }
        return hasSavedRecord ? ("已保存", AppTheme.success) : nil
    }

    private var subjectTitle: String { fields.subject.isEmpty ? "选择科目" : fields.subject }

    private var subjectPicker: some View {
        Menu {
            ForEach(SubjectDefinition.all) { subject in
                Button(subject.name) {
                    guard subject.name != fields.subject else { return }
                    changeClassification(subject: subject.name, module: "")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(subjectTitle)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .disabled(isBusy)
        .accessibilityLabel("科目，\(subjectTitle)")
        .accessibilityIdentifier("library-note-subject-picker")
    }

    @ViewBuilder private func classification(compactModule: Bool, compactType: Bool) -> some View {
        if fields.subject != SubjectDefinition.dataAnalysisSubject {
            let moduleTitle = fields.module.isEmpty ? "未设置" : SubjectDefinition.moduleTitle(fields.module, subject: fields.subject)
            classificationItem("模块", value: moduleTitle, icon: "square.stack", compact: compactModule) {
                Button("不设置模块") { changeClassification(subject: fields.subject, module: "") }
                ForEach(modules, id: \.self) { module in
                    Button(SubjectDefinition.moduleTitle(module, subject: fields.subject)) {
                        changeClassification(subject: fields.subject, module: module)
                    }
                }
            }
            .accessibilityLabel("模块，\(moduleTitle)")
        }

        let typeTitle = fields.type.isEmpty ? "未设置" : fields.type
        classificationItem("类型", value: typeTitle, icon: "list.bullet.rectangle", compact: compactType) {
            Button("不设置类型") { fields.type = "" }
            ForEach(noteTypes) { type in
                Button(type.name) { fields.type = type.name }
            }
        }
        .accessibilityLabel("类型，\(typeTitle)")
    }

    @ViewBuilder private func classificationItem<Actions: View>(
        _ label: String, value: String, icon: String, compact: Bool, @ViewBuilder actions: () -> Actions
    ) -> some View {
        if isEditing {
            Menu(content: actions) {
                classificationLabel(label, value: value, icon: icon, compact: compact)
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier(label == "模块" ? "library-note-module-picker" : "library-note-type-picker")
        } else {
            classificationLabel(label, value: value, icon: icon, compact: compact)
        }
    }

    private var noteTypes: [NoteTypeDefinition] {
        NoteTypeRepository.types(subject: fields.subject, module: fields.module, records: noteTypeCatalog)
    }

    private func changeClassification(subject: String, module: String) {
        let previous = NoteTypeScope(subject: fields.subject, module: fields.module)
        fields.subject = subject
        fields.module = module
        if previous != NoteTypeScope(subject: subject, module: module),
           !noteTypes.contains(where: { $0.name == fields.type }) {
            fields.type = ""
        }
    }

    private func classificationLabel(_ label: String, value: String, icon: String, compact: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).accessibilityHidden(true)
            if !compact { Text("\(label) \(value)").lineLimit(1) }
            if isEditing {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var modules: [String] {
        if fields.subject == "数量关系" { return quantityModules }
        return SubjectDefinition.all.first { $0.name == fields.subject }?.libraryModules ?? []
    }

    @ViewBuilder private var noteBody: some View {
        let pageID = activePageID
        let sessionID = editorSessionID
        if isEditing, let preparedBody {
            NativeRichTextEditor(
                html: Binding(
                    get: { fields.content(for: pageID) },
                    set: { fields.setContent($0, for: pageID) }
                ),
                minHeight: 360,
                documentStyle: true,
                noteFormatting: true,
                readableNoteSpacing: true,
                usesStabilizedInlineNoteMeasurement: true,
                tablePresentationRevision: tablePresentationRevision,
                tableAppearance: .libraryContent,
                preparedInitialHTML: preparedBody.html,
                preparedInitialAttributedText: preparedBody.text,
                editorSession: editorSession,
                editorSessionID: editorSessionID,
                defersPhotoPickerToParent: false,
                wrongQuestionScope: RichTextWrongQuestionScope(subject: fields.subject, module: fields.module),
                onDockedToolsChange: { tools in
                    guard isEditing, activePageID == pageID, editorSessionID == sessionID else { return }
                    documentEditingTools = tools
                }
            )
            .accessibilityIdentifier("library-independent-note-body")
        } else if let readableBody {
            if isEditing && showsReadOnlyFallback {
                Text("旧正文暂以阅读模式显示，原始内容已保留。")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
            }
            NativeRichTextDisplay(
                html: fields.content(for: pageID),
                preparedSnapshot: readableBody,
                renderVersion: baseline.id,
                tableAppearance: .libraryContent,
                accessibilityIdentifier: "library-note-document-reading",
                noteFormatting: true
            )
            .id(tablePresentationRevision)
        } else {
            ProgressView("正在打开笔记…")
        }
    }

    private func prepareBody() async {
        let preparingEditor = isEditing
        guard preparingEditor ? preparedBody == nil && !showsReadOnlyFallback : readableBody == nil else { return }
        let pageID = activePageID
        let html = fields.content(for: pageID)
        if html.isEmpty {
            let empty = NSAttributedString(string: "")
            applyPreparedBody(
                NativeRichTextDisplayRenderResult(attributedText: empty, usedSafeFallback: false),
                html: html, preparingEditor: preparingEditor
            )
            return
        }
        let parsed = await Task.detached(priority: .userInitiated) {
            if let runs = NativeRichTextFallbackParser.parseForEditing(html) { return (runs, true) }
            return (NativeRichTextFallbackParser.parse(html), false)
        }.value
        guard !Task.isCancelled, isEditing == preparingEditor, activePageID == pageID,
              fields.content(for: pageID) == html else { return }
        if parsed.1, let snapshot = NativeRichTextDisplayRenderer.editableNoteSnapshot(
            from: parsed.0, sourceHTML: html, tableAppearance: .libraryContent, readableNoteSpacing: true
        ) {
            applyPreparedBody(
                NativeRichTextDisplayRenderResult(attributedText: snapshot, usedSafeFallback: false),
                html: html, preparingEditor: preparingEditor
            )
            return
        }
        let rendered = NativeRichTextDisplayRenderer.render(html, tableAppearance: .libraryContent, noteFormatting: true)
        if NativeRichTextDisplayRenderer.supportsNativeEditingSnapshot(sourceHTML: html, rendered: rendered) {
            let snapshot = NativeRichTextDisplayRenderer.applyingNoteFormatting(
                to: rendered, sourceHTML: html, readableNoteSpacing: true
            )
            applyPreparedBody(snapshot, html: html, preparingEditor: preparingEditor)
        } else {
            showsReadOnlyFallback = preparingEditor
            readableBody = NativeRichTextDisplayRenderer.renderFallbackPreview(
                parsed.0, sourceHTML: html, tableAppearance: .libraryContent, noteFormatting: true, readableNoteSpacing: true
            )
        }
    }

    private func applyPreparedBody(
        _ snapshot: NativeRichTextDisplayRenderResult,
        html: String,
        preparingEditor: Bool
    ) {
        if preparingEditor {
            preparedBody = (html, snapshot.attributedText)
            readableBody = nil
        } else {
            readableBody = snapshot
        }
    }

    private func beginEditing() {
        guard !isBusy, !isEditing else { return }
        saveError = nil
        preparedBody = nil
        showsReadOnlyFallback = false
        editorSessionID = UUID()
        isEditing = true
    }

    private func returnToReading() {
        if preparedBody != nil,
           let snapshot = editorSession.captureSnapshot(),
           snapshot.html == fields.content(for: activePageID) {
            readableBody = NativeRichTextDisplayRenderResult(attributedText: snapshot.attributedText, usedSafeFallback: false)
        }
        documentEditingTools = nil
        preparedBody = nil
        showsReadOnlyFallback = false
        isEditing = false
    }

    private func leave() {
        if !isEditing {
            dismiss()
            return
        }
        resolveEditorContents {
            if needsSave {
                confirmsDiscard = true
            } else {
                discardAndLeave()
            }
        }
    }

    private func finishEditing() {
        resolveEditorContents {
            guard needsSave else {
                if hasSavedRecord { returnToReading() }
                return
            }
            let snapshot = fields
            isSaving = true
            Task { await save(snapshot) }
        }
    }

    private func resolveEditorContents(then action: @escaping () -> Void) {
        guard !isBusy else { return }
        editorSession.commitCompositionIfNeeded()
        guard editorSession.canFinishEditing else {
            saveError = "请先完成正在输入的内容或关闭当前编辑面板。"
            return
        }
        saveError = nil
        isTitleFocused = false
        guard preparedBody != nil else {
            action()
            return
        }
        isResolvingInput = true
        let pageID = activePageID
        editorSession.endEditing { html in
            isResolvingInput = false
            guard pageID == activePageID, let html else {
                saveError = "当前正文还未提交，请完成输入后重试。"
                return
            }
            fields.setContent(html, for: pageID)
            action()
        }
    }

    private func discardAndLeave() {
        guard restoredDraft else {
            dismiss()
            return
        }
        isResolvingInput = true
        Task {
            await LibraryDraftStore.clearAndWait(kind: .notes, scope: scope)
            isResolvingInput = false
            dismiss()
        }
    }

    private func storedNote() throws -> StoredRecord? {
        let compoundID = "notes:\(baseline.id)"
        var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate { $0.compoundID == compoundID })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    private func save(_ snapshot: Fields) async {
        defer { isSaving = false }
        let wasNew = !hasSavedRecord
        do {
            let stored = try storedNote()
            guard (stored != nil) == !wasNew else { throw LibraryRecordSaveError.recordChanged(baseline.id) }
            let moved = NoteTypeScope(subject: snapshot.subject, module: snapshot.module)
                != NoteTypeScope(subject: baseline.subject, module: baseline.module)
            if !snapshot.type.isEmpty, wasNew || moved || snapshot.type != baseline.type {
                let catalog = try modelContext.fetch(FetchDescriptor<StoredRecord>(predicate: NoteTypeRepository.catalogPredicate))
                let definitions = NoteTypeRepository.types(subject: snapshot.subject, module: snapshot.module, records: catalog)
                guard definitions.contains(where: { $0.name == snapshot.type }) else {
                    saveError = "这个笔记类型已删除或停用，请重新选择。"
                    return
                }
            }
            let draft = snapshot.applying(to: baseline)
            try await LibraryRecordRepository.save(
                kind: .notes, draft: draft, records: stored.map { [$0] } ?? [], context: modelContext
            )
            guard let saved = try storedNote() else { throw LibraryRecordSaveError.recordChanged(baseline.id) }
            baseline = LibraryRecordDraft(kind: .notes, scope: scope, record: saved)
            savedFields = Fields(baseline)
            fields = savedFields
            if restoredDraft {
                await LibraryDraftStore.clearAndWait(kind: .notes, scope: scope)
                restoredDraft = false
            }
            returnToReading()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func deleteNote() {
        guard !isBusy else { return }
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

private struct LibraryNotePageOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var orderedPageIDs: [UUID?]
    @State private var editMode: EditMode = .active
    private let pages: LibraryNotePages
    private let onApply: ([UUID?]) -> Void

    init(pages: LibraryNotePages, onApply: @escaping ([UUID?]) -> Void) {
        self.pages = pages
        self.onApply = onApply
        _orderedPageIDs = State(initialValue: pages.orderedPageIDs)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(orderedPageIDs, id: \.self) { pageID in
                    Text(pages.title(for: pageID)).font(AppTheme.bodyFont)
                }
                .onMove { source, destination in
                    orderedPageIDs.move(fromOffsets: source, toOffset: destination)
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle("调整页面顺序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        onApply(orderedPageIDs)
                        dismiss()
                    }
                }
            }
        }
    }
}
