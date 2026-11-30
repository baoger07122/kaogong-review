import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ShenlunWorkspaceEditorView: View {
    private enum MaterialFormattingState {
        case unchanged
        case undo(text: String, versionID: String, usesIndentedParagraphs: Bool?)
    }

    @Environment(\.modelContext) private var modelContext

    let practiceID: String?
    let questionID: String?
    let kind: ShenlunWorkspaceKind
    let editsWholePaper: Bool
    let initialPaperQuestionID: String?
    let onSaved: (String, String) -> Void

    @State private var practice: ShenlunWorkspacePractice?
    @State private var questionDrafts: [ShenlunWorkspaceQuestion]
    @State private var paperQuestionText: [String: String] = [:]
    @State private var selectedQuestionID: String
    @State private var draftPracticeID: String
    @State private var compactPaperSection: ShenlunPaperPasteKind = .materials
    @State private var batchPasteKind: ShenlunPaperPasteKind?
    @State private var materials: [ShenlunWorkspaceMaterial] = []
    @State private var selectedMaterialID: String?
    @State private var showsPaperMaterialPicker = false
    @State private var materialFormatting: [String: MaterialFormattingState] = [:]
    @State private var newAssets: [ShenlunWorkspaceAsset] = []
    @State private var deletingAssetIDs = Set<String>()
    @State private var originalQuestion: ShenlunWorkspaceQuestion?
    @State private var originalPaperQuestions: [ShenlunWorkspaceQuestion] = []
    @State private var originalMaterials: [ShenlunWorkspaceMaterial] = []
    @State private var pageRangeText: [String: String] = [:]
    @State private var pageCounts: [String: Int] = [:]
    @State private var draftPracticeName = ""
    @State private var isImportingFiles = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var didLoad = false
    @State private var deletingMaterialIDs = Set<String>()
    @State private var expandedReferenceQuestionIDs = Set<String>()

    init(
        practiceID: String?,
        questionID: String?,
        kind: ShenlunWorkspaceKind,
        preferredQuestionType: ShenlunWorkspaceQuestionType = .single,
        editsWholePaper: Bool = false,
        initialPaperQuestionID: String? = nil,
        onSaved: @escaping (String, String) -> Void
    ) {
        self.practiceID = practiceID
        self.questionID = questionID
        self.kind = kind
        self.editsWholePaper = editsWholePaper
        self.initialPaperQuestionID = initialPaperQuestionID
        self.onSaved = onSaved
        let initialType = practiceID == nil && questionID == nil && kind == .single ? preferredQuestionType : .single
        let draftID = practiceID ?? UUID().uuidString
        let initial = ShenlunWorkspaceQuestion(practiceID: draftID, order: 0, type: initialType)
        _draftPracticeID = State(initialValue: draftID)
        _selectedQuestionID = State(initialValue: initial.id)
        _questionDrafts = State(initialValue: [initial])
    }

    private var isEditingQuestion: Bool { questionID != nil }
    private var isCreatingPaper: Bool { kind == .paper && practiceID == nil }
    private var usesPaperEditor: Bool { isCreatingPaper || editsWholePaper }
    private var canRemoveSelectedQuestion: Bool {
        questionDrafts.count > 1 && !originalPaperQuestions.contains { $0.id == selectedQuestionID }
    }

    private var question: ShenlunWorkspaceQuestion {
        questionDrafts.first { $0.id == selectedQuestionID } ?? questionDrafts[0]
    }

    private var questionBinding: Binding<ShenlunWorkspaceQuestion> {
        let initial = question
        return Binding(
            get: { questionDrafts.first { $0.id == initial.id } ?? initial },
            set: { value in
                guard let index = questionDrafts.firstIndex(where: { $0.id == initial.id }) else { return }
                questionDrafts[index] = value
            }
        )
    }

    private var navigationTitle: String {
        if editsWholePaper { return "编辑套卷" }
        if isEditingQuestion { return "编辑题目" }
        if practiceID != nil { return "录入套卷题目" }
        return kind == .single ? "录入单题" : "新建套卷"
    }

    var body: some View {
        GeometryReader { proxy in
            if usesPaperEditor {
                paperEditor(availableWidth: proxy.size.width)
            } else {
                singleQuestionEditor(twoColumns: proxy.size.width >= 900)
            }
        }
        .background(AppTheme.groupedBackground)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : (usesPaperEditor ? "保存套卷" : "保存题目"), action: save)
                    .fontWeight(.semibold)
                    .disabled(isSaving)
            }
        }
        .fileImporter(
            isPresented: $isImportingFiles,
            allowedContentTypes: [.pdf, .image],
            allowsMultipleSelection: true,
            onCompletion: handleFileSelection
        )
        .sheet(item: $batchPasteKind) { kind in
            ShenlunPaperPasteSheet(kind: kind) { entries in
                appendPasted(entries, kind: kind)
            }
        }
        .task { loadExistingDraftIfNeeded() }
        .alert(usesPaperEditor ? "无法保存套卷" : "无法保存申论题目", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "请检查表单后重试。")
        }
    }

    private func singleQuestionEditor(twoColumns: Bool) -> some View {
        ScrollView {
            Group {
                if twoColumns {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 14) {
                            questionContentSection
                            referenceAnswerSection
                        }
                        VStack(spacing: 14) {
                            questionInformationSection
                            materialsSection
                        }
                    }
                } else {
                    VStack(spacing: 14) {
                        questionInformationSection
                        questionContentSection
                        materialsSection
                        referenceAnswerSection
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 28)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func paperEditor(availableWidth: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if editsWholePaper {
                    Text("套卷名称").font(.system(size: 14, weight: .semibold))
                }
                TextField("套卷名称（必填）", text: $draftPracticeName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("shenlun-paper-name")
            }
            if availableWidth >= 900 && !editsWholePaper {
                let columnWidth = (min(availableWidth, 1320) - 36 - 16) * 0.57
                HStack(alignment: .top, spacing: 16) {
                    paperMaterials.frame(width: columnWidth)
                    paperQuestionScroll
                }
            } else {
                Picker("套卷内容", selection: $compactPaperSection) {
                    Text(editsWholePaper ? "给定材料（\(materials.count)）" : "给定材料").tag(ShenlunPaperPasteKind.materials)
                    Text("题目（\(questionDrafts.count)）").tag(ShenlunPaperPasteKind.questions)
                }
                .pickerStyle(.segmented)
                if compactPaperSection == .materials {
                    if editsWholePaper && availableWidth >= 900 {
                        paperMaterialSidebarEditor
                    } else {
                        paperMaterials
                    }
                } else {
                    paperQuestionScroll
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: 1320)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var paperQuestionScroll: some View {
        ScrollView {
            paperQuestions.padding(.bottom, 14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var paperMaterials: some View {
        let selectedIndex = materials.firstIndex { $0.id == selectedMaterialID } ?? materials.startIndex
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if materials.isEmpty {
                    Text("给定材料")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                } else {
                    paperMaterialPicker(selectedID: materials[selectedIndex].id)
                }
                paperAddMaterialMenu
            }
            if materials.indices.contains(selectedIndex) {
                paperMaterialEditor(at: selectedIndex)
                    .id(materials[selectedIndex].id)
            } else {
                Text("添加材料后，可在录入题目时选择需要关联的材料。")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var paperAddMaterialMenu: some View {
        Menu {
            Button { appendTextMaterial() } label: { Label("新增文字材料", systemImage: "text.alignleft") }
            Button { batchPasteKind = .materials } label: { Label("批量粘贴材料", systemImage: "doc.on.clipboard") }
            Button { isImportingFiles = true } label: { Label("导入 PDF / 图片", systemImage: "paperclip") }
        } label: {
            Label("添加材料", systemImage: "plus")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .foregroundStyle(AppTheme.accent)
                .background(editsWholePaper ? Color.clear : AppTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("shenlun-paper-add-material")
    }

    private var paperMaterialSidebarEditor: some View {
        let selectedIndex = materials.firstIndex { $0.id == selectedMaterialID } ?? materials.startIndex
        return HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(materials.enumerated()), id: \.element.id) { index, material in
                        let selected = index == selectedIndex
                        Button { selectPaperMaterial(material.id) } label: {
                            HStack(spacing: 6) {
                                Text(material.title.isEmpty ? "材料 \(index + 1)" : material.title).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(material.kind == .text ? "文字" : (material.kind == .pdf ? "PDF" : "图片"))
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(selected ? AppTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? AppTheme.accent : .primary)
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("shenlun-paper-material-\(index)")
                        Divider()
                    }
                    paperAddMaterialMenu
                }
                .padding(10)
            }
            .frame(width: 220)
            .background(Color.primary.opacity(0.025))
            Divider()
            if materials.indices.contains(selectedIndex) {
                paperMaterialEditor(at: selectedIndex)
                    .id(materials[selectedIndex].id)
                    .padding(14)
            } else {
                Text("添加本套卷的给定材料")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func paperMaterialPicker(selectedID: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(materials.enumerated()), id: \.element.id) { index, material in
                        let selected = material.id == selectedID
                        Button("材料 \(index + 1)") { selectPaperMaterial(material.id) }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(selected ? AppTheme.accent : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(selected ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("shenlun-paper-material-\(index)")
                            .id(material.id)
                    }
                }
            }
            .frame(height: 44)
            .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
            .onChange(of: selectedID) { _, id in proxy.scrollTo(id, anchor: .center) }
            .onChange(of: materials.map(\.id)) { _, _ in proxy.scrollTo(selectedID, anchor: .center) }
        }
    }

    private func paperMaterialEditor(at index: Int) -> some View {
        let material = materials[index]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField("材料名称", text: materialTitleBinding(id: material.id))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("shenlun-paper-material-title")
                if material.kind == .text {
                    materialFormattingButton(for: material)
                        .font(.system(size: 13, weight: .medium))
                        .tint(AppTheme.accent)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Menu {
                    if index > 0 {
                        Button { moveMaterial(index, by: -1) } label: { Label("上移", systemImage: "arrow.up") }
                    }
                    if index + 1 < materials.count {
                        Button { moveMaterial(index, by: 1) } label: { Label("下移", systemImage: "arrow.down") }
                    }
                    Button(role: .destructive) { removeMaterial(id: material.id) } label: {
                        Label("删除材料", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("材料操作")
            }
            .padding(.leading, 4)
            if material.kind == .text {
                if case .unchanged? = materialFormatting[material.id] {
                    Text("排版无需整理")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
                GeometryReader { proxy in
                    materialTextEditor(at: index, height: max(1, proxy.size.height))
                        .overlay(alignment: .topLeading) {
                            if material.text.isEmpty {
                                Text("输入或粘贴材料正文")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Color(uiColor: .placeholderText))
                                    .padding(9)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                }
            } else {
                ScrollView {
                    editorCard {
                        materialAttachmentFields(for: material)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private var paperQuestions: some View {
        VStack(spacing: 14) {
            editorCard("题目", icon: "list.number") {
                NativeTagFlow(spacing: 7) {
                    ForEach(Array(questionDrafts.enumerated()), id: \.element.id) { index, draft in
                        let selected = draft.id == selectedQuestionID
                        Button("第 \(index + 1) 题") { selectedQuestionID = draft.id }
                            .font(AppTheme.auxiliaryFont.weight(.semibold))
                            .foregroundStyle(selected ? AppTheme.accent : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(selected ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045), in: Capsule())
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                NativeTagFlow(spacing: 10) {
                    Button { appendQuestion() } label: { Label("新增题目", systemImage: "plus") }
                    Button { batchPasteKind = .questions } label: {
                        Label("批量粘贴题目", systemImage: "doc.on.clipboard")
                    }
                    if canRemoveSelectedQuestion {
                        Button("移除本题", role: .destructive, action: removeSelectedQuestion)
                    }
                }
            }
            VStack(spacing: 14) {
                questionInformationSection
                questionContentSection
                referenceAnswerSection
            }
            .id(question.id)
        }
    }

    private func appendQuestion() {
        let draft = ShenlunWorkspaceQuestion(practiceID: draftPracticeID, order: questionDrafts.count)
        questionDrafts.append(draft)
        selectedQuestionID = draft.id
    }

    private func removeSelectedQuestion() {
        guard canRemoveSelectedQuestion,
              let index = questionDrafts.firstIndex(where: { $0.id == selectedQuestionID }) else { return }
        paperQuestionText.removeValue(forKey: selectedQuestionID)
        questionDrafts.remove(at: index)
        selectedQuestionID = questionDrafts[min(index, questionDrafts.count - 1)].id
    }

    private func appendTextMaterial(title: String? = nil, text: String = "") {
        let material = ShenlunWorkspaceMaterial(
            practiceID: draftPracticeID,
            title: title ?? "材料 \(materials.count + 1)",
            order: materials.count,
            kind: .text,
            text: text,
            usesIndentedParagraphs: true
        )
        materials.append(material)
        selectPaperMaterial(material.id)
        attachNewMaterialIfEditingOneQuestion(material.id)
        let formatted = ShenlunMaterialTextFormatter.format(text)
        if formatted != text {
            applyMaterialFormatting(id: material.id, formatted: formatted, restore: text)
        }
    }

    private func attachNewMaterialIfEditingOneQuestion(_ id: String) {
        guard !usesPaperEditor else { return }
        let draft = questionBinding
        setQuestionMaterials(draft.wrappedValue.materialIDs + [id], for: draft)
    }

    private func selectPaperMaterial(_ id: String) {
        guard usesPaperEditor else { return }
        selectedMaterialID = id
        compactPaperSection = .materials
    }

    private func appendPasted(_ entries: [ShenlunPaperPasteEntry], kind: ShenlunPaperPasteKind) {
        if kind == .materials {
            let firstAddedIndex = materials.count
            for entry in entries { appendTextMaterial(title: entry.heading, text: entry.text) }
            if materials.indices.contains(firstAddedIndex) {
                selectPaperMaterial(materials[firstAddedIndex].id)
            }
            return
        }
        let current = question
        let initial = ShenlunWorkspaceQuestion(id: current.id, practiceID: draftPracticeID, order: 0)
        let isBlankEditor = paperQuestionText[current.id]?.allSatisfy(\.isWhitespace) ?? true
        let replacesBlankQuestion = questionDrafts.count == 1 && current == initial && isBlankEditor
        let firstOrder = replacesBlankQuestion ? 0 : questionDrafts.count
        let drafts = entries.enumerated().map { index, entry in
            ShenlunWorkspaceQuestion(
                practiceID: draftPracticeID,
                order: firstOrder + index,
                title: entry.text,
                instructions: entry.instructions
            )
        }
        guard let first = drafts.first else { return }
        if replacesBlankQuestion {
            paperQuestionText.removeValue(forKey: current.id)
            questionDrafts = drafts
        } else {
            questionDrafts.append(contentsOf: drafts)
        }
        compactPaperSection = .questions
        selectedQuestionID = first.id
    }

    private var questionInformationSection: some View {
        let draft = questionBinding
        return editorCard("题目信息", icon: "info.circle") {
            if kind == .paper, !usesPaperEditor {
                editorFieldTitle("套卷名称")
                TextField("必填，例如：2026 年国考申论", text: $draftPracticeName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
            }
            editorFieldTitle("题型")
            Picker("题型", selection: draft.type) {
                ForEach(ShenlunWorkspaceQuestionType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .pickerStyle(.segmented)
            if kind == .single {
                editorFieldTitle("题目来源")
                TextField("可选，例如：2025 年国考", text: draft.source)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
                editorFieldTitle("原题号")
                TextField("可选", text: draft.originalNumber)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
            }
            editorFieldTitle(kind == .paper ? "分值与字数上限" : "分值与字数范围")
            HStack(spacing: 8) {
                TextField("满分", text: fullScoreBinding)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("满分")
                if kind == .single {
                    TextField("字数下限", text: minimumWordCountBinding)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("字数下限")
                }
                TextField("字数上限", text: maximumWordCountBinding)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("字数上限")
            }
            .font(.system(size: 15))
            if kind == .paper {
                paperMaterialPickerRow(for: draft)
            } else if !materials.isEmpty {
                editorFieldTitle("关联材料")
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(materials) { material in
                        Toggle(material.title, isOn: materialSelectionBinding(material, question: draft))
                            .font(.system(size: 14))
                            .tint(AppTheme.accent)
                    }
                }
            } else {
                Button(draft.wrappedValue.materialDecisionMade == true ? "已设为无需材料" : "明确无需材料") {
                    setQuestionMaterials([], for: draft)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var questionContentSection: some View {
        editorCard("题干与作答要求", icon: "list.bullet.rectangle") {
            if kind == .paper {
                editorFieldTitle("作答要求可另起一行，以「要求：」开头")
                ShenlunAdaptiveTextEditor(
                    text: paperQuestionContentBinding,
                    minimumHeight: 200,
                    growsWithContent: true,
                    fontSize: 15,
                    accessibilityIdentifier: "shenlun-paper-question-content"
                )
            } else {
                editorFieldTitle("题干（必填）")
                ShenlunAdaptiveTextEditor(
                    text: questionBinding.title,
                    minimumHeight: 160,
                    growsWithContent: true,
                    fontSize: 15,
                    accessibilityIdentifier: "shenlun-question-stem"
                )
                editorFieldTitle("作答要求")
                ShenlunAdaptiveTextEditor(
                    text: questionBinding.instructions,
                    minimumHeight: 90,
                    growsWithContent: true,
                    fontSize: 15,
                    accessibilityIdentifier: "shenlun-question-instructions"
                )
            }
        }
    }

    private func paperMaterialPickerRow(for draft: Binding<ShenlunWorkspaceQuestion>) -> some View {
        let current = draft.wrappedValue
        let selectedIDs = Set(current.materialIDs)
        let count = materials.lazy.filter { selectedIDs.contains($0.id) }.count
        let summary: String
        if count == 0 {
            summary = current.materialDecisionMade == true ? "无需材料" : "未选择"
        } else {
            summary = count == materials.count ? "全部 \(count) 份" : "已关联 \(count) 份"
        }
        return Button { showsPaperMaterialPicker = true } label: {
            HStack(spacing: 8) {
                Label("关联材料", systemImage: "link")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 4)
                Text(summary)
                    .font(.system(size: 14))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppTheme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关联材料")
        .accessibilityValue(summary)
        .accessibilityIdentifier("shenlun-paper-material-relations")
        .popover(isPresented: $showsPaperMaterialPicker, arrowEdge: .top) {
            paperMaterialChooser(for: draft)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func paperMaterialChooser(for draft: Binding<ShenlunWorkspaceQuestion>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("关联材料").font(.headline)
                Spacer()
                Button("完成") { showsPaperMaterialPicker = false }
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
            }
            HStack(spacing: 12) {
                if !materials.isEmpty {
                    Button("关联全部") { setQuestionMaterials(materials.map(\.id), for: draft) }
                }
                Button("本题无需材料") { setQuestionMaterials([], for: draft) }
            }
            .font(.system(size: 14, weight: .medium))
            .frame(minHeight: 36)
            if materials.isEmpty {
                Text("套卷还没有材料")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
            } else {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(materials.enumerated()), id: \.element.id) { index, material in
                            let name = material.title.isEmpty ? "材料 \(index + 1)" : material.title
                            Toggle(name, isOn: materialSelectionBinding(material, question: draft))
                                .font(.system(size: 14))
                                .frame(minHeight: 44)
                        }
                    }
                }
                .frame(height: CGFloat(min(materials.count, 6)) * 44)
            }
        }
        .tint(AppTheme.accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(idealWidth: 320, maxWidth: 320)
    }

    private var paperQuestionContentBinding: Binding<String> {
        let draft = question
        return Binding(
            get: {
                paperQuestionText[draft.id]
                    ?? ShenlunPaperPasteParser.questionEditorText(stem: draft.title, instructions: draft.instructions)
            },
            set: { paperQuestionText[draft.id] = $0 }
        )
    }

    private var materialsSection: some View {
        editorCard("给定材料", icon: "doc.text") {
            if materials.isEmpty {
                Text("可以粘贴材料文字、导入 PDF 页或添加图片。")
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NativeTagFlow(spacing: 10) {
                Button { appendTextMaterial() } label: {
                    Label("粘贴文字", systemImage: "text.alignleft")
                }
                Button { isImportingFiles = true } label: {
                    Label("导入 PDF / 图片", systemImage: "paperclip")
                }
            }
            ForEach(Array(materials.enumerated()), id: \.element.id) { index, _ in
                materialEditorRow(at: index)
            }
            if !materials.isEmpty {
                let draft = questionBinding
                Button("本题无需材料") { setQuestionMaterials([], for: draft) }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func materialEditorRow(at index: Int) -> some View {
        let material = materials[index]
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("材料名称", text: materialTitleBinding(id: material.id))
                    .font(.system(size: 14, weight: .medium))
                Spacer(minLength: 2)
                if index > 0 {
                    Button { moveMaterial(index, by: -1) } label: {
                        Image(systemName: "arrow.up").frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("材料上移")
                }
                if index + 1 < materials.count {
                    Button { moveMaterial(index, by: 1) } label: {
                        Image(systemName: "arrow.down").frame(width: 32, height: 32)
                    }
                    .accessibilityLabel("材料下移")
                }
                Button(role: .destructive) { removeMaterial(id: material.id) } label: {
                    Image(systemName: "trash").frame(width: 32, height: 32)
                }
                .accessibilityLabel("删除材料")
            }
            if material.kind == .text {
                materialTextEditor(at: index, height: 148)
                materialFormattingControls(for: material)
            } else {
                materialAttachmentFields(for: material)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11))
    }

    private func materialTextEditor(at index: Int, height: CGFloat) -> some View {
        let id = materials[index].id
        return ShenlunAdaptiveTextEditor(
            text: materialTextBinding(id: id),
            minimumHeight: height,
            growsWithContent: false,
            fontSize: 15,
            accessibilityIdentifier: "shenlun-material-text-\(index)",
            onFormattedMaterialPaste: { edit in
                applyMaterialFormatting(id: id, formatted: edit.formattedText, restore: edit.restoredText)
            }
        )
    }

    @ViewBuilder
    private func materialAttachmentFields(for material: ShenlunWorkspaceMaterial) -> some View {
        if material.kind == .pdf {
            Text("PDF：\(material.sourceName ?? "已选择文件") · \(pageCounts[material.id].map(String.init) ?? "? 页")")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("所选页码，例如 1-3,5（必填）", text: pageRangeBinding(id: material.id))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
            Text("只导入明确选择的原页，不会把整卷默认并入材料。")
                .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
        } else {
            Text("图片：\(material.sourceName ?? "已选择图片")")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func materialFormattingControls(for material: ShenlunWorkspaceMaterial) -> some View {
        HStack(spacing: 10) {
            materialFormattingButton(for: material)
            if case .unchanged? = materialFormatting[material.id] {
                Text("排版无需整理")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .tint(AppTheme.accent)
    }

    @ViewBuilder
    private func materialFormattingButton(for material: ShenlunWorkspaceMaterial) -> some View {
        if case .undo? = materialFormatting[material.id] {
            Button { undoMaterialFormatting(id: material.id) } label: {
                Text("撤销整理").frame(minHeight: 44).contentShape(Rectangle())
            }
        } else {
            Button { formatMaterial(id: material.id) } label: {
                Text("整理排版").frame(minHeight: 44).contentShape(Rectangle())
            }
            .disabled(material.text.allSatisfy(\.isWhitespace))
        }
    }

    private var referenceAnswerSection: some View {
        let id = question.id
        let hasReference = !question.referenceAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let expanded = Binding(
            get: { expandedReferenceQuestionIDs.contains(id) },
            set: {
                if $0 { expandedReferenceQuestionIDs.insert(id) }
                else { expandedReferenceQuestionIDs.remove(id) }
            }
        )
        return editorCard {
            if isEditingQuestion {
                referenceAnswerLabel("参考答案", status: hasReference ? "已录入" : "未录入")
                    .accessibilityIdentifier("shenlun-reference-answer-status")
            } else {
                DisclosureGroup(isExpanded: expanded) {
                    VStack(alignment: .leading, spacing: 8) {
                        ShenlunAdaptiveTextEditor(
                            text: questionBinding.referenceAnswer,
                            minimumHeight: 180,
                            growsWithContent: true,
                            fontSize: 15,
                            accessibilityIdentifier: "shenlun-reference-answer"
                        )
                        Text("完成独立作答后在「对照答案」显示。")
                            .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)
                } label: {
                    referenceAnswerLabel("预录参考答案", status: hasReference ? "已录入" : "选填")
                }
                .accessibilityIdentifier("shenlun-reference-answer-disclosure")
            }
        }
    }

    private func referenceAnswerLabel(_ title: String, status: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: "doc.plaintext")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(status)
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 22)
    }

    private func editorCard<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        editorCard {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .medium))
            content()
        }
    }

    private func editorCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(red: 0.88, green: 0.88, blue: 0.88), lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }

    private func editorFieldTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }

    private var fullScoreBinding: Binding<String> {
        let draft = questionBinding
        return Binding(get: { draft.wrappedValue.fullScore.map { String($0) } ?? "" }, set: { draft.wrappedValue.fullScore = Double($0) })
    }

    private var minimumWordCountBinding: Binding<String> {
        let draft = questionBinding
        return Binding(get: { draft.wrappedValue.minimumWordCount.map(String.init) ?? "" }, set: { draft.wrappedValue.minimumWordCount = Int($0) })
    }

    private var maximumWordCountBinding: Binding<String> {
        let draft = questionBinding
        return Binding(get: { draft.wrappedValue.maximumWordCount.map(String.init) ?? "" }, set: { value in
            draft.wrappedValue.maximumWordCount = Int(value)
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.wrappedValue.minimumWordCount = nil
            }
        })
    }

    private func setQuestionMaterials(_ ids: [String], for draft: Binding<ShenlunWorkspaceQuestion>) {
        var updated = draft.wrappedValue
        updated.materialIDs = ids
        updated.materialDecisionMade = true
        draft.wrappedValue = updated
    }

    private func materialSelectionBinding(_ material: ShenlunWorkspaceMaterial, question draft: Binding<ShenlunWorkspaceQuestion>) -> Binding<Bool> {
        Binding(get: { draft.wrappedValue.materialIDs.contains(material.id) }, set: { isSelected in
            var ids = draft.wrappedValue.materialIDs.filter { $0 != material.id }
            if isSelected { ids.append(material.id) }
            setQuestionMaterials(ids, for: draft)
        })
    }

    private func materialTitleBinding(id: String) -> Binding<String> {
        Binding(get: { materials.first(where: { $0.id == id })?.title ?? "" }, set: { value in
            guard let index = materials.firstIndex(where: { $0.id == id }) else { return }
            materials[index].title = value
        })
    }

    private func materialTextBinding(id: String) -> Binding<String> {
        Binding(get: { materials.first(where: { $0.id == id })?.text ?? "" }, set: { value in
            guard let index = materials.firstIndex(where: { $0.id == id }),
                  materials[index].text != value else { return }
            materials[index].text = value
            materials[index].usesIndentedParagraphs = true
            materials[index].versionID = UUID().uuidString
            materialFormatting.removeValue(forKey: id)
        })
    }

    private func formatMaterial(id: String) {
        guard let material = materials.first(where: { $0.id == id }), material.kind == .text else { return }
        let formatted = ShenlunMaterialTextFormatter.compactParagraphs(material.text)
        guard formatted != material.text || material.usesIndentedParagraphs != true else {
            materialFormatting[id] = .unchanged
            return
        }
        applyMaterialFormatting(id: id, formatted: formatted, restore: material.text)
    }

    private func applyMaterialFormatting(id: String, formatted: String, restore: String) {
        guard let index = materials.firstIndex(where: { $0.id == id }), materials[index].kind == .text else { return }
        let material = materials[index]
        let restoredVersionID = material.text == restore ? material.versionID : UUID().uuidString
        materialFormatting[id] = .undo(
            text: restore, versionID: restoredVersionID, usesIndentedParagraphs: material.usesIndentedParagraphs
        )
        if material.text != formatted || material.usesIndentedParagraphs != true {
            materials[index].text = formatted
            materials[index].usesIndentedParagraphs = true
            materials[index].versionID = UUID().uuidString
        }
    }

    private func undoMaterialFormatting(id: String) {
        guard let index = materials.firstIndex(where: { $0.id == id }),
              case let .undo(text, versionID, usesIndentedParagraphs)? = materialFormatting[id] else { return }
        materials[index].text = text
        materials[index].versionID = versionID
        materials[index].usesIndentedParagraphs = usesIndentedParagraphs
        materialFormatting.removeValue(forKey: id)
    }

    private func pageRangeBinding(id: String) -> Binding<String> {
        Binding(get: { pageRangeText[id] ?? "" }, set: { pageRangeText[id] = $0 })
    }

    private func moveMaterial(_ index: Int, by offset: Int) {
        let destination = index + offset
        guard materials.indices.contains(index), materials.indices.contains(destination) else { return }
        materials.swapAt(index, destination)
        for position in materials.indices { materials[position].order = position }
    }

    private func removeMaterial(id: String) {
        guard let removedIndex = materials.firstIndex(where: { $0.id == id }) else { return }
        let removed = materials[removedIndex]
        if editsWholePaper {
            guard !questionDrafts.contains(where: { $0.materialIDs.contains(id) }) else {
                errorMessage = "请先在题目中取消关联这份材料，再删除。"
                return
            }
        } else if let practiceID {
            do {
                let storedQuestions = try ShenlunWorkspaceRepository.questions(practiceID: practiceID, in: modelContext)
                if storedQuestions.contains(where: { $0.id != questionID && $0.materialIDs.contains(id) }) {
                    errorMessage = "这份材料还关联着套卷中的其他题目。请先在对应题目取消关联，再删除材料。"
                    return
                }
            } catch {
                errorMessage = "无法核对这份材料的关联题目，请重试：\(error.localizedDescription)"
                return
            }
        }
        if practiceID != nil { deletingMaterialIDs.insert(id) }
        if let assetID = removed.assetID {
            if newAssets.contains(where: { $0.id == assetID }) {
                newAssets.removeAll { $0.id == assetID }
            } else {
                deletingAssetIDs.insert(assetID)
            }
        }
        materials.remove(at: removedIndex)
        if selectedMaterialID == id {
            selectedMaterialID = materials.isEmpty ? nil : materials[min(removedIndex, materials.count - 1)].id
        }
        materialFormatting.removeValue(forKey: id)
        for index in questionDrafts.indices {
            questionDrafts[index].materialIDs.removeAll { $0 == id }
        }
        for index in materials.indices { materials[index].order = index }
    }

    private func loadExistingDraftIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let practiceID else { return }
        do {
            let readContext = editsWholePaper ? ModelContext(modelContext.container) : modelContext
            practice = try ShenlunWorkspaceRepository.practice(id: practiceID, in: readContext)
            guard let practice else { throw CocoaError(.fileNoSuchFile) }
            draftPracticeName = practice.name
            materials = try ShenlunWorkspaceRepository.materials(practiceID: practiceID, in: readContext)
            originalMaterials = materials
            selectedMaterialID = materials.first?.id
            for material in materials {
                if material.kind == .pdf, let assetID = material.assetID,
                   let asset = try ShenlunWorkspaceRepository.asset(id: assetID, in: readContext),
                   let document = PDFDocument(data: asset.data) {
                    pageCounts[material.id] = document.pageCount
                    pageRangeText[material.id] = Self.formatPDFSelection(material.selectedPDFPageIndices)
                }
            }
            if editsWholePaper {
                let existing = try ShenlunWorkspaceRepository.questions(practiceID: practiceID, in: readContext)
                guard !existing.isEmpty else { throw CocoaError(.fileNoSuchFile) }
                originalPaperQuestions = existing
                questionDrafts = existing.map { question in
                    var draft = question
                    draft.materialDecisionMade = draft.materialDecisionMade ?? practice.materialDecisionMade
                    return draft
                }
                selectedQuestionID = questionDrafts.first { $0.id == initialPaperQuestionID }?.id ?? questionDrafts[0].id
                return
            }
            let loadedDraft: ShenlunWorkspaceQuestion
            if let questionID {
                guard var loaded = try ShenlunWorkspaceRepository.question(id: questionID, in: modelContext),
                      loaded.practiceID == practiceID else {
                    throw CocoaError(.fileNoSuchFile)
                }
                originalQuestion = loaded
                loaded.materialDecisionMade = loaded.materialDecisionMade ?? practice.materialDecisionMade
                loadedDraft = loaded
            } else {
                loadedDraft = ShenlunWorkspaceQuestion(
                    id: question.id,
                    practiceID: practiceID,
                    order: practice.questionIDs.count,
                    type: .single
                )
            }
            questionDrafts = [loadedDraft]
            selectedQuestionID = loadedDraft.id
        } catch {
            errorMessage = "無法載入原有草稿：\(error.localizedDescription)"
        }
    }

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error): errorMessage = "附件选择失败：\(error.localizedDescription)"
        case .success(let urls):
            Task { await importFiles(urls) }
        }
    }

    @MainActor
    private func importFiles(_ urls: [URL]) async {
        var firstImportedID: String?
        isSaving = true
        defer {
            if let firstImportedID { selectPaperMaterial(firstImportedID) }
            isSaving = false
        }
        for url in urls {
            let hasScope = url.startAccessingSecurityScopedResource()
            defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
                let extensionName = url.pathExtension.lowercased()
                let isPDF = extensionName == "pdf"
                let asset: ShenlunWorkspaceAsset
                let material: ShenlunWorkspaceMaterial
                if isPDF {
                    guard let document = PDFDocument(data: data), document.pageCount > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    asset = ShenlunWorkspaceAsset(id: UUID().uuidString, practiceID: draftPracticeID, fileName: url.lastPathComponent, mimeType: "application/pdf", data: data)
                    material = ShenlunWorkspaceMaterial(
                        practiceID: asset.practiceID,
                        title: url.deletingPathExtension().lastPathComponent,
                        order: materials.count,
                        kind: .pdf,
                        assetID: asset.id,
                        sourceName: url.lastPathComponent
                    )
                    pageCounts[material.id] = document.pageCount
                } else {
                    guard UIImage(data: data) != nil else { throw CocoaError(.fileReadCorruptFile) }
                    asset = ShenlunWorkspaceAsset(id: UUID().uuidString, practiceID: draftPracticeID, fileName: url.lastPathComponent, mimeType: "image/\(extensionName.isEmpty ? "jpeg" : extensionName)", data: data)
                    material = ShenlunWorkspaceMaterial(
                        practiceID: asset.practiceID,
                        title: url.deletingPathExtension().lastPathComponent,
                        order: materials.count,
                        kind: .image,
                        assetID: asset.id,
                        sourceName: url.lastPathComponent
                    )
                }
                newAssets.append(asset)
                materials.append(material)
                attachNewMaterialIfEditingOneQuestion(material.id)
                if firstImportedID == nil { firstImportedID = material.id }
            } catch {
                errorMessage = "无法读取 \(url.lastPathComponent)：\(error.localizedDescription)"
                return
            }
        }
    }

    private func save() {
        guard !isSaving else { return }
        if practiceID != nil, practice == nil || (isEditingQuestion && originalQuestion == nil)
            || (editsWholePaper && originalPaperQuestions.isEmpty) {
            errorMessage = "原有练习未载入，请返回后重试。"
            return
        }
        let name = draftPracticeName.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .paper && name.isEmpty {
            errorMessage = "套卷名称不能为空。"
            return
        }
        let drafts = questionDrafts.map { question in
            guard kind == .paper, let raw = paperQuestionText[question.id] else { return question }
            let content = ShenlunPaperPasteParser.splitQuestionContent(raw)
            var draft = question
            draft.title = content.stem
            draft.instructions = content.instructions
            return draft
        }
        for (index, draft) in drafts.enumerated() {
            if let message = validationMessage(for: draft) {
                selectedQuestionID = draft.id
                compactPaperSection = .questions
                errorMessage = usesPaperEditor ? "第 \(index + 1) 题：\(message)" : message
                return
            }
        }

        let originalMaterialsByID = Dictionary(uniqueKeysWithValues: originalMaterials.map { ($0.id, $0) })
        var savedMaterials = materials
        for index in savedMaterials.indices {
            let material = savedMaterials[index]
            let hasEditedText = originalMaterialsByID[material.id]?.text != material.text
            if usesPaperEditor, material.kind == .text, material.text.allSatisfy(\.isWhitespace),
               !editsWholePaper || hasEditedText {
                selectPaperMaterial(material.id)
                errorMessage = "\(material.title)的正文为空，请补录或移除这份材料。"
                return
            }
            if material.kind == .text, material.usesIndentedParagraphs == true, !editsWholePaper || hasEditedText {
                let compact = ShenlunMaterialTextFormatter.compactParagraphs(material.text)
                if compact != material.text {
                    savedMaterials[index].text = compact
                    savedMaterials[index].versionID = UUID().uuidString
                }
            }
            if material.kind == .pdf {
                guard let pageCount = pageCounts[material.id],
                      let selected = ShenlunPDFPageSelectionPolicy.parse(pageRangeText[material.id] ?? "", pageCount: pageCount) else {
                    selectPaperMaterial(material.id)
                    errorMessage = "请为「\(material.title)」选择有效的 PDF 页码范围，例如 1-3,5。"
                    return
                }
                savedMaterials[index].selectedPDFPageIndices = selected
            }
        }

        let materialIDs = savedMaterials.map(\.id)
        let originalQuestionsByID = Dictionary(uniqueKeysWithValues: originalPaperQuestions.map { ($0.id, $0) })
        let changedMaterials = Set(savedMaterials.compactMap { material -> String? in
            guard let original = originalMaterialsByID[material.id] else { return material.id }
            return material.versionID != original.versionID || material.selectedPDFPageIndices != original.selectedPDFPageIndices
                ? material.id : nil
        })
        var scoreReviewIDs = Set<String>()
        var savedPractice = practice ?? ShenlunWorkspacePractice(
            id: draftPracticeID,
            name: kind == .single ? question.title.trimmingCharacters(in: .whitespacesAndNewlines) : name,
            kind: kind
        )
        let savedQuestions = drafts.enumerated().map { index, draft in
            var saved = draft
            if kind == .paper, !editsWholePaper || originalQuestionsByID[draft.id] == nil {
                saved.originalNumber = ""
                saved.minimumWordCount = nil
            }
            saved.materialIDs = materialIDs.filter { draft.materialIDs.contains($0) }
            saved.materialDecisionMade = draft.materialDecisionMade == true || !saved.materialIDs.isEmpty
            if editsWholePaper {
                saved.order = index
                if let original = originalQuestionsByID[saved.id] {
                    let scoringChanged = questionScoringInputsChanged(from: original, to: saved)
                        || !changedMaterials.isDisjoint(with: saved.materialIDs)
                    if scoringChanged { scoreReviewIDs.insert(saved.id) }
                    if scoringChanged || original != saved { saved.revision += 1 }
                } else {
                    saved.revision += 1
                }
            } else {
                saved.revision += 1
                if questionID == nil { saved.order = savedPractice.questionIDs.count + index }
            }
            return saved
        }
        guard let firstQuestion = savedQuestions.first else { return }
        if kind == .paper { savedPractice.name = name }
        if editsWholePaper {
            savedPractice.questionIDs = savedQuestions.map(\.id)
        } else if questionID == nil {
            savedPractice.questionIDs.append(contentsOf: savedQuestions.map(\.id))
        }
        savedPractice.materialIDs = materialIDs
        savedPractice.materialDecisionMade = savedPractice.materialDecisionMade || !materialIDs.isEmpty
            || savedQuestions.contains { $0.materialDecisionMade == true }
        savedPractice.updatedAt = .now

        isSaving = true
        defer { isSaving = false }
        errorMessage = nil
        do {
            if isCreatingPaper {
                try ShenlunWorkspaceRepository.saveNewPractice(
                    savedPractice, questions: savedQuestions, materials: savedMaterials, assets: newAssets, in: modelContext
                )
            } else if editsWholePaper, let practice {
                try ShenlunWorkspaceRepository.saveEditedPaper(
                    savedPractice, questions: savedQuestions, materials: savedMaterials,
                    assets: newAssets, original: practice, originalQuestions: originalPaperQuestions,
                    originalMaterials: originalMaterials, markingScoresFor: scoreReviewIDs,
                    deletingMaterialIDs: Array(deletingMaterialIDs), deletingAssetIDs: Array(deletingAssetIDs),
                    in: modelContext
                )
            } else {
                try ShenlunWorkspaceRepository.savePracticeAndQuestion(
                    savedPractice,
                    firstQuestion,
                    createdAt: savedPractice.createdAt,
                    materials: savedMaterials,
                    assets: newAssets,
                    markScoresForReview: scoringInputsChanged(question: firstQuestion, practice: savedPractice, materials: savedMaterials),
                    deletingMaterialIDs: Array(deletingMaterialIDs),
                    deletingAssetIDs: Array(deletingAssetIDs),
                    in: modelContext
                )
            }
            let returnQuestion = editsWholePaper ? savedQuestions.first { $0.id == initialPaperQuestionID } : nil
            onSaved(savedPractice.id, returnQuestion?.id ?? firstQuestion.id)
        } catch {
            errorMessage = "保存失败，内容仍保留在当前表单：\(error.localizedDescription)"
        }
    }

    private func validationMessage(for question: ShenlunWorkspaceQuestion) -> String? {
        if question.title.allSatisfy(\.isWhitespace) { return "题干不能为空。" }
        if let score = question.fullScore, !score.isFinite || score <= 0 { return "满分请填写大于 0 的数字。" }
        if let maximum = question.maximumWordCount, maximum <= 0 { return "字数上限必须是正整数。" }
        if kind == .single, let minimum = question.minimumWordCount {
            if minimum <= 0 { return "字数下限必须是正整数。" }
            guard let maximum = question.maximumWordCount else { return "填写字数下限时，必须同时填写字数上限。" }
            if minimum > maximum { return "字数下限不能大于字数上限。" }
        }
        return nil
    }

    private func scoringInputsChanged(
        question: ShenlunWorkspaceQuestion,
        practice savedPractice: ShenlunWorkspacePractice,
        materials: [ShenlunWorkspaceMaterial]
    ) -> Bool {
        guard let originalQuestion else { return false }
        return questionScoringInputsChanged(from: originalQuestion, to: question)
            || savedPractice.materialIDs != (practice?.materialIDs ?? [])
            || originalMaterials != materials
    }

    private func questionScoringInputsChanged(
        from originalQuestion: ShenlunWorkspaceQuestion, to question: ShenlunWorkspaceQuestion
    ) -> Bool {
        originalQuestion.title != question.title
            || originalQuestion.instructions != question.instructions
            || originalQuestion.type != question.type
            || originalQuestion.fullScore != question.fullScore
            || originalQuestion.minimumWordCount != question.minimumWordCount
            || originalQuestion.maximumWordCount != question.maximumWordCount
            || originalQuestion.referenceAnswer != question.referenceAnswer
            || originalQuestion.materialIDs != question.materialIDs
    }

    private static func formatPDFSelection(_ pages: [Int]) -> String {
        guard !pages.isEmpty else { return "" }
        let oneBased = pages.map { $0 + 1 }
        var groups: [String] = []
        var start = oneBased[0]
        var previous = start
        for value in oneBased.dropFirst() {
            if value == previous + 1 {
                previous = value
            } else {
                groups.append(start == previous ? "\(start)" : "\(start)-\(previous)")
                start = value
                previous = value
            }
        }
        groups.append(start == previous ? "\(start)" : "\(start)-\(previous)")
        return groups.joined(separator: ",")
    }
}
