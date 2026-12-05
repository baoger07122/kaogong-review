import CryptoKit
import PDFKit
import PencilKit
import SwiftData
import SwiftUI
import UIKit

private enum ShenlunReviewSection: String, CaseIterable, Identifiable {
    case answer
    case review
    case history
    var id: String { rawValue }
    var title: String {
        switch self {
        case .answer: "对照答案"
        case .review: "本次复盘"
        case .history: "作答历史"
        }
    }
}

private struct ShenlunQuestionReadingLocation: Codable {
    var materialID: String?
    var pageIndex: Int
}

private enum ShenlunLayerNameTarget: Equatable {
    case new
    case existing(String)

    var title: String { self == .new ? "新建图层" : "重命名图层" }
}

private struct ShenlunDoubtTarget: Identifiable {
    let doubt: ShenlunWorkspaceDoubt
    let reviewAttemptID: String?
    let isNew: Bool

    var id: String { doubt.id }
}

struct ShenlunPracticeDetailView: View {
    private struct CompletedAnswerEdit {
        let originalText: String
        var text: String

        var canSave: Bool {
            text != originalText && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("native.shenlun.completed-answer.grid") private var showsCompletedAnswerGrid = true
    @State private var ink = ShenlunPageInk()
    @StateObject private var reviewNoteEditorSession = NativeRichTextEditorSession()

    let practice: ShenlunWorkspacePractice
    let onEditQuestion: (String) -> Void
    let onAddQuestion: () -> Void
    let onEditPaper: (String?) -> Void
    let onPracticeChanged: () -> Void

    @State private var questions: [ShenlunWorkspaceQuestion] = []
    @State private var materials: [ShenlunWorkspaceMaterial] = []
    @State private var histories: [String: ShenlunWorkspaceAttemptHistory] = [:]
    @State private var questionID: String?
    @State private var reviewAttemptID: String?
    @State private var previousReviewAttemptID: String?
    @State private var reviewDraft = ShenlunWorkspaceReviewDraft()
    @State private var reviewSaved = false
    @State private var reviewNoteSessionID = UUID()
    @State private var expandedReviewDoubtID: String?
    @State private var isEditingScore = false
    @State private var showsHistoryFromAnswer = false
    @State private var showsBackfill = false
    @State private var backfillDate = Date.now
    @State private var backfillAnswer = ""
    @State private var selectedMaterialID: String?
    @State private var pageIndex = 0
    @State private var zoomFraction: CGFloat = 1.2
    @State private var zoomRequest: ShenlunReaderZoomRequest?
    @State private var zoomActivity = 0
    @State private var showsZoomControl = ProcessInfo.processInfo.arguments.contains("--shenlun-reader-zoom-ui-test")
    @State private var showsZoomMenu = false
    @State private var answerText = ""
    @State private var referenceAnswerDraft = ""
    @State private var answerFocusRequest: UUID?
    @State private var completedAnswerEdits: [String: CompletedAnswerEdit] = [:]
    @State private var completedAnswerFocusRequest: UUID?
    @State private var showsAnswerPaper = false
    @State private var readingFocusRequest: UUID?
    @State private var workFocusRequest: UUID?
    @State private var isEditingReferenceAnswer = false
    @State private var selectedReviewSection: ShenlunReviewSection = .answer
    @State private var showsDrawingTools = true
    @State private var isDoodling = false
    @State private var isClosingDoodle = false
    @State private var loadedDrawingKey: String?
    @State private var loadedAssetPageID: String?
    @State private var drawingPreviews: [String: UIImage] = [:]
    @State private var assetImage: UIImage?
    @State private var pageAspect: CGFloat = 612 / 866
    @State private var textPaperLayout: ShenlunWorkspacePaperLayout?
    @State private var requirementsPaperLayout: ShenlunWorkspacePaperLayout?
    @State private var requirementsAnnotation: ShenlunWorkspaceMaterial?
    @State private var readingLocations: [String: ShenlunQuestionReadingLocation] = [:]
    @State private var errorMessage: String?
    @State private var isShowingLayerMenu = false
    @State private var layerNameTarget: ShenlunLayerNameTarget?
    @State private var layerName = ""
    @State private var layerNameError: String?
    @State private var isSavingLayerName = false
    @State private var doubtEditorTarget: ShenlunDoubtTarget?
    @State private var doubtToDelete: ShenlunDoubtTarget?
    @State private var doubtText = ""
    @State private var answerPaperIndex = 0
    @State private var didLoad = false

    init(
        practice: ShenlunWorkspacePractice,
        selectedQuestionID: String?,
        onEditQuestion: @escaping (String) -> Void,
        onAddQuestion: @escaping () -> Void,
        onEditPaper: @escaping (String?) -> Void,
        onPracticeChanged: @escaping () -> Void
    ) {
        self.practice = practice
        self.onEditQuestion = onEditQuestion
        self.onAddQuestion = onAddQuestion
        self.onEditPaper = onEditPaper
        self.onPracticeChanged = onPracticeChanged
        _questionID = State(initialValue: selectedQuestionID ?? practice.questionIDs.first)
    }

    private var currentQuestion: ShenlunWorkspaceQuestion? {
        questions.first { $0.id == questionID }
    }

    private var currentQuestionIndex: Int? {
        guard let questionID else { return nil }
        return questions.firstIndex { $0.id == questionID }
    }

    private var currentHistory: ShenlunWorkspaceAttemptHistory? {
        questionID.flatMap { histories[$0] }
    }

    private var reviewAnswer: ShenlunWorkspaceAnswer? {
        currentHistory?.completed.first { $0.id == reviewAttemptID }
    }

    private var canReturnToReview: Bool { currentHistory?.completed.isEmpty == false }

    private var hasAnswerDraft: Bool {
        guard let draft = currentHistory?.draft else { return false }
        return !draft.answerText.isEmpty || !draft.doubts.isEmpty
    }

    private var currentMaterial: ShenlunWorkspaceMaterial? {
        selectedMaterialID.flatMap { id in materials.first { $0.id == id } }
    }

    private var currentQuestionMaterials: [ShenlunWorkspaceMaterial] {
        let linkedIDs = Set(currentQuestion?.materialIDs ?? [])
        return materials.filter { linkedIDs.contains($0.id) }.sorted { $0.order < $1.order }
    }

    private var didDecideCurrentQuestionMaterials: Bool {
        currentQuestion?.materialDecisionMade ?? practice.materialDecisionMade
    }

    private var activeLayer: ShenlunWorkspaceLayer? {
        guard let drawingMaterial, let activeLayerID = drawingMaterial.activeLayerID else { return nil }
        return drawingMaterial.layers.first { $0.id == activeLayerID }
    }

    private var isRequirementsPage: Bool { selectedMaterialID == nil }
    private var drawingMaterial: ShenlunWorkspaceMaterial? { isRequirementsPage ? requirementsAnnotation : currentMaterial }
    private var isTextPage: Bool { isRequirementsPage || currentMaterial?.kind == .text }

    private var leftPageCount: Int {
        if isRequirementsPage { return max(1, requirementsPaperLayout?.pages.count ?? 1) }
        guard let currentMaterial else { return 1 }
        switch currentMaterial.kind {
        case .text: return max(1, textPaperLayout?.pages.count ?? 1)
        case .pdf: return max(1, currentMaterial.selectedPDFPageIndices.count)
        case .image: return 1
        }
    }

    private var drawingPageID: String {
        return "\(drawingMaterial?.id ?? "missing")|\(drawingMaterial?.versionID ?? "missing")|\(sourcePageIndex)"
    }

    private var drawingLoadKey: String { "\(didLoad)|\(drawingPageID)|\(activeLayer?.id ?? "none")" }
    private var pencilController: PencilDrawingController { ink.controller }
    private var answerDraftTaskKey: String { "\(didLoad)|\(questionID ?? "")|\(reviewAttemptID ?? "")|\(answerText)" }
    private var readingLocationDefaultsKey: String { "native.shenlun.reader.\(practice.id)" }

    private var sourcePageIndex: Int {
        guard let currentMaterial, currentMaterial.kind == .pdf,
              currentMaterial.selectedPDFPageIndices.indices.contains(pageIndex) else { return pageIndex }
        return currentMaterial.selectedPDFPageIndices[pageIndex]
    }

    private var paperSize: CGSize {
        let textPaper = ShenlunWorkspacePaperLayout.paperSize
        guard !isTextPage, currentMaterial != nil else { return textPaper }
        let aspect = pageAspect.isFinite && pageAspect > 0 ? pageAspect : textPaper.width / textPaper.height
        return CGSize(width: textPaper.width, height: textPaper.width / aspect)
    }

    private var answerProjection: ShenlunAnswerGridProjection {
        ShenlunAnswerGridLayout.project(answerText: answerText, maximumWordCount: currentQuestion?.maximumWordCount)
    }

    var body: some View {
        GeometryReader { proxy in
            let dualPane = proxy.size.width >= 680
            let available = max(0, proxy.size.width - 1)
            let paneWidth = available / 2
            let readerWidth = dualPane ? paneWidth : proxy.size.width
            VStack(spacing: 0) {
                if dualPane {
                    HStack(spacing: 0) {
                        leftPane(width: readerWidth).frame(width: paneWidth)
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                        rightPane.frame(width: paneWidth).frame(maxHeight: .infinity)
                    }
                } else {
                    ScrollViewReader { scroll in
                        VStack(spacing: 0) {
                            HStack(spacing: 20) {
                                Button("材料与要求") { scroll.scrollTo("shenlun-reading-pane", anchor: .top) }
                                Button(reviewAnswer == nil ? "疑惑与作答" : "答案与复盘") { scroll.scrollTo("shenlun-answer-pane", anchor: .top) }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            ScrollView {
                                VStack(spacing: 12) {
                                    leftPane(width: readerWidth)
                                        .frame(height: 390)
                                        .id("shenlun-reading-pane")
                                    rightPane
                                        .frame(minHeight: 540)
                                        .id("shenlun-answer-pane")
                                }
                                .padding(.bottom, 16)
                            }
                        }
                        .onChange(of: answerFocusRequest, initial: true) { _, request in
                            if request != nil { scroll.scrollTo("shenlun-answer-pane", anchor: .top) }
                        }
                        .onChange(of: readingFocusRequest) { _, _ in
                            scroll.scrollTo("shenlun-reading-pane", anchor: .top)
                        }
                        .onChange(of: workFocusRequest) { _, _ in
                            scroll.scrollTo("shenlun-answer-pane", anchor: .top)
                        }
                    }
                }
            }
            .background(Color.white)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    practiceActionsMenu
                }
                .documentToolbarBackground()
            }
            .overlay(alignment: .bottom) {
                ShenlunInkSettingsOverlay(controller: pencilController, active: isDoodling)
            }
        }
        .background(Color.white)
        .navigationTitle(practice.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $doubtEditorTarget) { target in doubtEditorSheet(for: target) }
        .sheet(isPresented: $showsBackfill) { backfillSheet }
        .alert("申论工作区", isPresented: Binding(
            get: { errorMessage != nil && !showsBackfill && doubtEditorTarget == nil && doubtToDelete == nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("删除这条疑惑？", isPresented: Binding(
            get: { doubtToDelete != nil },
            set: { if !$0 { doubtToDelete = nil } }
        ), presenting: doubtToDelete) { target in
            Button("取消", role: .cancel) { doubtToDelete = nil }
            Button("删除", role: .destructive) {
                finishKeyboardInput()
                doubtToDelete = nil
                _ = applyDoubtChange(target, body: nil)
            }
        } message: { _ in
            Text("删除后无法恢复。")
        }
        .onChange(of: isShowingLayerMenu) { _, shown in
            if !shown { cancelLayerNameEntry() }
        }
        .onChange(of: selectedMaterialID) { _, _ in
            isShowingLayerMenu = false
            cancelLayerNameEntry()
        }
        .task { loadInitialData() }
        .task(id: drawingLoadKey) { await loadPageAssetsAndDrawings() }
        .task(id: answerDraftTaskKey) {
            guard didLoad, questionID != nil, reviewAttemptID == nil else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard !Task.isCancelled else { return }
            persistAnswerDraft()
        }
        .task(id: reviewDraft) {
            guard didLoad, reviewAttemptID != nil else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard !Task.isCancelled else { return }
            persistReviewDraft()
        }
        .onDisappear {
            persistDrawingOnExit(leaving: true)
            persistWorkInProgress()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                persistDrawingOnExit(leaving: false)
                persistWorkInProgress()
            }
        }
        .onChange(of: currentMaterial?.versionID) { _, _ in refreshTextPaperLayout() }
        .onChange(of: isTextPage) { _, text in
            zoomFraction = text ? 1.2 : 1
            zoomRequest = nil
        }
    }

    private var canOpenDoodling: Bool {
        loadedDrawingKey == drawingLoadKey && activeLayer?.isVisible == true && drawingMaterial?.showAllLayers == true
    }

    private var practiceActionsMenu: some View {
        Menu {
            if let currentQuestion {
                Button {
                    commitDrawingBeforeTransition { onEditQuestion(currentQuestion.id) }
                } label: { Label("编辑题目", systemImage: "pencil") }
            }
            if practice.kind == .paper {
                Button(action: editCurrentPaper) { Label("编辑套卷", systemImage: "doc.on.doc") }
                    .accessibilityIdentifier("shenlun-edit-paper")
                Button {
                    commitDrawingBeforeTransition(onAddQuestion)
                } label: { Label("添加题目", systemImage: "plus") }
            }
            Button {
                selectMaterial(nil)
            } label: { Label("查看作答要求", systemImage: "doc.text") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 36, height: 44)
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("shenlun-more-actions")
    }

    private var drawingToolbar: some View {
        NativePencilDrawingToolbar(
            controller: pencilController,
            toolsEnabled: canOpenDoodling && !isClosingDoodle,
            isClosing: isClosingDoodle,
            closeIdentifier: "shenlun-doodle-close",
            closeLabel: "收起涂鸦工具",
            waitsForCloseFeedback: false,
            onActivate: isDoodling ? nil : openDoodling,
            onClose: closeDoodling
        ) {
            EmptyView()
        }
    }

    private func leftPane(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            readerHeader(drawingToolsFitInline: width >= 440)
            if currentQuestionMaterials.isEmpty && !didDecideCurrentQuestionMaterials {
                Label("尚未设置给定材料", systemImage: "info.circle")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
            } else if currentQuestionMaterials.isEmpty && didDecideCurrentQuestionMaterials {
                Text("此题已明确设置为无需材料")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 8)
            }
            materialZoomViewport
                .background(Color(red: 0.95, green: 0.96, blue: 0.97))
            leftPaperControls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.95, green: 0.96, blue: 0.97))
    }

    private var materialZoomViewport: some View {
        ShenlunMaterialZoomReader(
            paper: paperViewport,
            paperSize: paperSize,
            pageID: drawingPageID,
            isDrawing: isDoodling,
            initialFraction: isTextPage ? 1.2 : 1,
            textTop: isTextPage ? ShenlunWorkspacePaperLayout.textOrigin.y : nil,
            request: zoomRequest,
            onInteraction: showReaderZoom
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAction(named: Text("纸面缩放")) {
            showsZoomControl = true
            showsZoomMenu = true
        }
        .overlay(alignment: .topLeading) {
            if showsZoomControl || showsZoomMenu {
                readerZoomButton.padding(8)
            }
        }
        .task(id: zoomActivity) {
            guard showsZoomControl, !showsZoomMenu,
                  !ProcessInfo.processInfo.arguments.contains("--shenlun-reader-zoom-ui-test") else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if !showsZoomMenu { showsZoomControl = false }
        }
        .onChange(of: showsZoomMenu) { _, isOpen in
            if !isOpen { zoomActivity += 1 }
        }
    }

    private var readerZoomButton: some View {
        Button {
            showsZoomMenu = true
        } label: {
            Text("\(Int((zoomFraction * 100).rounded()))%")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("纸面缩放")
        .accessibilityValue("\(Int((zoomFraction * 100).rounded()))%")
        .accessibilityIdentifier("shenlun-reader-zoom")
        .popover(isPresented: $showsZoomMenu, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Button("适应宽度") { selectReaderZoom(100) }
                    .frame(minHeight: 44, alignment: .leading)
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 250, 300], id: \.self) { percentage in
                    Button("\(percentage)%") { selectReaderZoom(percentage) }
                        .frame(minHeight: 36, alignment: .leading)
                }
            }
            .font(.system(size: 14))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func showReaderZoom(_ fraction: CGFloat) {
        guard fraction.isFinite else { return }
        zoomRequest = nil
        zoomFraction = min(3, max(0.5, fraction))
        showsZoomControl = true
        zoomActivity += 1
    }

    private func selectReaderZoom(_ percentage: Int) {
        let fraction = CGFloat(percentage) / 100
        showReaderZoom(fraction)
        zoomRequest = ShenlunReaderZoomRequest(fraction: fraction)
        showsZoomMenu = false
    }

    private var materialSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(currentQuestionMaterials) { material in
                    materialTab(material)
                }
                Button {
                    selectMaterial(nil)
                } label: {
                    tabLabel("作答要求", isSelected: isRequirementsPage)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shenlun-requirements-tab")
            }
            .padding(.horizontal, 14)
        }
    }

    private func readerHeader(drawingToolsFitInline: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                materialSelector
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !showsDrawingTools {
                    Button { showsDrawingTools = true } label: {
                        Image(systemName: "pencil.and.scribble")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 36, height: 44)
                    }
                    .buttonStyle(NativeToolbarPressStyle(highlightDiameter: 30))
                    .accessibilityLabel("展开涂鸦工具")
                    .accessibilityIdentifier("shenlun-doodle-open")
                } else if drawingToolsFitInline {
                    drawingToolbar.fixedSize(horizontal: true, vertical: false)
                }
                Button { isShowingLayerMenu.toggle() } label: {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 36, height: 44)
                }
                .buttonStyle(NativeToolbarPressStyle(highlightDiameter: 30))
                .foregroundStyle(AppTheme.accent)
                .disabled(drawingMaterial == nil)
                .accessibilityLabel("批注图层")
                .accessibilityIdentifier("shenlun-doodle-layers")
                .popover(isPresented: $isShowingLayerMenu) {
                    layerPopover.presentationCompactAdaptation(.popover)
                }
            }
            .frame(height: 50)
            .padding(.trailing, 10)
            if showsDrawingTools && !drawingToolsFitInline {
                drawingToolbar
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
        .background(Color.white)
    }

    private func materialTab(_ material: ShenlunWorkspaceMaterial) -> some View {
        Button { selectMaterial(material.id) } label: {
            tabLabel(material.title.isEmpty ? "材料 \(material.order + 1)" : material.title,
                     isSelected: selectedMaterialID == material.id)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shenlun-material-tab-\(material.id)")
    }

    private func tabLabel(_ text: String, isSelected: Bool) -> some View {
        VStack(spacing: 7) {
            Text(text).font(.system(size: 13, weight: isSelected ? .semibold : .regular)).lineLimit(1)
            Capsule().fill(isSelected ? AppTheme.accent : .clear).frame(height: 2)
        }
        .foregroundStyle(isSelected ? AppTheme.accent : Color.primary)
        .frame(height: 50)
    }

    private var paperViewport: some View {
        let size = paperSize
        return ZStack(alignment: .topLeading) {
            pageSurface
                .frame(width: size.width, height: size.height)

            ForEach(visibleDrawingLayerIDs, id: \.self) { layerID in
                if loadedDrawingKey == drawingLoadKey, let preview = drawingPreviews[layerID],
                   !(isDoodling && activeLayer?.id == layerID) {
                    Image(uiImage: preview)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                        .accessibilityLabel("批注笔迹")
                        .accessibilityIdentifier("shenlun-annotation-preview-\(layerID)")
                }
            }

            if canOpenDoodling, let drawingMaterial, let activeLayer {
                ShenlunPageInkCanvas(ink: ink, active: isDoodling, height: size.height, onChange: scheduleDrawingSave)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(isDoodling && !isClosingDoodle)
                .accessibilityIdentifier("shenlun-page-drawing-\(drawingMaterial.id)-\(activeLayer.id)")
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shenlun-material-paper")
    }

    @ViewBuilder private var pageSurface: some View {
        if isRequirementsPage {
            paperPage(textPage(from: requirementsPaperLayout?.pages ?? []))
        } else if currentMaterial?.kind == .text {
            paperPage(textPage(from: textPaperLayout?.pages ?? []))
        } else if currentMaterial != nil {
            ZStack {
                Color.white
                if let assetImage {
                    Image(uiImage: assetImage).resizable().scaledToFit()
                } else if let errorMessage {
                    Text(errorMessage).font(.system(size: 13)).foregroundStyle(.secondary).padding(20)
                } else {
                    ProgressView()
                }
            }
        } else {
            paperPage(NSAttributedString(string: "尚未选择材料。"))
        }
    }

    private func textPage(from pages: [NSAttributedString]) -> NSAttributedString {
        if pages.indices.contains(pageIndex) { return pages[pageIndex] }
        return pages.first ?? NSAttributedString(string: "")
    }

    private func paperPage(_ attributedText: NSAttributedString) -> some View {
        let paper = ShenlunWorkspacePaperLayout.paperSize
        let text = ShenlunWorkspacePaperLayout.textSize
        let origin = ShenlunWorkspacePaperLayout.textOrigin
        return ZStack(alignment: .topLeading) {
            Color.white
            ShenlunWorkspaceTextPaperPage(text: attributedText)
                .frame(width: text.width, height: text.height)
                .padding(.leading, origin.x)
                .padding(.top, origin.y)
                .allowsHitTesting(!isDoodling)
        }
        .frame(width: paper.width, height: paper.height)
        .overlay { Rectangle().stroke(Color.primary.opacity(0.07), lineWidth: 0.6) }
        .accessibilityIdentifier("shenlun-readable-material")
    }
    private var leftPaperControls: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button { changePage(to: pageIndex - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 44)
                }
                .disabled(pageIndex <= 0)
                .accessibilityLabel("上一页材料")
                Text("\(min(pageIndex + 1, leftPageCount))/\(leftPageCount) 页")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                Button { changePage(to: pageIndex + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 44)
                }
                .disabled(pageIndex + 1 >= leftPageCount)
                .accessibilityLabel("下一页材料")
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .background(Color.white)
    }

    private var rightPane: some View {
        VStack(spacing: 0) {
            if questions.count > 1, let index = currentQuestionIndex {
                questionNavigationBar(index: index)
                Divider()
            }
            if let currentQuestion {
                if showsHistoryFromAnswer {
                    ScrollView {
                        historySection
                            .padding(12)
                    }
                } else if let reviewAnswer {
                    completedReview(for: currentQuestion, answer: reviewAnswer)
                } else {
                    answerInput(for: currentQuestion)
                }
            } else {
                ContentUnavailableView("尚无题目", systemImage: "doc.text", description: Text("请先录入题干和作答要求。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(red: 0.96, green: 0.97, blue: 0.98))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func questionNavigationBar(index: Int) -> some View {
        HStack(spacing: 10) {
            Text("题目")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                Button {
                    if index > 0 { selectQuestion(questions[index - 1].id) }
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(index == 0)
                .accessibilityLabel("上一题")
                Menu {
                    ForEach(questions) { question in
                        Button {
                            selectQuestion(question.id)
                        } label: {
                            Text("\(question.order + 1) · \(question.type.title) · \(question.title.prefix(28))")
                        }
                    }
                } label: {
                    Text("\(index + 1)/\(questions.count)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .frame(minWidth: 52, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("选择题目序号")
                .accessibilityValue("第 \(index + 1) 题，共 \(questions.count) 题")
                Button {
                    if index + 1 < questions.count { selectQuestion(questions[index + 1].id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(index + 1 >= questions.count)
                .accessibilityLabel("下一题")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color.white)
        .accessibilityIdentifier("shenlun-question-navigation")
    }

    private func answerInput(for question: ShenlunWorkspaceQuestion) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        answerPaperSection(for: question)
                            .id("shenlun-answer-paper-start")
                        doubtsSection
                    }
                    .padding(12)
                }
                .accessibilityIdentifier("shenlun-active-answer-scroll")
                .onChange(of: answerFocusRequest, initial: true) { _, request in
                    if request != nil { scroll.scrollTo("shenlun-answer-paper-start", anchor: .top) }
                }
                .onChange(of: question.id) { _, _ in
                    scroll.scrollTo("shenlun-answer-paper-start", anchor: .top)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    answerNavigation
                    Spacer(minLength: 8)
                    completeAnswerButton
                }
                VStack(alignment: .trailing, spacing: 0) {
                    answerNavigation
                    completeAnswerButton
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white)
        }
    }

    private var answerNavigation: some View {
        HStack(spacing: 12) {
            if canReturnToReview {
                Button("返回上次复盘", action: returnToPreviousReview)
            }
            Button("作答历史") {
                finishKeyboardInput()
                guard persistAnswerDraft() else { return }
                collapseAnswerPaper()
                showsHistoryFromAnswer = true
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(AppTheme.accent)
        .frame(minHeight: 44)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var completeAnswerButton: some View {
        Button("完成作答", action: completeAnswer)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(AppTheme.accent, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("shenlun-complete-answer")
    }

    private func answerPaperSection(for question: ShenlunWorkspaceQuestion) -> some View {
        let projection = answerProjection
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("答题纸").font(.system(size: 13, weight: .medium))
                Button {
                    if showsAnswerPaper { collapseAnswerPaper() }
                    else { showsAnswerPaper = true }
                } label: {
                    Label(showsAnswerPaper ? "收起" : "展开", systemImage: showsAnswerPaper ? "chevron.up" : "chevron.down")
                        .labelStyle(.titleAndIcon)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(minHeight: 44)
                .accessibilityLabel(showsAnswerPaper ? "收起答题纸" : "展开答题纸")
                .accessibilityIdentifier("shenlun-toggle-answer-paper")
                Spacer(minLength: 4)
                Group {
                    if projection.isGridEnabled {
                        gridCount(projection)
                    } else {
                        Text("\(answerText.count) 字")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            if showsAnswerPaper {
                if let answerFocusRequest {
                    ShenlunCommittedTextEditor(
                        text: $answerText,
                        accessibilityIdentifier: "shenlun-answer-text",
                        focusRequest: answerFocusRequest
                    )
                    .frame(minHeight: question.maximumWordCount == nil ? 220 : 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Button("键入", action: beginAnswerEditing)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("shenlun-type-answer")
                }
                if projection.isGridEnabled {
                    answerGridPaper(
                        projection, minimumWordCount: practice.kind == .single ? question.minimumWordCount : nil,
                        onEdit: beginAnswerEditing
                    )
                    gridOverflow(projection)
                } else if answerFocusRequest == nil && !answerText.isEmpty {
                    Text(answerText)
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func beginAnswerEditing() {
        showsAnswerPaper = true
        answerFocusRequest = UUID()
    }

    private func collapseAnswerPaper() {
        if answerFocusRequest != nil { finishKeyboardInput() }
        answerFocusRequest = nil
        showsAnswerPaper = false
    }

    private func gridCount(_ projection: ShenlunAnswerGridProjection) -> some View {
        Text("\(projection.occupiedCount)/\(projection.visibleCellCount) 格")
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(projection.overflowCount > 0 ? AppTheme.danger : .secondary)
    }

    @ViewBuilder
    private func gridOverflow(_ projection: ShenlunAnswerGridProjection) -> some View {
        if projection.overflowCount > 0 {
            Text("超出答题纸 \(projection.overflowCount) 格，原文完整保留。")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.danger)
        }
    }

    private func answerGridPaper(
        _ projection: ShenlunAnswerGridProjection,
        minimumWordCount: Int?,
        onEdit: (() -> Void)? = nil
    ) -> some View {
        let sheetCount = projection.sheetCount
        let sheet = min(answerPaperIndex, max(0, sheetCount - 1))
        let gridCells = projection.gridCellCount(on: sheet)
        return VStack(spacing: 8) {
            if let maximum = projection.maximumCount {
                Text(projection.isReview ? "题目上限 \(maximum) 字" : "题目上限 \(maximum) 字 · 备用 \(projection.visibleCellCount - maximum) 格")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if sheetCount > 1 {
                HStack {
                    Text("\(sheet + 1)/\(sheetCount) 张").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button { answerPaperIndex = max(0, answerPaperIndex - 1) } label: { Image(systemName: "chevron.left") }.disabled(sheet <= 0)
                    Button { answerPaperIndex = min(sheetCount - 1, answerPaperIndex + 1) } label: { Image(systemName: "chevron.right") }.disabled(sheet + 1 >= sheetCount)
                }
                .buttonStyle(.plain)
            }
            let grid = GeometryReader { geometry in
                let cell = max(5, geometry.size.width / 25)
                let rows = projection.rowCount(on: sheet)
                Canvas { context, _ in
                    let spacing = cell * 0.42
                    let cellsOnLastRow = gridCells % 25 == 0 ? 25 : gridCells % 25
                    for row in 0..<rows {
                        let rowCount = row == rows - 1 ? cellsOnLastRow : 25
                        for column in 0..<rowCount {
                            let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * (cell + spacing), width: cell - 1, height: cell - 1)
                            context.stroke(Path(rect), with: .color(Color(red: 0.71, green: 0.50, blue: 0.51).opacity(0.68)), lineWidth: column == 24 ? 1.1 : 0.65)
                        }
                    }
                    for item in projection.visibleCells(on: sheet) {
                        guard !item.character.allSatisfy(\.isWhitespace) else { continue }
                        let x = CGFloat(item.column) * cell
                        let y = CGFloat(item.row) * (cell + spacing)
                        let value = item.sharesCellWithFullStop ? item.character + "。" : item.character
                        let text = Text(value).font(.system(size: cell * 0.72, weight: .regular, design: .serif)).foregroundColor(.primary)
                        let center = CGPoint(x: x + (cell - 1) / 2, y: y + (cell - 1) / 2)
                        if value.count == 1 {
                            context.draw(text, at: center)
                        } else {
                            let resolved = context.resolve(text)
                            let width = resolved.measure(in: CGSize(
                                width: CGFloat.greatestFiniteMagnitude,
                                height: CGFloat.greatestFiniteMagnitude
                            )).width
                            var fitted = context
                            fitted.translateBy(x: center.x, y: center.y)
                            fitted.scaleBy(x: min(1, (cell - 2) / max(width, 1)), y: 1)
                            fitted.draw(resolved, at: .zero)
                        }
                    }
                    for mark in projection.markers(on: sheet, minimumWordCount: minimumWordCount) {
                        let row = ((mark - 1) % 600) / 25
                        let column = (mark - 1) % 25
                        let label = Text(String(mark)).font(.system(size: max(6, cell * 0.28), weight: .medium).monospacedDigit()).foregroundColor(Color(red: 0.58, green: 0.26, blue: 0.29))
                        context.draw(label, at: CGPoint(x: CGFloat(column + 1) * cell - 2, y: CGFloat(row) * (cell + spacing) + cell), anchor: .topTrailing)
                    }
                }
                .frame(height: CGFloat(rows) * (cell * 1.42) + 14)
            }
            .aspectRatio(25 / (CGFloat(max(1, projection.rowCount(on: sheet))) * 1.42 + 1.25), contentMode: .fit)
            .padding(10)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06), lineWidth: 0.7) }
            .contentShape(Rectangle())
            if let onEdit {
                grid.onTapGesture(perform: onEdit)
                    .accessibilityLabel("红格答题纸")
                    .accessibilityIdentifier("shenlun-answer-grid")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onEdit() }
            } else {
                grid.accessibilityLabel("作答格子纸")
            }
        }
    }

    private var doubtsSection: some View {
        compactDoubts(currentHistory?.draft?.doubts ?? [], isReview: false)
            .accessibilityIdentifier("shenlun-active-doubts")
    }

    private func compactDoubts(_ doubts: [ShenlunWorkspaceDoubt], isReview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("疑惑")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if !doubts.isEmpty {
                    Text("\(doubts.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button { openDoubtEditor() } label: {
                    Label("记疑惑", systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
            }
            .padding(.horizontal, 12)
            if doubts.isEmpty {
                Text("还没有记录疑惑")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
            ForEach(Array(doubts.enumerated()), id: \.element.id) { index, doubt in
                Divider().padding(.horizontal, 12)
                doubtRow(doubt, number: index + 1, isReview: isReview)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func doubtRow(_ doubt: ShenlunWorkspaceDoubt, number: Int, isReview: Bool) -> some View {
        let isExpanded = isReview && expandedReviewDoubtID == doubt.id
        let conclusion = (doubt.conclusion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .top, spacing: 8) {
            Text("\(number)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isExpanded ? AppTheme.accent : Color.secondary)
                .frame(width: 19, alignment: .leading)
                .padding(.top, 2)
                .accessibilityLabel("疑惑 \(number)")
            VStack(alignment: .leading, spacing: 3) {
                Text(doubt.body)
                    .font(.system(size: 15, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let anchor = doubtAnchor(doubt) {
                        Button(anchor) { goToDoubtAnchor(doubt) }
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                            .lineLimit(1)
                            .frame(minHeight: 24)
                    }
                    if isReview && !isExpanded && !conclusion.isEmpty {
                        Text(conclusion).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .font(.system(size: 12))
                if isExpanded {
                    let draft = reviewDoubtBinding(for: doubt)
                    TextField("记录这条疑惑的结论", text: Binding(
                        get: { draft.wrappedValue.conclusion ?? "" },
                        set: { draft.wrappedValue.conclusion = $0 }
                    ), axis: .vertical)
                        .font(.system(size: 14))
                        .textFieldStyle(.roundedBorder)
                        .padding(.top, 4)
                        .accessibilityIdentifier("shenlun-doubt-conclusion-\(doubt.id)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isReview {
                Button(isExpanded ? "收起" : (conclusion.isEmpty ? "写结论" : "编辑结论")) {
                    if isExpanded { finishKeyboardInput() }
                    expandedReviewDoubtID = isExpanded ? nil : doubt.id
                }
                .font(.system(size: 12, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 44, alignment: .top)
                .padding(.top, 2)
                .contentShape(Rectangle())
            }
            doubtActions(doubt, number: number)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isExpanded ? AppTheme.accent.opacity(0.065) : Color.clear)
    }

    private func doubtActions(_ doubt: ShenlunWorkspaceDoubt, number: Int) -> some View {
        Menu {
            Button { openDoubtEditor(for: doubt) } label: { Label("编辑疑惑", systemImage: "pencil") }
            Button(role: .destructive) {
                doubtToDelete = ShenlunDoubtTarget(doubt: doubt, reviewAttemptID: reviewAttemptID, isNew: false)
            } label: { Label("删除疑惑", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .padding(.top, 4)
                .frame(width: 44, height: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .foregroundStyle(AppTheme.accent)
        .accessibilityLabel("疑惑 \(number) 的操作")
        .accessibilityIdentifier("shenlun-doubt-actions-\(doubt.id)")
    }

    private func doubtAnchor(_ doubt: ShenlunWorkspaceDoubt) -> String? {
        guard let page = doubt.pageIndex else { return nil }
        let title = doubt.materialTitle ?? doubt.materialID.map { id in
            materials.first { $0.id == id }?.title ?? "材料"
        } ?? "作答要求"
        return "\(title) · 第 \(page + 1) 页"
    }

    private func completedReview(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(ShenlunReviewSection.allCases) { section in
                    Button(section.title) {
                        guard section != selectedReviewSection, persistWorkInProgress() else { return }
                        if section != .answer && isEditingReferenceAnswer {
                            guard saveReferenceAnswer() else { return }
                        }
                        if section != .answer {
                            isEditingScore = false
                            completedAnswerFocusRequest = nil
                        }
                        selectedReviewSection = section
                    }
                    .font(.system(size: 13, weight: selectedReviewSection == section ? .semibold : .regular))
                    .foregroundStyle(selectedReviewSection == section ? AppTheme.accent : .secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(selectedReviewSection == section ? AppTheme.accent : .clear).frame(height: 2)
                    }
                    .accessibilityAddTraits(selectedReviewSection == section ? .isSelected : [])
                    .accessibilityIdentifier("shenlun-review-section-\(section.rawValue)")
                }
            }
            .padding(.horizontal, 9)
            .background(Color.white)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch selectedReviewSection {
                    case .review:
                        localReviewSection(answer: answer)
                    case .answer:
                        comparisonSection(for: question, answer: answer)
                    case .history:
                        historySection
                    }
                }
                .padding(12)
            }
            .id("\(answer.id)|\(selectedReviewSection.rawValue)")
        }
    }

    private func comparisonSection(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            scoreSection(for: question, answer: answer)
            completedAnswerCard(for: question, answer: answer)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("参考答案").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if isEditingReferenceAnswer {
                        Button("取消") {
                            referenceAnswerDraft = question.referenceAnswer
                            isEditingReferenceAnswer = false
                        }
                        Button("保存参考答案") { _ = saveReferenceAnswer() }
                    } else {
                        Button(question.referenceAnswer.isEmpty ? "录入参考答案" : "修改参考答案") {
                            referenceAnswerDraft = question.referenceAnswer
                            isEditingReferenceAnswer = true
                        }
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .tint(AppTheme.accent)
                .frame(minHeight: 44)
                if isEditingReferenceAnswer {
                    ShenlunCommittedTextEditor(
                        text: $referenceAnswerDraft, accessibilityIdentifier: "shenlun-reference-answer",
                        expandsToContent: true
                    )
                    .frame(minHeight: 52)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(AppTheme.accent.opacity(0.25), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                } else {
                    Text(question.referenceAnswer.isEmpty ? "尚未录入参考答案。" : question.referenceAnswer)
                        .font(.system(size: 15))
                        .foregroundStyle(question.referenceAnswer.isEmpty ? Color.secondary : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let original = answer.referenceAnswerAtCompletion,
                   !original.isEmpty, original != question.referenceAnswer {
                    DisclosureGroup("作答时的参考答案") {
                        Text(original).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    .font(.system(size: 13))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func completedAnswerCard(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        let edit = completedAnswerEdits[answer.id]
        let title = Text("我的作答").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    completedAnswerActions(answer, edit: edit).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    completedAnswerActions(answer, edit: edit)
                }
            }

            if let edit {
                ShenlunCommittedTextEditor(
                    text: Binding(
                        get: { completedAnswerEdits[answer.id]?.text ?? edit.text },
                        set: { completedAnswerEdits[answer.id]?.text = $0 }
                    ),
                    accessibilityIdentifier: "shenlun-completed-answer-editor",
                    focusRequest: completedAnswerFocusRequest,
                    expandsToContent: true
                )
                .frame(minHeight: 110)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(AppTheme.accent.opacity(0.25), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            } else if answer.answerText.isEmpty {
                Text("这次补录没有作答原文。").font(.system(size: 15)).foregroundStyle(.secondary)
            } else {
                Picker("作答显示方式", selection: $showsCompletedAnswerGrid) {
                    Text("格子纸").tag(true)
                    Text("普通").tag(false)
                }
                .pickerStyle(.segmented)
                if showsCompletedAnswerGrid {
                    let projection = ShenlunAnswerGridLayout.project(
                        answerText: answer.answerText,
                        maximumWordCount: question.maximumWordCount,
                        isReview: true
                    )
                    gridCount(projection)
                    answerGridPaper(projection, minimumWordCount: practice.kind == .single ? question.minimumWordCount : nil)
                    gridOverflow(projection)
                } else {
                    Text(answer.answerText)
                        .font(.system(size: 15))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("shenlun-completed-answer-text")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
    }

    private func completedAnswerActions(_ answer: ShenlunWorkspaceAnswer, edit: CompletedAnswerEdit?) -> some View {
        HStack(spacing: 12) {
            if let edit {
                Button {
                    finishKeyboardInput()
                    completedAnswerEdits[answer.id] = nil
                    completedAnswerFocusRequest = nil
                } label: {
                    Text("取消").frame(minHeight: 44)
                }
                .accessibilityIdentifier("shenlun-cancel-completed-answer")
                Button {
                    saveCompletedAnswer(answer.id)
                } label: {
                    Text("保存").frame(minHeight: 44)
                }
                .disabled(!edit.canSave)
                .accessibilityIdentifier("shenlun-save-completed-answer")
            } else {
                Button {
                    finishKeyboardInput()
                    completedAnswerEdits[answer.id] = CompletedAnswerEdit(originalText: answer.answerText, text: answer.answerText)
                    completedAnswerFocusRequest = UUID()
                } label: {
                    Label(answer.answerText.isEmpty ? "补写作答" : "编辑作答", systemImage: "pencil")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("shenlun-edit-completed-answer")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .tint(AppTheme.accent)
    }

    private func localReviewSection(answer: ShenlunWorkspaceAnswer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            compactDoubts(reviewDraft.doubts, isReview: true)
            reviewCard("复盘心得") {
                NativeRichTextEditor(
                    html: reviewNoteBinding(attemptID: answer.id),
                    minHeight: 116,
                    documentStyle: true,
                    noteFormatting: true,
                    tableAppearance: .libraryContent,
                    editorSession: reviewNoteEditorSession,
                    editorDocumentID: reviewNoteDocumentID(for: answer.id),
                    editorSessionID: reviewNoteSessionID,
                    defersPhotoPickerToParent: false
                )
                .accessibilityLabel("复盘心得")
                .accessibilityIdentifier("shenlun-review-note")
            }
            HStack {
                if reviewSaved, answer.doubts == reviewDraft.doubts,
                   answer.savedReview.note == reviewDraft.note, answer.reviewNoteHTML == reviewDraft.noteHTML {
                    Label("已保存", systemImage: "checkmark.circle")
                        .font(.system(size: 12)).foregroundStyle(AppTheme.success)
                }
                Spacer()
                Button("保存本次复盘") { saveReview() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(AppTheme.accent, in: Capsule())
            }
        }
    }

    private func reviewNoteDocumentID(for attemptID: String) -> String {
        "shenlun-review-note:\(practice.id):\(attemptID)"
    }

    private func reviewNoteBinding(attemptID: String) -> Binding<String> {
        let sessionID = reviewNoteSessionID
        return Binding(
            get: { reviewDraft.noteEditorHTML },
            set: { html in
                guard reviewAttemptID == attemptID, reviewNoteSessionID == sessionID,
                      html != reviewDraft.noteEditorHTML else { return }
                reviewDraft.noteHTML = html
            }
        )
    }

    private func reviewDoubtBinding(for doubt: ShenlunWorkspaceDoubt) -> Binding<ShenlunWorkspaceDoubt> {
        Binding(
            get: { reviewDraft.doubts.first { $0.id == doubt.id } ?? doubt },
            set: { updated in
                guard let index = reviewDraft.doubts.firstIndex(where: { $0.id == doubt.id }) else { return }
                reviewDraft.doubts[index] = updated
            }
        )
    }

    private func scoreSection(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    scoreSummary(for: question, answer: answer)
                    Spacer(minLength: 0)
                    retryAnswerButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    scoreSummary(for: question, answer: answer)
                    retryAnswerButton.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            if isEditingScore {
                Divider()
                scoreEditor(for: question, answer: answer)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
            }
            if let analysis = answer.confirmedAnalysis, !analysis.isEmpty {
                DisclosureGroup("评分分析") {
                    Text(analysis).textSelection(.enabled)
                }
                .font(.system(size: 13))
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
    }

    private func scoreSummary(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        let saved = answer.savedReview
        let hasDraft = saved.scoreText != reviewDraft.scoreText
        let needsReview = answer.reviewState == .needsReview
        return Button {
            if isEditingScore { finishKeyboardInput() }
            isEditingScore.toggle()
        } label: {
            HStack(spacing: 6) {
                Text("得分").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(scoreDescription(answer, question: question))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                if needsReview || hasDraft {
                    Text(needsReview ? "待复核" : "有草稿")
                        .font(.system(size: 11)).foregroundStyle(AppTheme.warning)
                }
                Image(systemName: isEditingScore ? "chevron.up" : "pencil")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(AppTheme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHint(isEditingScore ? "收起评分编辑" : "编辑成绩")
        .accessibilityIdentifier("shenlun-score-summary")
    }

    private var retryAnswerButton: some View {
        Button(hasAnswerDraft ? "继续作答" : "再做一次", action: resumeAnswer)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("shenlun-retry-answer")
    }

    private func scoreEditor(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if answer.reviewState == .needsReview {
                Label("题目或参考内容已修改，原评分需复核。", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.warning)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    scoreField(for: question, answer: answer)
                    Spacer(minLength: 0)
                    saveScoreButton(answer: answer)
                }
                VStack(alignment: .leading, spacing: 4) {
                    scoreField(for: question, answer: answer)
                    saveScoreButton(answer: answer).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private func saveScoreButton(answer: ShenlunWorkspaceAnswer) -> some View {
        Button(answer.reviewState == .needsReview ? "确认评分" : "保存成绩", action: saveScore)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func scoreField(for question: ShenlunWorkspaceQuestion, answer: ShenlunWorkspaceAnswer) -> some View {
        HStack(spacing: 6) {
            TextField("未评分", text: $reviewDraft.scoreText)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
                .frame(width: 76)
                .accessibilityLabel("本次得分")
                .accessibilityIdentifier("shenlun-review-score")
            if let maximum = answer.fullScore(for: question) {
                Text("/ \(maximum.formatted(.number.precision(.fractionLength(0...2)))) 分")
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else {
                Text("分").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 14))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var historySection: some View {
        reviewCard("作答历史") {
            HStack {
                if showsHistoryFromAnswer {
                    Button("返回答题纸") { showsHistoryFromAnswer = false }
                }
                Spacer()
                Button {
                    guard persistWorkInProgress() else { return }
                    backfillDate = .now
                    backfillAnswer = ""
                    showsBackfill = true
                } label: {
                    Label("补录一次", systemImage: "plus")
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AppTheme.accent)
            .frame(minHeight: 44)

            let records = currentHistory?.completed ?? []
            if records.isEmpty {
                Text("还没有完成的作答").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ForEach(records) { answer in
                Button { openReview(answer.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("第 \(answer.attemptNumber ?? 1) 次作答")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            if let date = answer.completedAt {
                                Text(date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if let currentQuestion {
                            Text(scoreDescription(answer, question: currentQuestion))
                                .font(.system(size: 12))
                                .foregroundStyle(AppTheme.accent)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func scoreDescription(_ answer: ShenlunWorkspaceAnswer, question: ShenlunWorkspaceQuestion) -> String {
        guard let score = answer.confirmedScore else { return "未评分" }
        let number = score.formatted(.number.precision(.fractionLength(0...2)))
        if let fullScore = answer.fullScore(for: question) {
            return "\(number) / \(fullScore.formatted(.number.precision(.fractionLength(0...2)))) 分"
        }
        return "\(number) 分"
    }

    private func reviewCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
    }

    private var backfillSheet: some View {
        NavigationStack {
            Form {
                DatePicker("作答日期", selection: $backfillDate, in: ...Date.now, displayedComponents: .date)
                Section("作答原文（可选）") {
                    ShenlunCommittedTextEditor(text: $backfillAnswer, accessibilityIdentifier: "shenlun-backfill-answer")
                        .frame(minHeight: 140)
                }
                sheetError
            }
            .navigationTitle("补录作答记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        errorMessage = nil
                        showsBackfill = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("保存记录", action: saveBackfill) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var sheetError: some View {
        if let errorMessage {
            Text(errorMessage)
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.danger)
        }
    }

    private func doubtEditorSheet(for target: ShenlunDoubtTarget) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if target.isNew {
                    Text("每次保存一条疑惑。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                ShenlunCommittedTextEditor(text: $doubtText, accessibilityIdentifier: "shenlun-doubt-text")
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                if let anchor = doubtAnchor(target.doubt) {
                    Text(anchor)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                sheetError
            }
            .padding(16)
            .navigationTitle(target.isNew ? "记疑惑" : "编辑疑惑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        errorMessage = nil
                        doubtEditorTarget = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveDoubt(for: target) }
                        .disabled(doubtText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("shenlun-doubt-save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var layerPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("批注图层").font(.system(size: 14, weight: .semibold))
                    Text(activeLayer.map { "当前图层 · \($0.name)" } ?? "暂无活动图层")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("关闭") { isShowingLayerMenu = false }
                    .frame(minHeight: 44)
                    .disabled(isSavingLayerName)
            }
            if let drawingMaterial {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(drawingMaterial.layers) { layer in
                            layerMenuRow(layer, isActive: layer.id == drawingMaterial.activeLayerID)
                        }
                    }
                }
                .frame(height: CGFloat(max(1, min(drawingMaterial.layers.count, 4))) * 44)
                .disabled(isSavingLayerName)
                if let target = layerNameTarget { layerNameForm(target) }
                Divider()
                HStack(spacing: 8) {
                    Button {
                        beginLayerNameEntry(.new)
                    } label: {
                        Label("新建图层", systemImage: "plus")
                            .frame(minHeight: 44)
                    }
                    Spacer(minLength: 0)
                    Button {
                        var updated = drawingMaterial
                        updated.showAllLayers.toggle()
                        commitDrawingBeforeTransition {
                            guard self.saveDrawingMaterial(updated) else { return }
                            if !updated.showAllLayers {
                                self.isDoodling = false
                                self.pencilController.showSettings = false
                            }
                        }
                    } label: {
                        Label(drawingMaterial.showAllLayers ? "隐藏笔迹" : "显示笔迹",
                              systemImage: drawingMaterial.showAllLayers ? "eye.slash" : "eye")
                            .frame(minHeight: 44)
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .disabled(isSavingLayerName)
            }
        }
        .padding(12)
        .frame(width: 280)
        .background(Color.white)
    }

    private func layerMenuRow(_ layer: ShenlunWorkspaceLayer, isActive: Bool) -> some View {
        HStack(spacing: 8) {
            Image(uiImage: drawingPreviews[layer.id] ?? UIImage())
                .resizable().scaledToFit().frame(width: 34, height: 31)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
            Button { activateLayer(layer.id) } label: {
                Text(layer.name)
                    .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(isActive ? AppTheme.accent : .primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Button { toggleLayer(layer.id) } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                    .frame(width: 38, height: 44)
            }
            .accessibilityLabel("\(layer.isVisible ? "隐藏" : "显示")图层 \(layer.name)")
            Menu {
                Button("重命名") { beginLayerNameEntry(.existing(layer.id), name: layer.name) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 34, height: 44)
            }
            .accessibilityLabel("管理图层 \(layer.name)")
        }
    }

    private func layerNameForm(_ target: ShenlunLayerNameTarget) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(target.title).font(.system(size: 13, weight: .medium))
            TextField("图层名称", text: $layerName)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit { submitLayerName() }
                .accessibilityIdentifier("shenlun-layer-name")
            if let layerNameError {
                Text(layerNameError)
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(AppTheme.warning)
            }
            HStack {
                Spacer()
                Button("取消") { cancelLayerNameEntry() }
                    .frame(minHeight: 44)
                Button("保存") { submitLayerName() }
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
            }
            .font(.system(size: 13))
        }
        .disabled(isSavingLayerName)
    }

    private var visibleDrawingLayerIDs: [String] {
        guard let drawingMaterial, drawingMaterial.showAllLayers else { return [] }
        return drawingMaterial.layers.filter(\.isVisible).map(\.id)
    }

    private func loadInitialData() {
        guard !didLoad else { return }
        do {
            let readContext = ModelContext(modelContext.container)
            questions = try ShenlunWorkspaceRepository.questions(practiceID: practice.id, in: readContext)
            materials = try ShenlunWorkspaceRepository.materials(practiceID: practice.id, in: readContext)
            histories = try ShenlunWorkspaceRepository.attemptHistories(practiceID: practice.id, in: modelContext)
            if let data = UserDefaults.standard.data(forKey: readingLocationDefaultsKey),
               let saved = try? JSONDecoder().decode([String: ShenlunQuestionReadingLocation].self, from: data) {
                readingLocations = saved
            }
            if !questions.contains(where: { $0.id == questionID }) { questionID = questions.first?.id }
            loadRequirementsPaper(in: readContext)
            if let questionID {
                let location = readingLocation(for: questionID)
                selectedMaterialID = location.materialID
                pageIndex = location.pageIndex
            }
            if let questionID {
                loadQuestionWork(questionID)
            }
            refreshTextPaperLayout(for: materials.first(where: { $0.id == selectedMaterialID }))
            didLoad = true
            if questionID != nil { workFocusRequest = UUID() }
        } catch {
            errorMessage = "无法载入练习：\(error.localizedDescription)"
        }
    }

    private func loadRequirementsPaper(in context: ModelContext) {
        let layout = ShenlunWorkspacePaperLayout.requirements(questions: questions)
        requirementsPaperLayout = layout
        var hash = SHA256()
        hash.update(data: Data("requirements-paper-v1".utf8))
        for page in layout.pages {
            let content = Data(page.string.utf8)
            hash.update(data: Data("\(content.count):".utf8))
            hash.update(data: content)
        }
        let versionID = Data(hash.finalize()).base64EncodedString()
        do {
            requirementsAnnotation = try ShenlunWorkspaceRepository.requirementsAnnotation(
                practiceID: practice.id, versionID: versionID, in: context
            )
        } catch {
            errorMessage = "作答要求图层读取失败：\(error.localizedDescription)"
        }
    }

    private func refreshTextPaperLayout() {
        refreshTextPaperLayout(for: currentMaterial)
    }

    private func refreshTextPaperLayout(for material: ShenlunWorkspaceMaterial?) {
        guard let material, material.kind == .text else {
            textPaperLayout = nil
            return
        }
        textPaperLayout = ShenlunWorkspacePaperLayout.material(
            title: material.title, text: material.text, indentsParagraphs: material.usesIndentedParagraphs == true
        )
        pageIndex = min(pageIndex, max(0, (textPaperLayout?.pages.count ?? 1) - 1))
    }

    private func rememberReadingLocation(for id: String?) {
        guard let id else { return }
        readingLocations[id] = ShenlunQuestionReadingLocation(materialID: selectedMaterialID, pageIndex: pageIndex)
        if let data = try? JSONEncoder().encode(readingLocations) {
            UserDefaults.standard.set(data, forKey: readingLocationDefaultsKey)
        }
    }

    private func selectMaterial(_ materialID: String?) {
        guard selectedMaterialID != materialID else { return }
        let currentQuestionID = questionID
        let change = {
            self.rememberReadingLocation(for: currentQuestionID)
            self.selectedMaterialID = materialID
            self.pageIndex = 0
            self.refreshTextPaperLayout(for: self.materials.first(where: { $0.id == materialID }))
            self.rememberReadingLocation(for: currentQuestionID)
        }
        commitDrawingBeforeTransition(change)
    }

    private func readingLocation(for targetQuestionID: String) -> ShenlunQuestionReadingLocation {
        let linkedIDs = Set(questions.first(where: { $0.id == targetQuestionID })?.materialIDs ?? [])
        if let saved = readingLocations[targetQuestionID],
           saved.materialID == nil || (linkedIDs.contains(saved.materialID ?? "") && materials.contains(where: { $0.id == saved.materialID })) {
            let pageCount: Int
            if let materialID = saved.materialID, let material = materials.first(where: { $0.id == materialID }) {
                switch material.kind {
                case .text:
                    pageCount = ShenlunWorkspacePaperLayout.material(
                        title: material.title, text: material.text, indentsParagraphs: material.usesIndentedParagraphs == true
                    ).pages.count
                case .pdf: pageCount = material.selectedPDFPageIndices.count
                case .image: pageCount = 1
                }
            } else {
                pageCount = requirementsPaperLayout?.pages.count ?? 1
            }
            return ShenlunQuestionReadingLocation(
                materialID: saved.materialID,
                pageIndex: min(max(0, saved.pageIndex), max(0, pageCount - 1))
            )
        }
        let firstMaterial = materials
            .filter { linkedIDs.contains($0.id) }
            .sorted { $0.order < $1.order }
            .first
        return ShenlunQuestionReadingLocation(materialID: firstMaterial?.id, pageIndex: 0)
    }

    private func loadPageAssetsAndDrawings() async {
        guard didLoad else { return }
        let page = drawingPageID
        if loadedAssetPageID != page {
            loadCurrentAssetPage()
            loadedAssetPageID = page
        }
        loadedDrawingKey = nil
        guard var material = drawingMaterial else { return }
        if material.layers.isEmpty {
            let layer = ShenlunWorkspaceLayer(name: "批注")
            material.layers = [layer]
            material.activeLayerID = layer.id
            guard saveDrawingMaterial(material) else { return }
        }
        let key = drawingLoadKey
        let materialID = material.id
        let versionID = material.versionID
        let activeID = material.activeLayerID
        let practiceID = practice.id
        let container = modelContext.container
        let size = paperSize
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let context = ModelContext(container)
                let drawings = try ShenlunWorkspaceRepository.drawings(
                    practiceID: practiceID, materialID: materialID, materialVersionID: versionID,
                    pageID: page, in: context
                )
                var previews: [String: UIImage] = [:]
                var activeDrawing: PKDrawing?
                var activeData = ""
                for record in drawings {
                    let drawing = try? PKDrawing(data: record.drawingData)
                    if let drawing, !drawing.strokes.isEmpty {
                        previews[record.layerID] = drawing.image(from: CGRect(origin: .zero, size: size), scale: 1)
                    }
                    if record.layerID == activeID {
                        activeDrawing = drawing
                        activeData = record.drawingData.base64EncodedString()
                    }
                }
                return (previews, activeDrawing, activeData)
            }.value
            guard !Task.isCancelled, drawingLoadKey == key else { return }
            drawingPreviews = result.0
            ink.load(result.1, encoded: result.2)
            loadedDrawingKey = key
        } catch {
            guard !Task.isCancelled, drawingLoadKey == key else { return }
            errorMessage = "笔迹读取失败：\(error.localizedDescription)"
        }
    }

    private func loadCurrentAssetPage() {
        assetImage = nil
        guard let currentMaterial, currentMaterial.kind != .text, let assetID = currentMaterial.assetID else { return }
        do {
            guard let asset = try ShenlunWorkspaceRepository.asset(id: assetID, in: modelContext) else {
                errorMessage = "材料附件已丢失，原始记录仍保留。"
                return
            }
            if currentMaterial.kind == .image {
                guard let image = UIImage(data: asset.data) else { errorMessage = "图片无法解码。"; return }
                pageAspect = image.size.width / max(1, image.size.height)
                assetImage = image
            } else {
                guard let document = PDFDocument(data: asset.data),
                      currentMaterial.selectedPDFPageIndices.indices.contains(pageIndex),
                      let page = document.page(at: sourcePageIndex) else {
                    errorMessage = "PDF 页面无法读取。"
                    return
                }
                let bounds = page.bounds(for: .cropBox)
                pageAspect = bounds.width / max(1, bounds.height)
                assetImage = page.thumbnail(of: CGSize(width: 1224, height: 1732), for: .cropBox)
            }
        } catch {
            errorMessage = "材料附件读取失败：\(error.localizedDescription)"
        }
    }

    private func selectQuestion(_ id: String) {
        guard id != questionID else { return }
        finishKeyboardInput()
        guard persistWorkInProgress() else { return }
        if isEditingReferenceAnswer, !saveReferenceAnswer() { return }
        let location = readingLocation(for: id)
        let previousQuestionID = questionID
        commitDrawingBeforeTransition {
            self.rememberReadingLocation(for: previousQuestionID)
            self.questionID = id
            self.loadQuestionWork(id)
            self.selectedMaterialID = location.materialID
            self.pageIndex = location.pageIndex
            self.refreshTextPaperLayout(for: self.materials.first(where: { $0.id == location.materialID }))
            self.rememberReadingLocation(for: id)
        }
    }

    private func editCurrentPaper() {
        finishKeyboardInput()
        guard persistWorkInProgress() else { return }
        if isEditingReferenceAnswer, !saveReferenceAnswer() { return }
        commitDrawingBeforeTransition { self.onEditPaper(self.questionID) }
    }

    private func loadQuestionWork(_ id: String) {
        completedAnswerFocusRequest = nil
        referenceAnswerDraft = questions.first { $0.id == id }?.referenceAnswer ?? ""
        isEditingReferenceAnswer = false
        answerText = histories[id]?.draft?.answerText ?? ""
        answerFocusRequest = nil
        showsAnswerPaper = false
        answerPaperIndex = 0
        previousReviewAttemptID = histories[id]?.completed.first?.id
        showsHistoryFromAnswer = false
        if histories[id]?.draft == nil, let latest = histories[id]?.completed.first {
            displayReview(latest)
        } else {
            reviewAttemptID = nil
            reviewDraft = .init()
            reviewSaved = false
            isEditingScore = false
            selectedReviewSection = .answer
        }
    }

    private func displayReview(_ answer: ShenlunWorkspaceAnswer) {
        completedAnswerFocusRequest = nil
        answerFocusRequest = nil
        showsAnswerPaper = false
        answerPaperIndex = 0
        reviewAttemptID = answer.id
        reviewNoteSessionID = UUID()
        expandedReviewDoubtID = nil
        reviewDraft = answer.reviewDraft ?? answer.savedReview
        reviewSaved = false
        isEditingScore = false
        showsHistoryFromAnswer = false
        selectedReviewSection = .answer
    }

    private func openReview(_ id: String) {
        finishKeyboardInput()
        guard persistWorkInProgress(), let answer = currentHistory?.completed.first(where: { $0.id == id }) else { return }
        displayReview(answer)
        workFocusRequest = UUID()
    }

    private func returnToPreviousReview() {
        guard let id = previousReviewAttemptID ?? currentHistory?.completed.first?.id else { return }
        openReview(id)
    }

    private func resumeAnswer() {
        finishKeyboardInput()
        if isEditingReferenceAnswer, !saveReferenceAnswer() { return }
        guard persistWorkInProgress() else { return }
        previousReviewAttemptID = reviewAttemptID
        reviewAttemptID = nil
        reviewDraft = .init()
        reviewSaved = false
        isEditingScore = false
        answerText = currentHistory?.draft?.answerText ?? ""
        completedAnswerFocusRequest = nil
        answerFocusRequest = nil
        showsAnswerPaper = false
        answerPaperIndex = 0
        showsHistoryFromAnswer = false
        workFocusRequest = UUID()
    }

    private func newAttempt(for questionID: String) -> ShenlunWorkspaceAnswer {
        var answer = ShenlunWorkspaceAnswer(practiceID: practice.id, questionID: questionID)
        answer.attemptID = UUID().uuidString
        return answer
    }

    private func completeAnswer() {
        guard reviewAttemptID == nil, !showsHistoryFromAnswer, let question = currentQuestion else { return }
        finishKeyboardInput()
        guard !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            beginAnswerEditing()
            return
        }
        guard persistAnswerDraft(), let existing = currentHistory?.draft else { return }
        var attempt = existing
        attempt.complete(on: .now, for: question)
        guard writeAttempt(attempt, replacing: existing, failure: "作答保存失败"),
              let saved = currentHistory?.completed.first(where: { $0.id == attempt.id }) else { return }
        answerText = ""
        displayReview(saved)
        workFocusRequest = UUID()
        onPracticeChanged()
    }

    private func saveCompletedAnswer(_ id: String) {
        finishKeyboardInput()
        guard let answer = reviewAnswer, answer.id == id,
              let edit = completedAnswerEdits[id], edit.canSave else { return }
        guard answer.answerText == edit.originalText else {
            errorMessage = "这次作答的原文已有更新。请先复制当前修改，再重新打开作答。"
            return
        }
        var updated = answer
        updated.answerText = edit.text
        guard writeAttempt(updated, replacing: answer, failure: "作答修改保存失败") else { return }
        completedAnswerEdits[id] = nil
        completedAnswerFocusRequest = nil
        onPracticeChanged()
    }

    private func saveBackfill() {
        guard showsBackfill, let question = currentQuestion else { return }
        finishKeyboardInput()
        var attempt = newAttempt(for: question.id)
        attempt.answerText = backfillAnswer
        attempt.complete(on: backfillDate, for: question)
        guard writeAttempt(attempt, replacing: nil, failure: "补录保存失败"),
              let saved = currentHistory?.completed.first(where: { $0.id == attempt.id }) else { return }
        showsBackfill = false
        errorMessage = nil
        displayReview(saved)
        workFocusRequest = UUID()
        onPracticeChanged()
    }

    private func finishKeyboardInput() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    @discardableResult
    private func persistWorkInProgress() -> Bool {
        guard didLoad else { return true }
        if reviewAttemptID == nil { return persistAnswerDraft() }
        return captureReviewNote() && persistReviewDraft()
    }

    private func captureReviewNote() -> Bool {
        guard let reviewAttemptID,
              reviewNoteEditorSession.documentID == reviewNoteDocumentID(for: reviewAttemptID),
              reviewNoteEditorSession.sessionID == reviewNoteSessionID else { return true }
        reviewNoteEditorSession.commitCompositionIfNeeded()
        guard reviewNoteEditorSession.canFinishEditing else {
            errorMessage = "当前编辑尚未结束，请完成输入后再保存复盘。"
            return false
        }
        let wasPlain = reviewDraft.noteHTML == nil
        guard let snapshot = reviewNoteEditorSession.captureSnapshot() else { return true }
        guard snapshot.hasConsistentImageMarkers else {
            errorMessage = "复盘心得中的图片尚未准备好，当前编辑已保留。"
            return false
        }
        if wasPlain && snapshot.userEditRevision == 0 {
            reviewDraft.noteHTML = nil
        } else {
            reviewDraft.noteHTML = snapshot.html
            reviewDraft.note = snapshot.attributedText.string
                .replacingOccurrences(of: "\u{200B}", with: "")
                .replacingOccurrences(of: "\u{FFFC}", with: "")
        }
        return true
    }

    @discardableResult
    private func persistAnswerDraft() -> Bool {
        guard didLoad, reviewAttemptID == nil, let questionID else { return true }
        let existing = currentHistory?.draft
        guard answerText != (existing?.answerText ?? "") else { return true }
        var updated = existing ?? newAttempt(for: questionID)
        updated.answerText = answerText
        return writeAttempt(updated, replacing: existing, failure: "作答草稿保存失败")
    }

    @discardableResult
    private func persistReviewDraft() -> Bool {
        guard let answer = reviewAnswer else { return true }
        return persistReviewDraft(reviewDraft, for: answer)
    }

    private func persistReviewDraft(_ draft: ShenlunWorkspaceReviewDraft, for answer: ShenlunWorkspaceAnswer) -> Bool {
        let changes = draft == answer.savedReview ? nil : draft
        guard changes != answer.reviewDraft else { return true }
        var updated = answer
        updated.reviewDraft = changes
        return writeAttempt(updated, replacing: answer, failure: "复盘草稿保存失败")
    }

    private func saveScore() {
        guard let answer = reviewAnswer, let question = currentQuestion else { return }
        finishKeyboardInput()
        let score: Double?
        do {
            score = try reviewDraft.validatedScore(maximum: answer.fullScore(for: question))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        var updated = answer
        if updated.questionRevisionAtCompletion == nil {
            updated.questionRevisionAtCompletion = question.revision
            updated.fullScoreAtCompletion = question.fullScore
            updated.referenceAnswerAtCompletion = question.referenceAnswer
        }
        updated.confirmedScore = score
        if answer.confirmedScore != score { updated.scoreSource = nil }
        if score != nil {
            updated.reviewState = .confirmed
        } else if score == nil && (answer.reviewState == .confirmed || answer.reviewState == .needsReview) {
            updated.reviewState = .notReviewed
        }
        var draft = reviewDraft
        draft.scoreText = updated.savedReview.scoreText
        draft.scoreSource = updated.savedReview.scoreSource
        updated.reviewDraft = draft == updated.savedReview ? nil : draft
        guard writeAttempt(updated, replacing: answer, failure: "成绩保存失败") else { return }
        reviewDraft = draft
        isEditingScore = false
        onPracticeChanged()
    }

    private func saveReview() {
        guard let answer = reviewAnswer else { return }
        finishKeyboardInput()
        guard captureReviewNote() else { return }
        var updated = answer
        updated.reviewNote = reviewDraft.note
        updated.reviewNoteHTML = reviewDraft.noteHTML
        updated.doubts = reviewDraft.doubts
        updated.reviewDraft = reviewDraft == updated.savedReview ? nil : reviewDraft
        guard writeAttempt(updated, replacing: answer, failure: "复盘保存失败") else { return }
        reviewSaved = true
        onPracticeChanged()
    }

    private func writeAttempt(_ value: ShenlunWorkspaceAnswer, replacing existing: ShenlunWorkspaceAnswer?, failure: String) -> Bool {
        do {
            histories[value.questionID] = try ShenlunWorkspaceRepository.saveAttempt(
                value, replacingRevision: existing?.revision, in: modelContext
            )
            return true
        } catch {
            errorMessage = "\(failure)：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    private func saveReferenceAnswer() -> Bool {
        guard let questionID,
              let index = questions.firstIndex(where: { $0.id == questionID }) else { return false }
        var updatedQuestion = questions[index]
        guard updatedQuestion.referenceAnswer != referenceAnswerDraft else {
            isEditingReferenceAnswer = false
            return true
        }
        guard persistReviewDraft() else { return false }
        updatedQuestion.referenceAnswer = referenceAnswerDraft
        updatedQuestion.revision += 1
        var updatedPractice = practice
        updatedPractice.updatedAt = .now
        do {
            try ShenlunWorkspaceRepository.savePracticeAndQuestion(
                updatedPractice,
                updatedQuestion,
                createdAt: practice.createdAt,
                markScoresForReview: true,
                in: modelContext
            )
            questions[index] = updatedQuestion
            isEditingReferenceAnswer = false
            histories = try ShenlunWorkspaceRepository.attemptHistories(practiceID: practice.id, in: modelContext)
            reviewSaved = false
            onPracticeChanged()
            return true
        } catch {
            errorMessage = "参考答案保存失败：\(error.localizedDescription)"
            return false
        }
    }

    private func openDoubtEditor(for existing: ShenlunWorkspaceDoubt? = nil) {
        guard let questionID else { return }
        if let existing {
            doubtText = existing.body
            doubtEditorTarget = ShenlunDoubtTarget(doubt: existing, reviewAttemptID: reviewAttemptID, isNew: false)
        } else {
            var doubt = ShenlunWorkspaceDoubt(
                questionID: questionID,
                body: "",
                materialID: selectedMaterialID,
                pageIndex: currentMaterial?.kind == .pdf ? sourcePageIndex : pageIndex
            )
            doubt.materialTitle = currentMaterial?.title
            doubt.materialVersionID = currentMaterial?.versionID
            doubtText = ""
            doubtEditorTarget = ShenlunDoubtTarget(doubt: doubt, reviewAttemptID: reviewAttemptID, isNew: true)
        }
        errorMessage = nil
    }

    private func saveDoubt(for target: ShenlunDoubtTarget) {
        finishKeyboardInput()
        let text = doubtText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              applyDoubtChange(target, body: text) else { return }
        doubtText = ""
        doubtEditorTarget = nil
    }

    private func applyDoubtChange(_ target: ShenlunDoubtTarget, body: String?) -> Bool {
        let reviewedAttempt = reviewAnswer
        guard let questionID, questionID == target.doubt.questionID, reviewAttemptID == target.reviewAttemptID,
              reviewAttemptID == nil || reviewedAttempt != nil else {
            errorMessage = "当前题目或作答已切换，请重新打开这条疑惑。"
            return false
        }
        errorMessage = nil
        let existing = currentHistory?.draft
        var doubts = reviewedAttempt == nil ? (existing?.doubts ?? []) : reviewDraft.doubts
        if target.isNew, let body {
            var added = target.doubt
            added.body = body
            doubts.append(added)
        } else {
            guard let index = doubts.firstIndex(where: { $0.id == target.doubt.id }) else {
                errorMessage = "找不到这条疑惑，请刷新后重试。"
                return false
            }
            if let body {
                if doubts[index].body == body { return true }
                doubts[index].body = body
            } else {
                doubts.remove(at: index)
            }
        }
        if let answer = reviewedAttempt {
            var draft = reviewDraft
            draft.doubts = doubts
            guard persistReviewDraft(draft, for: answer) else { return false }
            reviewDraft = draft
            reviewSaved = false
        } else {
            var updated = existing ?? newAttempt(for: questionID)
            updated.answerText = answerText
            updated.doubts = doubts
            guard writeAttempt(updated, replacing: existing, failure: body == nil ? "疑惑删除失败" : "疑惑保存失败") else {
                return false
            }
        }
        return true
    }

    private func goToDoubtAnchor(_ doubt: ShenlunWorkspaceDoubt) {
        guard let page = doubt.pageIndex else { return }
        let material = materials.first { $0.id == doubt.materialID }
        if doubt.materialID != nil && material == nil {
            errorMessage = "这条疑惑引用的材料已移除。"
            return
        }
        let versionChanged = doubt.materialVersionID != nil && doubt.materialVersionID != material?.versionID
        let targetPage: Int
        if versionChanged {
            targetPage = 0
        } else if let material, material.kind == .pdf, !material.selectedPDFPageIndices.isEmpty {
            guard let index = material.selectedPDFPageIndices.firstIndex(of: page) else {
                errorMessage = "这条疑惑引用的页已不在当前材料中。"
                return
            }
            targetPage = index
        } else {
            targetPage = page
        }
        commitDrawingBeforeTransition {
            self.selectedMaterialID = material?.id
            self.refreshTextPaperLayout(for: material)
            self.pageIndex = min(max(0, targetPage), self.leftPageCount - 1)
            self.rememberReadingLocation(for: self.questionID)
            self.readingFocusRequest = UUID()
            if versionChanged {
                self.errorMessage = "原材料版本已更新，已打开当前材料的第一页。"
            }
        }
    }

    private func openDoodling() {
        guard !isDoodling, !isClosingDoodle, canOpenDoodling else { return }
        pencilController.prepareForPresentation(preservingLoadedDrawing: true, persistToolSelection: false)
        isDoodling = true
    }

    private func closeDoodling() {
        guard !isClosingDoodle else { return }
        guard isDoodling else {
            showsDrawingTools = false
            return
        }
        commitDrawingBeforeTransition {
            showsDrawingTools = false
            pencilController.showSettings = false
        }
    }

    private func commitDrawingBeforeTransition(onFailure: (() -> Void)? = nil, _ transition: @escaping () -> Void) {
        guard isDoodling else { transition(); return }
        guard !isClosingDoodle else { return }
        isClosingDoodle = true
        ink.autosave?.cancel()
        let finish: () -> Void = {
            Task { @MainActor in
                let saved = await self.persistDrawingNow(updatesPreview: true)
                self.isClosingDoodle = false
                guard saved else {
                    onFailure?()
                    return
                }
                self.isDoodling = false
                transition()
            }
        }
        if !pencilController.needsCloseCapture || !pencilController.captureForClose(finish) {
            finish()
        }
    }

    private func scheduleDrawingSave() {
        guard isDoodling, !isClosingDoodle, ink.data != ink.lastSaved else { return }
        let key = drawingLoadKey
        ink.autosave?.cancel()
        ink.autosave = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled, isDoodling, !isClosingDoodle, drawingLoadKey == key else { return }
            _ = await persistDrawingNow()
        }
    }

    private func persistDrawingOnExit(leaving: Bool) {
        guard isDoodling, !isClosingDoodle else { return }
        ink.autosave?.cancel()
        let key = drawingLoadKey
        let finish: () -> Void = {
            Task { @MainActor in
                guard self.drawingLoadKey == key else { return }
                _ = await self.persistDrawingNow()
            }
        }
        if !leaving, pencilController.canvasReady, pencilController.needsCloseCapture {
            pencilController.commit(finish)
        } else if !pencilController.needsCloseCapture || !pencilController.captureForClose(finish) {
            finish()
        }
    }

    @discardableResult
    private func persistDrawingNow(updatesPreview: Bool = false) async -> Bool {
        let key = drawingLoadKey
        while let pending = ink.pendingWrite {
            _ = try? await pending.value
        }
        guard loadedDrawingKey == key, drawingLoadKey == key, let drawingMaterial, let activeLayer else { return false }
        let encoded = ink.data
        let writesChanges = encoded != ink.lastSaved
        let refreshesPreview = updatesPreview && ink.previewed != encoded
        guard writesChanges || refreshesPreview else { return true }
        let pageID = drawingPageID
        let practiceID = practice.id
        let materialID = drawingMaterial.id
        let versionID = drawingMaterial.versionID
        let layerID = activeLayer.id
        let id = ShenlunWorkspaceRepository.drawingRecordID(
            practiceID: practiceID, materialID: materialID, materialVersionID: versionID, pageID: pageID, layerID: layerID
        )
        let container = modelContext.container
        do {
            if writesChanges {
                let write = Task { @MainActor in
                    defer { ink.pendingWrite = nil }
                    try await Task.detached(priority: .utility) {
                        let context = ModelContext(container)
                        if encoded.isEmpty {
                            try ShenlunWorkspaceRepository.deleteDrawing(id: id, in: context)
                        } else {
                            guard let data = Data(base64Encoded: encoded) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
                            try ShenlunWorkspaceRepository.save(ShenlunWorkspaceDrawing(
                                id: id, practiceID: practiceID, materialID: materialID, materialVersionID: versionID,
                                pageID: pageID, layerID: layerID, drawingData: data, updatedAt: .now
                            ), in: context)
                        }
                    }.value
                    if drawingLoadKey == key { ink.lastSaved = encoded }
                }
                ink.pendingWrite = write
                try await write.value
            }
            if refreshesPreview {
                let size = paperSize
                let preview = await Task.detached(priority: .userInitiated) {
                    guard let data = Data(base64Encoded: encoded),
                          let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty else { return nil as UIImage? }
                    return drawing.image(from: CGRect(origin: .zero, size: size), scale: 1)
                }.value
                guard drawingLoadKey == key else { return false }
                drawingPreviews[layerID] = preview
                ink.previewed = encoded
            }
            return true
        } catch {
            errorMessage = "笔迹保存失败；当前页笔迹仍留在画布中，可稍后重试。\(error.localizedDescription)"
            return false
        }
    }

    private func activateLayer(_ id: String) {
        guard let drawingMaterial, let layerIndex = drawingMaterial.layers.firstIndex(where: { $0.id == id }) else { return }
        let update = {
            var material = drawingMaterial
            material.layers[layerIndex].isVisible = true
            material.activeLayerID = id
            guard self.saveDrawingMaterial(material) else { return }
            self.isShowingLayerMenu = false
        }
        commitDrawingBeforeTransition(update)
    }

    private func toggleLayer(_ id: String) {
        guard let drawingMaterial, let index = drawingMaterial.layers.firstIndex(where: { $0.id == id }) else { return }
        var material = drawingMaterial
        material.layers[index].isVisible.toggle()
        if material.activeLayerID == id && !material.layers[index].isVisible {
            material.activeLayerID = material.layers.first(where: \.isVisible)?.id
        }
        let update = {
            guard self.saveDrawingMaterial(material) else { return }
            if material.activeLayerID == nil {
                self.isDoodling = false
                self.pencilController.showSettings = false
            }
        }
        commitDrawingBeforeTransition(update)
    }

    private func beginLayerNameEntry(_ target: ShenlunLayerNameTarget, name: String = "") {
        layerNameTarget = target
        layerName = name
        layerNameError = nil
    }

    private func cancelLayerNameEntry() {
        layerNameTarget = nil
        layerName = ""
        layerNameError = nil
    }

    private func submitLayerName() {
        guard !isSavingLayerName, let target = layerNameTarget, var material = drawingMaterial else { return }
        let name = layerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            layerNameError = "图层名称不能为空。"
            return
        }
        guard !material.layers.contains(where: { $0.name == name && target != .existing($0.id) }) else {
            layerNameError = "已有同名图层。"
            return
        }
        switch target {
        case .new:
            let newLayer = ShenlunWorkspaceLayer(name: name)
            material.layers.insert(newLayer, at: 0)
            material.activeLayerID = newLayer.id
            material.showAllLayers = true
        case let .existing(id):
            guard let index = material.layers.firstIndex(where: { $0.id == id }) else { return }
            material.layers[index].name = name
        }

        let updated = material
        let finish = {
            defer { self.isSavingLayerName = false }
            guard self.drawingMaterial?.id == updated.id else { return }
            if self.saveDrawingMaterial(updated) {
                self.cancelLayerNameEntry()
            } else {
                self.layerNameError = self.errorMessage
                self.errorMessage = nil
            }
        }
        isSavingLayerName = true
        if target == .new {
            commitDrawingBeforeTransition(onFailure: {
                self.isSavingLayerName = false
                self.layerNameError = self.errorMessage
                self.errorMessage = nil
            }, finish)
        } else {
            finish()
        }
    }

    @discardableResult
    private func saveDrawingMaterial(_ updated: ShenlunWorkspaceMaterial) -> Bool {
        do {
            if updated.id == requirementsAnnotation?.id {
                try ShenlunWorkspaceRepository.saveRequirementsAnnotation(updated, in: modelContext)
                requirementsAnnotation = updated
            } else {
                try ShenlunWorkspaceRepository.save(updated, in: modelContext)
                if let index = materials.firstIndex(where: { $0.id == updated.id }) { materials[index] = updated }
            }
            return true
        } catch {
            errorMessage = "材料或图层保存失败：\(error.localizedDescription)"
            return false
        }
    }

    private func changePage(to newIndex: Int) {
        let next = min(max(0, newIndex), leftPageCount - 1)
        guard next != pageIndex else { return }
        let currentQuestionID = questionID
        let update = {
            self.pageIndex = next
            self.rememberReadingLocation(for: currentQuestionID)
        }
        commitDrawingBeforeTransition(update)
    }
}

private struct ShenlunCommittedTextEditor: UIViewRepresentable {
    @Binding var text: String
    let accessibilityIdentifier: String
    var focusRequest: UUID? = nil
    var expandsToContent = false

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> FocusableTextView {
        let view = FocusableTextView()
        view.delegate = context.coordinator
        view.pasteDelegate = context.coordinator
        view.font = .systemFont(ofSize: 15)
        view.textColor = .label
        view.backgroundColor = .white
        view.accessibilityIdentifier = accessibilityIdentifier
        view.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byCharWrapping
        view.text = text
        if focusRequest != nil {
            view.selectedRange = NSRange(location: text.utf16.count, length: 0)
        }
        view.focusRequest = focusRequest
        view.isScrollEnabled = !expandsToContent
        if expandsToContent {
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusableTextView, context: Context) -> CGSize? {
        guard expandsToContent, let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitting.height))
    }

    func updateUIView(_ view: FocusableTextView, context: Context) {
        context.coordinator.parent = self
        view.accessibilityIdentifier = accessibilityIdentifier
        if view.text != text, view.markedTextRange == nil {
            view.text = text
        }
        view.focusRequest = focusRequest
    }

    final class FocusableTextView: UITextView {
        var focusRequest: UUID? {
            didSet {
                if focusRequest != oldValue { applyFocusRequest() }
            }
        }
        private var appliedFocusRequest: UUID?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyFocusRequest()
        }

        private func applyFocusRequest() {
            guard window != nil, let request = focusRequest, request != appliedFocusRequest else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.focusRequest == request,
                      self.appliedFocusRequest != request else { return }
                if self.becomeFirstResponder() { self.appliedFocusRequest = request }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate, UITextPasteDelegate {
        var parent: ShenlunCommittedTextEditor
        init(parent: ShenlunCommittedTextEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            parent.text = textView.text ?? ""
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard textView.markedTextRange == nil, let text = textView.text, text != parent.text else { return }
            parent.text = text
        }

        func textPasteConfigurationSupporting(
            _ supporting: any UITextPasteConfigurationSupporting,
            performPasteOf attributedString: NSAttributedString,
            to textRange: UITextRange
        ) -> UITextRange {
            guard let view = supporting as? UITextView else { return textRange }
            let start = view.offset(from: view.beginningOfDocument, to: textRange.start)
            let length = view.offset(from: textRange.start, to: textRange.end)
            let insertion = ShenlunMaterialTextFormatter.unindentedPaste(
                attributedString.string, in: view.text ?? "", replacing: NSRange(location: start, length: length)
            )
            view.replace(textRange, withText: insertion)
            textViewDidChange(view)
            guard let beginning = view.position(from: view.beginningOfDocument, offset: start),
                  let end = view.position(from: beginning, offset: insertion.utf16.count),
                  let insertedRange = view.textRange(from: beginning, to: end) else { return textRange }
            view.selectedTextRange = view.textRange(from: end, to: end)
            return insertedRange
        }
    }
}
