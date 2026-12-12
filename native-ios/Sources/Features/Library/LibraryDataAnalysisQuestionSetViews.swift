import PhotosUI
import SwiftData
import SwiftUI

struct LibraryDataAnalysisSetList: View {
    let sets: [LibraryDataAnalysisSetSummary]
    let onOpen: (String) -> Void

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yy.MM.dd"
        return formatter
    }()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if sets.isEmpty {
                    NativeStatusCard(
                        title: "暂无套题", detail: "一套资料分析题包含一份共用材料和五道题。",
                        systemImage: "doc.on.doc", color: .secondary
                    )
                }
                ForEach(sets) { set in
                    Button { onOpen(set.id) } label: {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(set.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                if let date = set.createdAt {
                                    Text(Self.shortDateFormatter.string(from: date))
                                        .font(AppTheme.auxiliaryFont)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            Text("\(set.questionIDs.count) 道题")
                                .font(AppTheme.auxiliaryFont.weight(.medium))
                                .foregroundStyle(AppTheme.accent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-data-analysis-set-\(set.id)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 96)
        }
    }
}

struct LibraryDataAnalysisSetReader<Content: View>: View {
    let record: StoredRecord
    var reloadsOnChange = true
    let content: (LibraryDataAnalysisQuestionSet, Data) -> Content

    @State private var set: LibraryDataAnalysisQuestionSet?
    @State private var loadedPayload: Data?

    init(
        record: StoredRecord, reloadsOnChange: Bool = true,
        @ViewBuilder content: @escaping (LibraryDataAnalysisQuestionSet, Data) -> Content
    ) {
        self.record = record
        self.reloadsOnChange = reloadsOnChange
        self.content = content
    }

    var body: some View {
        Group {
            if let set, let loadedPayload {
                content(set, loadedPayload)
            } else if loadedPayload != nil {
                NativeStatusCard(title: "无法读取套题", detail: "套题材料或题目索引无法读取。", systemImage: "exclamationmark.triangle", color: .secondary)
                    .padding(14)
            } else {
                ProgressView("正在读取套题")
            }
        }
        .task(id: reloadsOnChange ? record.updatedAt : nil) {
            guard reloadsOnChange || loadedPayload == nil else { return }
            let payload = record.payload
            let decoded = await LibraryDataAnalysisSetRepository.load(payload)
            guard !Task.isCancelled else { return }
            set = decoded
            loadedPayload = payload
        }
    }
}

struct LibraryDataAnalysisSetDetail: View {
    let set: LibraryDataAnalysisQuestionSet
    let questions: [String: StoredRecord]
    let onOpenQuestion: (String) -> Void
    let onEdit: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    materialCard(availableWidth: max(1, proxy.size.width - 56))
                    questionCard
                    if set.questionIDs.count != LibraryDataAnalysisSetRepository.questionCount {
                        Text("套题题目不完整").foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("编辑套题", action: onEdit) }
        }
    }

    private func materialCard(availableWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(set.title)
                .font(.title2.weight(.semibold))
            Text("共用材料")
                .font(.headline)
            if !set.material.text.isEmpty {
                LibraryDataAnalysisMaterialText(source: set.material.text)
            }
            LibraryDataAnalysisSetImages(
                images: set.material.images, identity: set.id,
                version: set.updatedAt, availableWidth: availableWidth
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var questionCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("题目")
                .font(.headline)
                .padding(.bottom, 6)
            ForEach(Array(set.questionIDs.enumerated()), id: \.offset) { index, id in
                if let record = questions[id] {
                    Button { onOpenQuestion(id) } label: {
                        HStack(spacing: 12) {
                            Text("第 \(index + 1) 题")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(minWidth: 76, alignment: .leading)
                            Text(record.title)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-data-analysis-set-open-question-\(index + 1)")
                } else {
                    HStack(spacing: 12) {
                        Text("第 \(index + 1) 题")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(minWidth: 76, alignment: .leading)
                        Text("题目缺失")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                if index < set.questionIDs.count - 1 {
                    Divider().padding(.leading, 88)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct LibraryDataAnalysisSetImages: View {
    let images: [String]
    let identity: String
    let version: Date
    let availableWidth: CGFloat

    var body: some View {
        ForEach(Array(images.enumerated()), id: \.offset) { index, source in
            LibraryDetailImage(
                source: source,
                cacheKey: "data-analysis-set|\(identity)|\(version.timeIntervalSinceReferenceDate)|\(index)",
                availableWidth: availableWidth, widthFraction: 1
            )
        }
    }
}

struct LibraryDataAnalysisSetEditor: View {
    private struct MaterialImage: Identifiable {
        let id = UUID()
        let source: String
    }

    @Environment(\.modelContext) private var modelContext
    let source: LibraryReviewSource
    let existing: LibraryDataAnalysisQuestionSet?
    let originalPayload: Data?
    let onSaved: (String) -> Void

    @State private var title: String
    @State private var materialText: String
    @State private var materialImages: [MaterialImage]
    @State private var questions = (0..<LibraryDataAnalysisSetRepository.questionCount).map { _ in
        LibraryDataAnalysisSetQuestionDraft()
    }
    @State private var selection = 0
    @State private var photos: [PhotosPickerItem] = []
    @State private var isSaving = false
    @State private var errorMessage: String?
    private let letters = ["A", "B", "C", "D"]
    private let maxMaterialImages = 12

    init(
        source: LibraryReviewSource, existing: LibraryDataAnalysisQuestionSet? = nil,
        originalPayload: Data? = nil, onSaved: @escaping (String) -> Void
    ) {
        self.source = source
        self.existing = existing
        self.originalPayload = originalPayload
        self.onSaved = onSaved
        _title = State(initialValue: existing?.title ?? "")
        _materialText = State(initialValue: existing?.material.text ?? "")
        _materialImages = State(initialValue: (existing?.material.images ?? []).map { MaterialImage(source: $0) })
    }

    var body: some View {
        Form {
            Section("套题名称") {
                TextField("输入套题名称", text: $title)
                    .accessibilityIdentifier("library-data-analysis-set-title")
            }
            Section("共用材料") {
                ShenlunAdaptiveTextEditor(
                    text: $materialText, minimumHeight: 150, growsWithContent: false,
                    accessibilityIdentifier: "library-data-analysis-set-material", indentsFirstLine: true
                )
                    .accessibilityLabel("材料正文")
                ForEach(Array(materialImages.enumerated()), id: \.element.id) { index, image in
                    HStack(spacing: 12) {
                        LibraryDetailImage(
                            source: image.source,
                            cacheKey: "set-editor|\(image.id)",
                            availableWidth: 100, widthFraction: 1, showsFrame: false
                        )
                        Text("图片 \(index + 1)")
                        Spacer()
                        Button(role: .destructive) { materialImages.removeAll { $0.id == image.id } } label: {
                            Label("移除图片 \(index + 1)", systemImage: "trash")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if materialImages.count < maxMaterialImages {
                    PhotosPicker(selection: $photos, maxSelectionCount: maxMaterialImages - materialImages.count, matching: .images) {
                        Label("添加材料图片", systemImage: "photo.badge.plus")
                    }
                    .disabled(!photos.isEmpty)
                }
                if !photos.isEmpty { ProgressView("正在导入图片") }
            }
            if existing == nil {
                Section("题目") {
                    Picker("题号", selection: $selection) {
                        ForEach(questions.indices, id: \.self) { index in
                            Text("\(index + 1)").tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("第 \(selection + 1) 题题干")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $questions[selection].stem)
                        .frame(minHeight: 96)
                        .id(selection)
                        .accessibilityLabel("第 \(selection + 1) 题题干")
                        .accessibilityIdentifier("library-data-analysis-set-question-stem")
                    optionFields
                    answerPickers
                }
                if questions.contains(where: { !$0.hasStem }) {
                    Section {
                        let missing = questions.indices.filter { !questions[$0].hasStem }
                            .map { String($0 + 1) }.joined(separator: "、")
                        Text("待填写题干：第 \(missing) 题").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .disabled(isSaving)
        .navigationTitle(existing == nil ? "新建套题" : "编辑套题")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSaving)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : "保存", action: save)
                    .disabled(!canSave)
                    .accessibilityIdentifier("library-data-analysis-set-save")
            }
        }
        .task(id: photos) { await importPhotos() }
        .alert("套题", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var canSave: Bool {
        !isSaving && photos.isEmpty && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (!materialImages.isEmpty || !materialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && (existing != nil || questions.allSatisfy(\.hasStem))
    }

    private func answerPicker(_ label: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            Text("未填写").tag("")
            ForEach(letters, id: \.self) { Text($0).tag($0) }
        }
    }

    private var answerPickers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                answerPicker("正确答案", selection: $questions[selection].correctOption)
                    .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                answerPicker("我的选项", selection: $questions[selection].userOption)
                    .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 8) {
                answerPicker("正确答案", selection: $questions[selection].correctOption)
                answerPicker("我的选项", selection: $questions[selection].userOption)
            }
        }
    }

    private var optionFields: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    optionField(0)
                    optionField(1)
                }
                HStack(spacing: 8) {
                    optionField(2)
                    optionField(3)
                }
            }
            VStack(spacing: 8) {
                ForEach(letters.indices, id: \.self) { index in optionField(index) }
            }
        }
    }

    private func optionField(_ index: Int) -> some View {
        HStack(spacing: 8) {
            Text(letters[index])
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("选项文字", text: $questions[selection].options[index])
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 166, minHeight: 40)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
        }
        .accessibilityIdentifier("library-data-analysis-set-option-\(letters[index])")
    }

    private func importPhotos() async {
        let items = photos
        guard !items.isEmpty else { return }
        var imported: [MaterialImage] = []
        for item in items {
            guard !Task.isCancelled else { return }
            if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty {
                let mime = item.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                let encoded = await Task.detached { data.base64EncodedString() }.value
                imported.append(MaterialImage(source: "data:\(mime);base64,\(encoded)"))
            }
        }
        guard !Task.isCancelled else { return }
        materialImages.append(contentsOf: imported.prefix(maxMaterialImages - materialImages.count))
        photos = []
        if imported.count < items.count { errorMessage = "部分材料图片未能导入，请重新选择。" }
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        let material = LibraryDataAnalysisSetMaterial(text: materialText, images: materialImages.map(\.source))
        Task { @MainActor in
            defer { isSaving = false }
            do {
                if let existing, let originalPayload {
                    try await LibraryDataAnalysisSetRepository.update(
                        existing, title: title, material: material, expectedPayload: originalPayload, context: modelContext
                    )
                    onSaved(existing.id)
                } else {
                    let id = try await LibraryDataAnalysisSetRepository.create(
                        title: title, material: material, source: source, questions: questions, context: modelContext
                    )
                    onSaved(id)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
