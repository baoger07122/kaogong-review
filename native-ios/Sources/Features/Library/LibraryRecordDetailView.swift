import Foundation
import CoreFoundation
import ImageIO
import SwiftData
import SwiftUI
import UIKit

private struct LibraryRedoAttempt: Equatable {
    var selectedLetters: Set<String> = []
    var submitted = false
}

private struct LibraryDetailAttribute: Identifiable {
    let key: String
    let label: String
    let value: String
    var choices: [String] = []
    var id: String { key }
}

struct LibraryDetailPayloadKey: Equatable {
    let recordID: String
    let updatedAt: Date?
    let payloadCount: Int

    init(record: StoredRecord) {
        self.init(recordID: record.compoundID, updatedAt: record.updatedAt, payloadCount: record.payload.count)
    }

    init(recordID: String, updatedAt: Date?, payloadCount: Int) {
        self.recordID = recordID
        self.updatedAt = updatedAt
        self.payloadCount = payloadCount
    }

    var decodeKey: LibraryPayloadDecodeKey {
        LibraryPayloadDecodeKey(recordID: recordID, updatedAt: updatedAt, payloadByteCount: payloadCount, source: "payload")
    }
}

struct LibraryPreparedErrorDetail {
    let key: LibraryDetailPayloadKey
    let object: [String: Any]
    fileprivate let imageSourceIdentities: [String: LibraryDetailImageSourceIdentity]

    @MainActor
    init(key: LibraryDetailPayloadKey, object: [String: Any], prepareImages: Bool = true) {
        self.key = key
        self.object = object
        imageSourceIdentities = prepareImages ? LibraryRecordDetailView.makeImageSourceIdentities(for: object) : [:]
    }
}

final class LibraryErrorDetailWarmCache {
    @MainActor static let committedEdit = LibraryErrorDetailWarmCache()
    @MainActor static let preparedDoodleWrite = LibraryErrorDetailWarmCache()

    private struct Entry {
        let payload: Data
        let detail: LibraryPreparedErrorDetail
    }

    private var entries: [Entry] = []
    private var reads: [String: UUID] = [:]

    @MainActor
    func rememberCommittedEdit(_ record: StoredRecord, decoded: LibraryDecodedJSONPayload) {
        let detail = LibraryPreparedErrorDetail(key: LibraryDetailPayloadKey(record: record), object: decoded.object)
        entries = [Entry(payload: record.payload, detail: detail)]
    }

    @MainActor
    func rememberDoodleWrite(key: LibraryDetailPayloadKey, payload: Data, decoded: LibraryDecodedJSONPayload) {
        let detail = LibraryPreparedErrorDetail(key: key, object: decoded.object, prepareImages: false)
        entries = [Entry(payload: payload, detail: detail)]
    }

    @MainActor
    func prepared(for record: StoredRecord) -> LibraryPreparedErrorDetail? {
        guard let entry = entries.first(where: {
            $0.detail.key.recordID == record.compoundID && $0.detail.key.updatedAt == record.updatedAt
        }), entry.payload == record.payload else { return nil }
        return entry.detail
    }

    @MainActor
    func warm(_ record: StoredRecord) async {
        let recordID = record.compoundID
        guard reads.count < 2, reads[recordID] == nil, prepared(for: record) == nil else { return }
        let payload = record.payload
        guard payload.count <= 512 * 1024 else { return }
        let key = LibraryDetailPayloadKey(record: record)
        let requestID = UUID()
        reads[recordID] = requestID
        defer {
            if reads[recordID] == requestID { reads.removeValue(forKey: recordID) }
        }
        guard let decoded = await LibraryPayloadDecodeCoordinator.shared.decode(
            key: key.decodeKey, payload: payload, priority: .utility
        ), !Task.isCancelled, reads[recordID] == requestID else { return }
        entries.removeAll { $0.detail.key.recordID == recordID }
        entries.append(Entry(payload: payload, detail: LibraryPreparedErrorDetail(key: key, object: decoded.object)))
        if entries.count > 6 { entries.removeFirst() }
    }

    @MainActor
    func reset() {
        entries.removeAll()
        reads.removeAll()
    }
}

private struct LibraryDetailPageVersion: Equatable {
    let recordID: String
    let payloadKey: LibraryDetailPayloadKey?
    let revision: Int
    let isLoading: Bool
    let showsLoadingHint: Bool
    let didFail: Bool
    let showsMaterial: Bool
    let splitDirection: LibraryDoodleLayoutDirection
    let isShowingSplitDoodle: Bool
    let redoEnabled: Bool
    let redoAttempt: LibraryRedoAttempt
    let showsDelete: Bool
    let showsWordSelection: Bool
    let linkedNotes: [LibraryDetailPayloadKey]
    let tagStarsPayload: Data?
    let scenePhase: ScenePhase
}

private struct LibraryDetailLoadTrigger: Equatable {
    let payloadKey: LibraryDetailPayloadKey?
    let retryCount: Int
}

private enum LibraryDetailPayloadLoadState: Equatable {
    case idle
    case loading(key: LibraryDetailPayloadKey, requestID: UUID)
    case loaded(key: LibraryDetailPayloadKey)
    case failed(key: LibraryDetailPayloadKey?, requestID: UUID, message: String)
}

private struct LibraryDoodleExitRequest {
    enum Action: Equatable {
        case edit
        case reopen
    }

    let recordID: String
    let action: Action
}

struct LibraryRecordDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var doodleSession: LibraryDoodleSession
    @ObservedObject private var tagDisplayPreferences = LibraryTagDisplayPreferences.shared
    @Query(filter: #Predicate<StoredRecord> { record in
        record.collection == "words"
            || record.collection == "errors"
            || record.collection == "exams"
            || record.collection == "notes"
            || record.collection == "keyvalue"
    }) private var records: [StoredRecord]
    let kind: LibraryContentKind
    let scope: LibraryScope
    let onEdit: (String) -> Void
    var onEditPrepared: ((String, LibraryRecordDraft?) -> Void)? = nil
    let onDelete: (String) -> Void
    var onCancelEditRequest: (String) -> Void = { _ in }
    var orderedRecordIDs: [String] = []
    private let cardTapUptime: TimeInterval?
    private let loadOrderedRecordIDs: (() -> [String])?
    private let analysisSetRecord: StoredRecord?
    var onOpenLinkedWord: ((String) -> Void)? = nil
    var onOpenLinkedNote: ((String) -> Void)? = nil
    var onOpenLinkedError: ((String) -> Void)? = nil

    @State private var activeRecordKey: String
    @State private var selectedRecord: StoredRecord
    @State private var resolvedPagerIDs: [String]?
    @State private var loadedPayloadObject: [String: Any]
    @State private var redoActionsAvailable = false
    @State private var redoActionsRecordID: String?
    @State private var imageSourceIdentities: [String: LibraryDetailImageSourceIdentity]
    @State private var loadedPayloadKey: LibraryDetailPayloadKey?
    @State private var doodleReadingVersion: (committedKey: LibraryDetailPayloadKey, readingKey: LibraryDetailPayloadKey)?
    @State private var payloadLoadState: LibraryDetailPayloadLoadState = .idle
    @State private var payloadRetryCount = 0
    @State private var payloadRetryKey: LibraryDetailPayloadKey?
    @State private var questionLoadingHintTrigger: LibraryDetailLoadTrigger?
    @State private var payloadDecodeTask: Task<LibraryDecodedJSONPayload?, Never>?
    @State private var failedPreviewKey: LibraryDetailPayloadKey?
    @State private var failedPreviewText: String?
    @State private var pageContentRevision = 0
    @State private var hasActiveQuestionTextSelection = false
    @State private var lastLocallySavedNoteUpdate: Date?

    @State private var showDelete = false
    @State private var redoPracticeEnabled: Bool
    @StateObject private var noteSession = LibraryInlineNoteSession()
    @State private var redoAttempts: [String: LibraryRedoAttempt] = [:]
    @State private var showWordSelection = false
    @State private var showLinkedWordCreation = false
    @State private var showVerbalKnowledgePointSelection = false
    @State private var verbalKnowledgePointReferences: [LibraryKnowledgePointReference] = []
    @State private var verbalKnowledgePointDisplaySelection = ""
    @State private var showMistakeTagSelection = false
    @State private var mistakeTagReferences: [LibraryKnowledgePointReference] = []
    @State private var mistakeTagDisplaySelection = ""
    @State private var linkedWordDetailTarget: LinkedWordDetailTarget?
    @State private var linkedNoteDetailID: String?
    @State private var linkedQuestionBankContext: QuestionBankQuestionAnalysisContext?
    @State private var resolvedLinkedQuestionKey = ""
    @State private var resolvedLinkedQuestionRecordID = ""
    @State private var resolvedLinkedQuestionObject: [String: Any] = [:]
    @State private var editingAttribute: LibraryDetailAttribute?
    @State private var editingDataAnalysisCauses: LibraryDetailAttribute?
    @State private var detailAttributeSaveError: String?
    @State private var isMaterialPaneOpen = false
    @State private var sharedAnalysisMaterial: LibraryDataAnalysisSetMaterial?
    @State private var sharedAnalysisMaterialFailed = false
    @State private var splitDoodleLayoutDirection: LibraryDoodleLayoutDirection = .vertical
    @State private var splitDoodleErrorMessage: String?
    @State private var backgroundDoodleSaveRequestID: UUID?
    @State private var backgroundDoodleSaveTask: Task<Void, Never>?
    @State private var pendingDoodleExitRequest: LibraryDoodleExitRequest?
    @State private var lastBackgroundDoodleSaveKey: String?
    @State private var pendingEditorRequestID: String?
    @State private var pendingEditorTransitionRecordID: String?
    @State private var isWaitingForNoteSave = false
    @State private var showsNoteSaveProgress = false
    @State private var noteSaveProgressToken: UUID?
    @State private var editorTransitionErrorMessage: String?
    @State private var showsNoteDraftHandlingAction = false
    @State private var pendingDraftRestoreEditorRequestID: String?
    @State private var didHandOffEditRequest = false

    init(
        kind: LibraryContentKind,
        scope: LibraryScope,
        record: StoredRecord,
        preparedErrorDetail: LibraryPreparedErrorDetail? = nil,
        onEdit: @escaping (String) -> Void,
        onEditPrepared: ((String, LibraryRecordDraft?) -> Void)? = nil,
        onDelete: @escaping (String) -> Void,
        onCancelEditRequest: @escaping (String) -> Void = { _ in },
        orderedRecordIDs: [String] = [],
        cardTapUptime: TimeInterval? = nil,
        loadOrderedRecordIDs: (() -> [String])? = nil,
        analysisSetRecord: StoredRecord? = nil,
        onOpenLinkedWord: ((String) -> Void)? = nil,
        onOpenLinkedNote: ((String) -> Void)? = nil,
        onOpenLinkedError: ((String) -> Void)? = nil
    ) {
        self.kind = kind
        self.scope = scope
        self.onEdit = onEdit
        self.onEditPrepared = onEditPrepared
        self.onDelete = onDelete
        self.onCancelEditRequest = onCancelEditRequest
        self.orderedRecordIDs = orderedRecordIDs
        self.cardTapUptime = cardTapUptime
        self.loadOrderedRecordIDs = loadOrderedRecordIDs
        self.analysisSetRecord = analysisSetRecord
        _isMaterialPaneOpen = State(initialValue: analysisSetRecord != nil)
        self.onOpenLinkedWord = onOpenLinkedWord
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenLinkedError = onOpenLinkedError
        _redoPracticeEnabled = State(initialValue: UserDefaults.standard.bool(forKey: "native.library.errors.redoMode"))
        _activeRecordKey = State(initialValue: record.recordID)
        _selectedRecord = State(initialValue: record)
        if let preparedErrorDetail = preparedErrorDetail ?? (kind == .errors
            ? LibraryErrorDetailWarmCache.committedEdit.prepared(for: record) : nil),
           preparedErrorDetail.key == LibraryDetailPayloadKey(record: record) {
            let payload = preparedErrorDetail.object
            _loadedPayloadObject = State(initialValue: payload)
            _loadedPayloadKey = State(initialValue: preparedErrorDetail.key)
            _payloadLoadState = State(initialValue: .loaded(key: preparedErrorDetail.key))
            _imageSourceIdentities = State(initialValue: preparedErrorDetail.imageSourceIdentities)
            _redoActionsAvailable = State(initialValue: kind == .errors && Self.permitsRedo(for: record, payload: payload))
            _redoActionsRecordID = State(initialValue: record.compoundID)
        } else {
            _loadedPayloadObject = State(initialValue: [:])
            _imageSourceIdentities = State(initialValue: [:])
        }
    }

    var body: some View {
        detailBehavior
    }

    private var detailBehavior: some View {
        detailStateTracking
            .task(id: analysisSetRecord?.updatedAt) {
                guard let analysisSetRecord else { return }
                let set = await LibraryDataAnalysisSetRepository.load(analysisSetRecord.payload)
                guard !Task.isCancelled else { return }
                sharedAnalysisMaterial = set?.material
                sharedAnalysisMaterialFailed = set == nil
                pageContentRevision &+= 1
            }
            .task(id: activePayloadLoadTrigger) {
                await loadActivePayload(for: activePayloadLoadTrigger)
            }
            .task(id: activePayloadLoadRequestID) {
                guard let requestID = activePayloadLoadRequestID,
                      case let .loading(key, currentRequestID) = payloadLoadState,
                      currentRequestID == requestID else { return }
                await failPayloadLoadIfTimedOut(key: key, requestID: requestID)
            }
            .task(id: linkedQuestionContextKey) { loadLinkedQuestionContext() }
            .task(id: activePayloadLoadTrigger) {
                guard isWaitingForQuestionContent, !displaysPreviousQuestionSnapshot else { return }
                let trigger = activePayloadLoadTrigger
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled,
                      activePayloadLoadTrigger == trigger,
                      isWaitingForQuestionContent else { return }
                questionLoadingHintTrigger = trigger
            }
            .task(id: payloadDecodeFailed ? activePayloadKey : nil) {
                await loadFailedPayloadPreview()
            }
    }

    private var detailStateTracking: some View {
        detailNavigationDestination
            .onChange(of: activeRecordID) { _, newRecordID in
                pendingDoodleExitRequest = nil
                pendingDraftRestoreEditorRequestID = nil
                hasActiveQuestionTextSelection = false
                lastLocallySavedNoteUpdate = nil
                backgroundDoodleSaveRequestID = nil
                if doodleSession.isPresented, doodleSession.targetRecordID != newRecordID {
                    doodleSession.dismiss(reopenOnSaveFailure: false) { error in
                        if let error { splitDoodleErrorMessage = error }
                    }
                }
                if let pendingEditorRequestID {
                    onCancelEditRequest(pendingEditorTransitionRecordID ?? pendingEditorRequestID)
                    LibraryPerformanceLog.editorTransition(
                        "menu-action",
                        recordID: pendingEditorTransitionRecordID ?? pendingEditorRequestID,
                        details: "cancelled-after-record-change",
                        completes: true,
                        transitionKey: "menu-action"
                    )
                    didHandOffEditRequest = false
                }
                if analysisSetRecord == nil { isMaterialPaneOpen = false }
                redoActionsAvailable = false
                redoActionsRecordID = nil
                pendingEditorRequestID = nil
                pendingEditorTransitionRecordID = nil
                isWaitingForNoteSave = false
                showsNoteSaveProgress = false
                noteSaveProgressToken = nil
                editorTransitionErrorMessage = nil
                didHandOffEditRequest = false
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    backgroundDoodleSaveRequestID = nil
                } else if phase == .background {
                    persistDoodleForBackground()
                }
            }
            .onChange(of: doodleSession.isPresented) { _, isPresented in
                if isPresented { hasActiveQuestionTextSelection = false }
            }
            .onChange(of: doodleSession.isDismissing) { _, isDismissing in
                guard !isDismissing, !doodleSession.isPresented, let request = pendingDoodleExitRequest else { return }
                pendingDoodleExitRequest = nil
                guard request.recordID == activeRecordID, !doodleSession.canRetryCloseSave else { return }
                switch request.action {
                case .edit: requestEdit()
                case .reopen: openDoodle()
                }
            }
    }

    private var detailNavigationDestination: some View {
        detailSheets
            .navigationDestination(item: $linkedNoteDetailID) { id in
                if let note = records.first(where: { $0.collection == "notes" && $0.recordID == id }) {
                    LibraryNoteDocumentView(scope: LibraryScope(subject: note.subject, module: note.module), record: note)
                }
            }
            .navigationDestination(item: $linkedWordDetailTarget) { target in
                if let word = records.first(where: { $0.collection == "words" && $0.recordID == target.recordID }) {
                    WordLibraryRecordDetailView(
                        record: word,
                        onOpenLinkedError: onOpenLinkedError
                    )
                }
            }
    }

    private var detailSheets: some View {
        detailNavigationContainer
            .sheet(isPresented: $showLinkedWordCreation) {
                NavigationStack {
                    LibraryRecordEditorView(
                        kind: .words,
                        scope: LibraryScope(subject: "言语理解", module: "逻辑填空"),
                        onSaved: linkNewWord
                    )
                }
            }
            .sheet(item: $editingAttribute) { attribute in
                LibraryDetailAttributeEditor(attribute: attribute) { value in
                    saveDetailAttribute(attribute, value: value)
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $editingDataAnalysisCauses) { attribute in
                LibraryDataAnalysisCauseEditor(attribute: attribute) { value in
                    saveDetailAttribute(attribute, value: value)
                }
                .presentationDetents([.medium, .large])
            }
    }

    private var detailNavigationContainer: some View {
        detailContent
            .safeAreaInset(edge: .top, spacing: 0) {
                if kind == .errors {
                    VStack(spacing: 0) {
                        errorDetailHeader
                        if let analysisSetRecord, let set = LibraryDataAnalysisSetSummary(record: analysisSetRecord) {
                            analysisSetQuestionPicker(ids: set.questionIDs)
                        }
                    }
                }
            }
            .navigationTitle(detailNavigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(kind == .errors)
            .toolbar {
                if kind != .errors {
                    ToolbarItem(placement: .principal) { detailPrincipalTitle }
                    ToolbarItem(placement: .topBarTrailing) {
                        detailToolbar
                    }
                    .documentToolbarBackground()
                }
            }
            .background(NativeNavigationInteraction(
                blocked: doodleSession.isPresented,
                preservesInteractivePopWithCustomBack: kind == .errors,
                onPageDidAppear: loadOrderedRecordIDs == nil ? nil : resolvePagerOrder
            ))
            .toolbar(kind == .errors ? .hidden : .visible, for: .navigationBar)
            .onAppear {
                if let cardTapUptime, resolvedPagerIDs == nil {
                    LibraryPerformanceLog.mark("detail.card-to-mount", since: cardTapUptime)
                }
                resetEditorRequestAfterReturn()
            }
            .onDisappear(perform: invalidateEditorRequestOnExit)
            .alert(
                Text(splitDoodleErrorMessage == nil
                     ? (showsNoteDraftHandlingAction ? "请先处理这道题的笔记草稿" : "无法打开编辑")
                     : "涂鸦未保存"),
                isPresented: Binding(
                    get: { editorTransitionErrorMessage != nil || splitDoodleErrorMessage != nil },
                    set: {
                        if !$0 {
                            editorTransitionErrorMessage = nil
                            splitDoodleErrorMessage = nil
                            showsNoteDraftHandlingAction = false
                        }
                    }
            )) {
                if showsNoteDraftHandlingAction {
                    Button("处理草稿") {
                        editorTransitionErrorMessage = nil
                        showsNoteDraftHandlingAction = false
                        noteSession.revealNoteBlock()
                    }
                    Button("取消", role: .cancel) {
                        editorTransitionErrorMessage = nil
                        showsNoteDraftHandlingAction = false
                    }
                } else {
                    Button("好", role: .cancel) {
                        editorTransitionErrorMessage = nil
                        splitDoodleErrorMessage = nil
                        showsNoteDraftHandlingAction = false
                    }
                }
            } message: {
                Text(splitDoodleErrorMessage ?? editorTransitionErrorMessage ?? "")
            }
    }

    private var errorDetailHeader: some View {
        HStack(spacing: 8) {
            LibraryErrorDetailBackButton(isBlocked: doodleSession.isPresented) { dismiss() }
            detailPrincipalTitle
            detailToolbar
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(height: 44)
        .padding(.leading, errorDetailHeaderLeadingInset)
        .padding(.trailing, 12)
        .background(Color.white)
    }

    private var errorDetailHeaderLeadingInset: CGFloat {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .pad { return 60 }
        return 12
    }

    private var detailNavigationTitle: String {
        let payloadModule = object["module"] as? String
        return SubjectModuleTitle.errorDetailTitle(
            recordModule: displaysPreviousQuestionSnapshot ? payloadModule ?? record?.module : record?.module,
            payloadModule: payloadModule,
            questionBankModule: displayQuestionBankContext?.typeMapping.module,
            subject: activeSubject
        )
    }

    private var detailPrincipalTitle: some View {
        let module = detailNavigationTitle
        let questionType = canShowReviewContentInCurrentMode ? detailQuestionType : nil
        let accessibilityLabel = questionType.map { "\(module)，\($0)" } ?? module

        return Group {
            if let questionType {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(module)
                        Text("·").foregroundStyle(.secondary)
                        Text(questionType)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.primary.opacity(0.8))
                    }
                    Text(module)
                }
            } else {
                Text(module)
            }
        }
        .font(kind == .errors ? .system(size: 16, weight: .medium) : .system(size: 17, weight: .semibold))
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier("library-detail-principal-title")
    }

    private var detailPageVersion: LibraryDetailPageVersion {
        let key = activePayloadKey
        let readingKey = doodleReadingVersion.flatMap { $0.committedKey == key ? $0.readingKey : nil } ?? key
        return LibraryDetailPageVersion(
            recordID: activeRecordID,
            payloadKey: readingKey,
            revision: pageContentRevision,
            isLoading: isWaitingForQuestionContent,
            showsLoadingHint: showsQuestionLoadingHint,
            didFail: payloadDecodeFailed,
            showsMaterial: showsDetachedDataAnalysisMaterial,
            splitDirection: splitDoodleLayoutDirection,
            isShowingSplitDoodle: showsDetachedDataAnalysisMaterial && doodleSession.isPresented,
            redoEnabled: isRedoPractice,
            redoAttempt: redoAttempt,
            showsDelete: showDelete,
            showsWordSelection: showWordSelection,
            linkedNotes: linkedNoteRecords.map { LibraryDetailPayloadKey(record: $0) },
            tagStarsPayload: LibraryTagStarRepository.record(in: records)?.payload,
            scenePhase: scenePhase
        )
    }

    @ViewBuilder
    private var detailContent: some View {
        let activeRecordKeyBinding = $activeRecordKey
        let pagerIDs = resolvedPagerIDs ?? orderedRecordIDs
        if kind == .errors, (loadOrderedRecordIDs != nil || pagerIDs.count > 1), pagerIDs.contains(activeRecordKey) {
            LibraryHorizontalRecordPager(
                recordIDs: pagerIDs,
                currentRecordID: Binding(
                    get: { activeRecordKey },
                    set: { selectPagedRecord($0) }
                ),
                isPagingEnabled: pagerIDs.count > 1 && canChangeQuestion,
                currentContentVersion: detailPageVersion
            ) { recordID in
                if recordID == activeRecordKeyBinding.wrappedValue {
                    AnyView(
                        detailPageContent
                            .environment(\.modelContext, modelContext)
                            .environment(\.scenePhase, scenePhase)
                    )
                } else if let neighbor = records.first(where: { $0.collection == kind.collection && $0.recordID == recordID }) {
                    AnyView(LibraryRecordSwipePreview(record: neighbor))
                } else {
                    AnyView(Color.white)
                }
            }
        } else {
            detailPageContent
        }
    }

    private var canChangeQuestion: Bool {
        !doodleSession.isPresented && !noteSession.isEditing && !noteSession.hasPendingChanges
            && !hasActiveQuestionTextSelection && !displaysPreviousQuestionSnapshot
    }

    private func analysisSetQuestionPicker(ids: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                let selected = id == activeRecordKey
                Button { selectPagedRecord(id) } label: {
                    Text("\(index + 1)")
                        .font(.system(size: 13, weight: selected ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? AppTheme.accent : Color.primary)
                        .frame(minWidth: 30, minHeight: 28)
                        .background(selected ? AppTheme.accent.opacity(0.12) : Color.clear, in: Capsule())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!orderedRecordIDs.contains(id) || !canChangeQuestion)
                .accessibilityLabel("第 \(index + 1) 题")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier("library-data-analysis-set-question-\(index + 1)")
            }
        }
        .frame(maxWidth: .infinity)
        .background(AppTheme.secondaryBackground)
    }

    private func resolvePagerOrder() {
        guard let loadOrderedRecordIDs else { return }
        if let cardTapUptime, resolvedPagerIDs == nil {
            LibraryPerformanceLog.mark("detail.card-to-appearance", since: cardTapUptime)
        }
        let start = ProcessInfo.processInfo.systemUptime
        let ids = loadOrderedRecordIDs()
        let next = ids.contains(activeRecordKey) ? ids : [activeRecordKey]
        if resolvedPagerIDs != next { resolvedPagerIDs = next }
        LibraryPerformanceLog.markIfSlow("detail.pager.order-after-appearance", since: start)
    }

    private func selectPagedRecord(_ id: String) {
        guard id != activeRecordKey else { return }
        if let next = records.first(where: { $0.collection == kind.collection && $0.recordID == id }) {
            selectedRecord = next
        }
        activeRecordKey = id
    }

    private var detailPageContent: some View {
        GeometryReader { proxy in
            let availableWidth = proxy.size.width.isFinite ? max(0, proxy.size.width) : 0
            let layoutDirection = splitLayoutDirection(for: proxy.size)
            ZStack {
                if showsDetachedDataAnalysisMaterial {
                    dataAnalysisSplitLayout(
                        availableSize: proxy.size,
                        layoutDirection: splitDoodleLayoutDirection
                    )
                } else {
                    detailScrollView(availableWidth: availableWidth)
                }
                detailModal
                    .disabled(displaysPreviousQuestionSnapshot)
                    .allowsHitTesting(!displaysPreviousQuestionSnapshot)
            }
            .onAppear {
                if !doodleSession.isPresented || !doodleSession.isSplitDrawingSession {
                    splitDoodleLayoutDirection = layoutDirection
                }
            }
            .onChange(of: layoutDirection) { _, newDirection in
                handleSplitDoodleLayoutChange(to: newDirection)
            }
            .onChange(of: doodleSession.isPresented) { _, isPresented in
                if !isPresented {
                    handleSplitDoodleLayoutChange(to: layoutDirection)
                }
            }
        }
    }

    @ViewBuilder
    private var payloadStatusBlock: some View {
        if payloadDecodeFailed {
            VStack(alignment: .leading, spacing: 8) {
                NativeStatusCard(
                    title: "错题详情暂时无法读取",
                    detail: payloadLoadFailureMessage,
                    systemImage: "exclamationmark.triangle",
                    color: AppTheme.warning
                )
                Button {
                    retryPayloadLoad()
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 112, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                .accessibilityIdentifier("library-record-detail-payload-retry")
            }
            .accessibilityIdentifier("library-record-detail-payload-error")
        }
    }

    private var questionLoadingPlaceholder: some View {
        Text("正在读取题目…")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 8).stroke(webBorder, lineWidth: 0.8)
            }
            .opacity(showsQuestionLoadingHint ? 1 : 0)
            .accessibilityHidden(!showsQuestionLoadingHint)
            .accessibilityIdentifier("library-record-detail-payload-loading")
    }

    private var showsQuestionLoadingHint: Bool {
        questionLoadingHintTrigger == activePayloadLoadTrigger
    }

    private func detailScrollView(availableWidth: CGFloat) -> some View {
        detailReadingScrollView(availableWidth: availableWidth, separatesDataAnalysisMaterial: false, showsDoodle: true)
    }

    @ViewBuilder
    private func dataAnalysisSplitLayout(
        availableSize: CGSize,
        layoutDirection: LibraryDoodleLayoutDirection
    ) -> some View {
        if layoutDirection == .horizontal {
            let contentWidth = max(0, availableSize.width - 36)
            let materialWidth = contentWidth * 0.49
            let questionWidth = contentWidth - materialWidth
            HStack(alignment: .top, spacing: 12) {
                dataAnalysisMaterialPane(availableWidth: materialWidth)
                    .frame(width: materialWidth)
                    .frame(maxHeight: .infinity)
                detailReadingScrollView(
                    availableWidth: questionWidth,
                    separatesDataAnalysisMaterial: true,
                    showsDoodle: false,
                    splitDoodlePane: .question
                )
                .frame(width: questionWidth)
                .frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.white)
        } else {
            let materialHeight = max(130, availableSize.height * 0.38)
            let contentWidth = max(0, availableSize.width - 16)
            VStack(spacing: 8) {
                dataAnalysisMaterialPane(availableWidth: contentWidth)
                    .frame(height: materialHeight)
                detailReadingScrollView(
                    availableWidth: contentWidth,
                    separatesDataAnalysisMaterial: true,
                    showsDoodle: false,
                    splitDoodlePane: .question
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.white)
        }
    }

    private func dataAnalysisMaterialPane(availableWidth: CGFloat) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text("材料")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("收起材料") { isMaterialPaneOpen = false }
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityIdentifier("library-data-analysis-material-close")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    dataAnalysisMaterialContent(availableWidth: max(1, availableWidth - 24))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .overlay {
                    LibraryDoodleSplitContentLayer(
                        session: doodleSession,
                        targetRecordID: activeRecordID,
                        pane: .material,
                        layoutDirection: splitDoodleLayoutDirection,
                        drawingData: splitDoodleBinding(for: .material),
                        hostNamespace: "library-record-detail"
                    )
                }
            }
            .accessibilityIdentifier("library-data-analysis-material-scroll")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
        }
    }

    private func detailReadingScrollView(
        availableWidth: CGFloat,
        separatesDataAnalysisMaterial: Bool,
        showsDoodle: Bool,
        splitDoodlePane: LibraryDoodlePane? = nil
    ) -> some View {
        let readingColumnWidth = min(availableWidth.isFinite ? max(0, availableWidth) : 0, 920)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if payloadDecodeFailed {
                    payloadStatusBlock
                    if failedPreviewKey == activePayloadKey, let failedPreviewText {
                        Text(failedPreviewText)
                            .font(.system(size: 14.5))
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if isWaitingForQuestionContent && !displaysPreviousQuestionSnapshot {
                    questionLoadingPlaceholder
                } else {
                    if kind == .errors {
                        errorClassificationAndMasteryRow
                    }
                    reviewContent(metadata)
                    if kind == .errors && isDataAnalysis {
                        if !separatesDataAnalysisMaterial {
                            dataAnalysisMaterialContent(availableWidth: max(1, readingColumnWidth - 32))
                        }
                        questionBlock
                        if analysisSetRecord != nil {
                            imagesBlock(availableWidth: max(0, readingColumnWidth - 32))
                        }
                    } else {
                        questionBankMaterialBlock
                        questionBlock
                        imagesBlock(availableWidth: max(0, readingColumnWidth - 32))
                    }
                    optionsBlock
                    if isRedoPractice {
                        redoFeedbackBlock
                    }
                    reviewContent(answerAndSource)
                    reviewContent(explanationBlock)
                    reviewContent(comparisonBlock)
                    reviewContent(linkedNoteBlock)
                    reviewContent(linkedErrorBlock)
                    reviewContent(reviewBlock)
                    reviewContent(noteBlock)
                    reviewContent(dateBlock)
                }
            }
            .disabled(displaysPreviousQuestionSnapshot)
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .padding(.bottom, 14)
            .frame(width: readingColumnWidth, alignment: .leading)
            .overlay {
                if let splitDoodlePane {
                    LibraryDoodleSplitContentLayer(
                        session: doodleSession,
                        targetRecordID: activeRecordID,
                        pane: splitDoodlePane,
                        layoutDirection: splitDoodleLayoutDirection,
                        drawingData: splitDoodleBinding(for: splitDoodlePane),
                        hostNamespace: "library-record-detail"
                    )
                } else if showsDoodle {
                    LibraryDoodleContentLayer(
                        session: doodleSession,
                        targetRecordID: activeRecordID,
                        canvasHostID: "library-record-detail|\(activeRecordID)",
                        batchesStrokePublications: kind == .errors
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.white)
        .accessibilityIdentifier(displayQuestionBankContext.map {
            "question-bank-detail-scroll-\($0.question.id)"
        } ?? (separatesDataAnalysisMaterial ? "library-record-detail-question-scroll" : "library-record-detail-scroll"))
    }

    @ViewBuilder
    private var dataAnalysisMaterialAction: some View {
        if kind == .errors, isDataAnalysis, hasDataAnalysisMaterial, !isMaterialPaneOpen {
            Button {
                isMaterialPaneOpen = true
            } label: {
                Label("弹出材料", systemImage: "rectangle.split.2x1")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary, lineWidth: 0.75))
            }
            .buttonStyle(LibraryMaterialActionButtonStyle())
            .accessibilityIdentifier("library-data-analysis-material-open")
        }
    }

    private var hasDataAnalysisMaterial: Bool {
        if analysisSetRecord != nil { return true }
        return !(firstText(["dataAnalysisMaterialText"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !imageValues.isEmpty
    }

    private var showsDetachedDataAnalysisMaterial: Bool {
        kind == .errors && isDataAnalysis && hasDataAnalysisMaterial && isMaterialPaneOpen
    }

    private func splitLayoutDirection(for size: CGSize) -> LibraryDoodleLayoutDirection {
        size.width >= 900 && size.width > size.height ? .horizontal : .vertical
    }

    private func handleSplitDoodleLayoutChange(to newDirection: LibraryDoodleLayoutDirection) {
        guard newDirection != splitDoodleLayoutDirection else { return }
        guard isMaterialPaneOpen, doodleSession.isPresented, doodleSession.isSplitDrawingSession else {
            splitDoodleLayoutDirection = newDirection
            return
        }

        if !doodleSession.isDismissing {
            doodleSession.dismiss(reopenOnSaveFailure: false, completion: nil)
        }
    }

    private func splitDoodleStorageKey(
        pane: LibraryDoodlePane,
        layout: LibraryDoodleLayoutDirection
    ) -> String {
        LibraryDoodleSession.splitDrawingStorageKey(pane: pane, layout: layout)
    }

    private func splitDoodleBinding(for pane: LibraryDoodlePane) -> Binding<String> {
        let layout = splitDoodleLayoutDirection
        let session = doodleSession
        let recordID = activeRecordID
        return Binding(
            get: { session.splitDrawingData(for: pane, layout: layout) },
            set: { value in
                session.updateSplitDrawingData(value, for: pane, layout: layout, recordID: recordID)
            }
        )
    }

    private func storedSplitDoodleValues(in payload: [String: Any]) -> [String: String] {
        let storedByLayout = payload["splitDoodleDrawings"] as? [String: Any] ?? [:]
        var values: [String: String] = [:]
        for layout in LibraryDoodleLayoutDirection.allCases {
            let storedByPane = storedByLayout[layout.rawValue] as? [String: Any] ?? [:]
            for pane in LibraryDoodlePane.allCases {
                values[splitDoodleStorageKey(pane: pane, layout: layout)] = storedByPane[pane.rawValue] as? String ?? ""
            }
        }
        return values
    }

    private func saveSplitDoodleChanges(
        record: StoredRecord,
        context: ModelContext,
        session: LibraryDoodleSession
    ) async -> String? {
        let changedValues = session.pendingSplitDrawingValues()
        guard !changedValues.isEmpty else { return nil }
        let generation = session.presentationGeneration
        guard let error = await LibraryDoodlePersistence.saveSplitDrawings(
            record: record,
            context: context,
            drawingValues: changedValues,
            onCommitted: adoptCommittedDoodle
        ) else {
            if session.splitDrawingRecordID == record.compoundID,
               session.presentationGeneration == generation {
                session.markSplitDrawingValuesSaved(changedValues)
            }
            return nil
        }
        return error
    }

    @ViewBuilder
    private var detailModal: some View {
        if showDelete {
            NativeDeleteDialog(
                title: "删除错题",
                message: "删除后无法在 App 内恢复。",
                onDelete: { showDelete = false; onDelete(activeRecordKey) },
                onCancel: { showDelete = false }
            )
        } else if showVerbalKnowledgePointSelection {
            VerbalReasoningKnowledgePointSelectionDialog(
                subject: activeSubject,
                currentModule: activeModule,
                currentTypeID: object["errorTypeID"] as? String,
                tagKind: .knowledgePoint,
                selection: $verbalKnowledgePointReferences,
                legacyDisplaySelection: $verbalKnowledgePointDisplaySelection,
                onClose: { showVerbalKnowledgePointSelection = false },
                onTagMutation: applyDetailKnowledgePointMutation,
                onCommit: saveDetailKnowledgePointReferences
            )
        } else if showMistakeTagSelection {
            VerbalReasoningKnowledgePointSelectionDialog(
                subject: activeSubject,
                currentModule: activeModule,
                currentTypeID: object["errorTypeID"] as? String,
                tagKind: .mistakeTag,
                selection: $mistakeTagReferences,
                legacyDisplaySelection: $mistakeTagDisplaySelection,
                onClose: { showMistakeTagSelection = false },
                onTagMutation: applyDetailMistakeTagMutation,
                onCommit: saveDetailMistakeTagReferences
            )
        } else if showWordSelection {
            LibraryRelationSelectionDialog(
                collection: "words",
                candidates: records.filter {
                    LibraryRelationCandidateScope.includes(
                        candidateCollection: $0.collection,
                        targetCollection: "words"
                    )
                },
                selection: linkedWordSelection,
                onClose: { showWordSelection = false },
                onCreateWord: {
                    showWordSelection = false
                    showLinkedWordCreation = true
                }
            )
        }
    }

    private var detailToolbar: some View {
        HStack(spacing: 8) {
            LibraryReadingModeToggle(
                isRedoPractice: $redoPracticeEnabled,
                isEnabled: supportsRedoMode && !isPayloadLoading && !payloadDecodeFailed,
                placement: .detail
            )
            .accessibilityIdentifier("library-detail-reading-mode")

            doodleToolbarButton
                .frame(width: 44, height: 44)
                .opacity(doodleSession.showsInteractionOverlay ? 0 : 1)
                .disabled(doodleSession.showsInteractionOverlay || !canOpenDoodle)
                .accessibilityHidden(doodleSession.showsInteractionOverlay)

            ZStack {
                let showsMenu = isQuestionActionsMenuVisible && toolbarSaveProgress == nil
                questionActionsMenu
                    .opacity(showsMenu ? 1 : 0)
                    .disabled(!showsMenu || pendingEditorRequestID != nil || displaysPreviousQuestionSnapshot)
                    .accessibilityHidden(!showsMenu)
                if let toolbarSaveProgress {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(toolbarSaveProgress)
                }
            }
            .frame(width: 44, height: 44)
        }
        .frame(minHeight: 44)
        .onAppear {
            LibraryPerformanceLog.event(
                "detail.toolbar-mounted id=\(LibraryPerformanceLog.shortIdentifier(activeRecordID))",
                minimumInterval: 0
            )
        }
        .onDisappear {
            LibraryPerformanceLog.event(
                "detail.toolbar-unmounted id=\(LibraryPerformanceLog.shortIdentifier(activeRecordID))"
            )
        }
    }

    private var isQuestionActionsMenuVisible: Bool {
        !doodleSession.showsInteractionOverlay
    }

    private var toolbarSaveProgress: String? {
        guard isQuestionActionsMenuVisible else { return nil }
        if pendingDoodleExitRequest?.action == .edit { return "正在保存涂鸦" }
        return showsNoteSaveProgress ? "正在保存笔记" : nil
    }

    private var canOpenDoodle: Bool {
        !isPayloadLoading && !payloadDecodeFailed && !doodleSession.canRetryCloseSave
    }

    private var doodleToolbarButton: some View {
        Button(action: openDoodle) {
            ZStack {
                if pendingDoodleExitRequest?.action == .reopen {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "pencil.and.scribble")
                        .font(.system(size: 19, weight: .medium))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
            .foregroundStyle(AppTheme.accent)
            .buttonStyle(NativeToolbarPressStyle(highlightDiameter: 30))
            .accessibilityLabel("涂鸦")
        .accessibilityIdentifier("library-detail-doodle")
            .disabled(!canOpenDoodle)
    }

    private var questionActionsMenu: some View {
        Menu {
            Button {
                requestEdit()
            } label: {
                Label("编辑错题", systemImage: "pencil")
            }
            .disabled(pendingEditorRequestID != nil)
            if let record, let link = NativeRichTextWrongQuestionURL.make(for: record.recordID) {
                Button("复制链接", systemImage: "link") {
                    UIPasteboard.general.string = link.absoluteString
                }
            }
            if record?.dataAnalysisSetID == nil {
                Button(role: .destructive) {
                    noteSession.finish { saved in
                        if saved { showDelete = true }
                    }
                } label: {
                    Label("删除错题", systemImage: "trash")
                }
                .disabled(doodleSession.isDismissing)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("题目操作")
        .accessibilityIdentifier("library-record-actions")
        .frame(width: 44, height: 44)
    }

    private func requestEdit() {
        guard pendingEditorRequestID == nil else { return }
        if doodleSession.isDismissing, doodleSession.targetRecordID == activeRecordID {
            pendingDoodleExitRequest = LibraryDoodleExitRequest(recordID: activeRecordID, action: .edit)
            return
        }
        guard !doodleSession.isPresented else { return }
        let requestID = activeRecordKey
        if noteSession.isRestoringDraft {
            guard pendingDraftRestoreEditorRequestID != requestID else { return }
            pendingDraftRestoreEditorRequestID = requestID
            noteSession.whenDraftRestoreSettles {
                guard self.pendingDraftRestoreEditorRequestID == requestID else { return }
                self.pendingDraftRestoreEditorRequestID = nil
                guard self.activeRecordKey == requestID,
                      self.record?.recordID == requestID,
                      !self.doodleSession.isPresented else { return }
                self.requestEdit()
            }
            return
        }
        guard !isPayloadLoading, !payloadDecodeFailed,
              loadedPayloadKey == activePayloadKey || justCommittedDetail != nil else {
            editorTransitionErrorMessage = "题目仍在载入或内容无法读取，请稍后重试。"
            return
        }
        guard !noteSession.hasPendingChanges else {
            if noteSession.isEditing {
                editorTransitionErrorMessage = "错题笔记仍在编辑中，请先点击右上角“完成”保存后再编辑题目。"
                showsNoteDraftHandlingAction = false
            } else {
                editorTransitionErrorMessage = "请先处理这道题的笔记草稿，再打开题目编辑。"
                showsNoteDraftHandlingAction = true
            }
            return
        }
        let transitionRecordID = record?.recordID ?? requestID
        pendingEditorRequestID = requestID
        pendingEditorTransitionRecordID = transitionRecordID
        isWaitingForNoteSave = false
        showsNoteSaveProgress = false
        noteSaveProgressToken = nil
        editorTransitionErrorMessage = nil
        LibraryPerformanceLog.editorTransition(
            "menu-action",
            recordID: transitionRecordID,
            details: "edit-request",
            begins: true,
            transitionKey: "menu-action"
        )

        guard noteSession.isEditing || noteSession.hasPendingChanges else {
            handoffEditRequest(
                requestID: requestID,
                transitionRecordID: transitionRecordID,
                detail: "note-clean-fast-path",
                preparedDraft: makePreparedEditDraft()
            )
            return
        }

        LibraryPerformanceLog.editorTransition(
            "menu-note-finish",
            recordID: transitionRecordID,
            details: "waiting-for-note-save",
            begins: true,
            transitionKey: "note-finish"
        )
        isWaitingForNoteSave = true
        let progressToken = UUID()
        noteSaveProgressToken = progressToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard noteSaveProgressToken == progressToken,
                  pendingEditorRequestID == requestID,
                  isWaitingForNoteSave else { return }
            showsNoteSaveProgress = true
        }
        noteSession.finish { saved in
            self.isWaitingForNoteSave = false
            self.showsNoteSaveProgress = false
            self.noteSaveProgressToken = nil
            LibraryPerformanceLog.editorTransition(
                "menu-note-finish",
                recordID: transitionRecordID,
                details: "saved=\(saved)",
                completes: true,
                transitionKey: "note-finish"
            )
            guard self.pendingEditorRequestID == requestID, self.activeRecordKey == requestID else { return }
            guard saved else {
                self.editorTransitionErrorMessage = self.noteSession.finishFailureMessage
                    ?? "笔记尚未成功保存，编辑页面没有打开。"
                self.pendingEditorRequestID = nil
                self.pendingEditorTransitionRecordID = nil
                LibraryPerformanceLog.editorTransition(
                    "menu-action",
                    recordID: transitionRecordID,
                    details: "note-save-failed",
                    completes: true,
                    transitionKey: "menu-action"
                )
                return
            }
            self.handoffEditRequest(
                requestID: requestID,
                transitionRecordID: transitionRecordID,
                detail: "note-saved",
                preparedDraft: self.makePreparedEditDraft()
            )
        }
    }

    private func makePreparedEditDraft() -> LibraryRecordDraft? {
        guard let record, let key = activePayloadKey, !payloadDecodeFailed else { return nil }
        if let committed = justCommittedDetail {
            return LibraryRecordDraft(kind: kind, scope: scope, record: record, originalObject: committed.object)
        }
        guard loadedPayloadKey == key else { return nil }
        return LibraryRecordDraft(kind: kind, scope: scope, record: record, originalObject: loadedPayloadObject)
    }

    private func handoffEditRequest(
        requestID: String,
        transitionRecordID: String,
        detail: String,
        preparedDraft: LibraryRecordDraft? = nil
    ) {
        guard pendingEditorRequestID == requestID, activeRecordKey == requestID else { return }
        didHandOffEditRequest = true
        if let onEditPrepared {
            onEditPrepared(requestID, preparedDraft)
        } else {
            onEdit(requestID)
        }
        LibraryPerformanceLog.editorTransition(
            "menu-action",
            recordID: transitionRecordID,
            details: detail,
            completes: true,
            transitionKey: "menu-action"
        )
    }

    private func cancelPendingEditorRequest() {
        guard let requestID = pendingEditorRequestID else { return }
        let wasHandedOff = didHandOffEditRequest
        let transitionRecordID = pendingEditorTransitionRecordID ?? requestID
        pendingEditorRequestID = nil
        pendingEditorTransitionRecordID = nil
        isWaitingForNoteSave = false
        showsNoteSaveProgress = false
        noteSaveProgressToken = nil
        didHandOffEditRequest = false
        onCancelEditRequest(transitionRecordID)
        if !wasHandedOff {
            LibraryPerformanceLog.editorTransition(
                "menu-action",
                recordID: transitionRecordID,
                details: "cancelled-before-navigation",
                completes: true,
                transitionKey: "menu-action"
            )
        }
    }

    private func resetEditorRequestAfterReturn() {
        pendingDraftRestoreEditorRequestID = nil
        guard pendingEditorRequestID != nil else { return }
        pendingEditorRequestID = nil
        pendingEditorTransitionRecordID = nil
        isWaitingForNoteSave = false
        showsNoteSaveProgress = false
        noteSaveProgressToken = nil
        didHandOffEditRequest = false
    }

    private func invalidateEditorRequestOnExit() {
        pendingDoodleExitRequest = nil
        pendingDraftRestoreEditorRequestID = nil
        guard let pendingEditorRequestID else { return }
        let wasHandedOff = didHandOffEditRequest
        let transitionRecordID = pendingEditorTransitionRecordID ?? pendingEditorRequestID
        self.pendingEditorRequestID = nil
        pendingEditorTransitionRecordID = nil
        isWaitingForNoteSave = false
        showsNoteSaveProgress = false
        noteSaveProgressToken = nil
        didHandOffEditRequest = false
        onCancelEditRequest(transitionRecordID)
        if !wasHandedOff {
            LibraryPerformanceLog.editorTransition(
                "menu-action",
                recordID: transitionRecordID,
                details: "cancelled-after-detail-exit",
                completes: true,
                transitionKey: "menu-action"
            )
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 7) {
            let isDifficult = (object["isDifficult"] as? Bool) ?? (object["isDifficult"] as? NSNumber)?.boolValue ?? false
            let needsReview = (object["needsReview"] as? Bool) ?? (object["needsReview"] as? NSNumber)?.boolValue ?? false
            if isDifficult || needsReview || displayQuestionBankContext != nil {
                HStack(spacing: 6) {
                    if isDifficult || displayQuestionBankContext?.currentQuestion.isDifficult == true {
                        editableMetadataBadge(
                            "难题",
                            color: AppTheme.danger,
                            key: "isDifficult",
                            value: isDifficult ? "是" : "否",
                            choices: ["否", "是"]
                        )
                    }
                    if needsReview || displayQuestionBankContext?.currentQuestion.needsReview == true {
                        editableMetadataBadge(
                            "待复习",
                            color: AppTheme.warning,
                            key: "needsReview",
                            value: needsReview ? "是" : "否",
                            choices: ["否", "是"]
                        )
                    }
                }
            }
            if isQuantityRelations {
                metadataTextLine("题目结构", value: firstText(["quantityStructure"]) ?? "")
                if showsKnowledgePointAttribute {
                    metadataTagLine("考点", values: knowledgePoints, emphasis: .strong, tagKind: .knowledgePoint)
                }
                if showsMistakeTagAttribute {
                    metadataTagLine(ManagedTagKind.mistakeTag.displayTitle, values: mistakeTags, emphasis: .strong, tagKind: .mistakeTag)
                }
                quantityErrorCauseMetadata
            } else {
                if displayQuestionBankContext != nil, !activeModule.isEmpty,
                   !(kind == .errors && isDataAnalysis) {
                    metadataTextLine("题型", value: activeModule)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("question-bank-detail-question-type")
                }
                if showsKnowledgePointAttribute {
                    metadataTagLine(knowledgePointLabel, values: knowledgePoints, emphasis: .strong, tagKind: .knowledgePoint)
                }
                if showsMistakeTagAttribute {
                    metadataTagLine(ManagedTagKind.mistakeTag.displayTitle, values: mistakeTags, emphasis: .strong, tagKind: .mistakeTag)
                }
                dataAnalysisCauseMetadata
                if isGraphReasoning {
                    metadataTextLine("图形规律", value: firstText(["graphRule", "patternRule"]) ?? "")
                    metadataTextLine("识别思路", value: firstText(["recognition", "recognitionPath"]) ?? "")
                }
            }
            let reminder = firstText(["reminder"]) ?? ""
            if !isAnalogyReasoning || !reminder.isEmpty {
                metadataTextLine(isAnalogyReasoning ? "常识" : "提醒", value: reminder)
            }
        }
    }

    @ViewBuilder private var questionBankMaterialBlock: some View {
        if let context = displayQuestionBankContext, let material = context.material {
            VStack(alignment: .leading, spacing: 9) {
                Text("共用材料")
                    .font(AppTheme.sectionTitleFont)
                if !material.text.isEmpty {
                    if isDataAnalysis {
                        LibraryDataAnalysisMaterialText(source: material.text)
                    } else {
                        Text(verbatim: material.text)
                            .font(AppTheme.questionTextFont)
                            .lineSpacing(AppTheme.questionLineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !material.imageAssetID.isEmpty,
                   let asset = context.assetsByID[material.imageAssetID] {
                    LegacyQuestionBankAssetImage(asset: asset, sizing: .material)
                }
                ForEach(Array(context.materialSourceRows.enumerated()), id: \.offset) { _, row in
                    supportingLine("材料来源", value: row, systemImage: "books.vertical.fill")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(detailBackground, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder private func dataAnalysisMaterialContent(availableWidth: CGFloat) -> some View {
        if let analysisSetRecord {
            if let material = sharedAnalysisMaterial {
                dataAnalysisMaterialBlock(material.text)
                LibraryDataAnalysisSetImages(
                    images: material.images, identity: analysisSetRecord.recordID,
                    version: analysisSetRecord.updatedAt ?? .distantPast, availableWidth: availableWidth
                )
            } else if sharedAnalysisMaterialFailed {
                Text("无法读取共用材料").foregroundStyle(.secondary)
            } else {
                ProgressView("正在读取共用材料")
            }
        } else {
            dataAnalysisMaterialBlock(firstText(["dataAnalysisMaterialText"]) ?? "")
            imagesBlock(availableWidth: availableWidth)
        }
    }

    @ViewBuilder private func dataAnalysisMaterialBlock(_ material: String) -> some View {
        if !material.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                LibraryDataAnalysisMaterialText(source: material)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
            }
        }
    }

    @ViewBuilder private func imagesBlock(availableWidth: CGFloat) -> some View {
        if !imageValues.isEmpty {
            let widthFractions = LibraryImageDisplaySetting.widthFractions(
                from: object["imageDisplayMetadata"],
                count: imageValues.count
            )
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(imageValues.enumerated()), id: \.offset) { index, source in
                    let metadata = (object["imageDisplayMetadata"] as? [[String: Any]] ?? [])
                    let imageMetadataID = index < metadata.count ? (metadata[index]["id"] as? String ?? "") : ""
                    if let asset = displayQuestionBankContext?.assetsByID[source] {
                        LegacyQuestionBankAssetImage(asset: asset, sizing: .stem)
                            .frame(maxWidth: max(1, availableWidth * CGFloat(widthFractions[index])), alignment: .leading)
                    } else {
                        LibraryDetailImage(
                            source: source,
                            cacheKey: imageCacheKey(kind: "image", index: index, source: source, metadataID: imageMetadataID),
                            availableWidth: availableWidth,
                            widthFraction: widthFractions[index],
                            showsFrame: false
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 3)
        }
    }

    @ViewBuilder private var questionBlock: some View {
        if let rawQuestion = firstText(["question", "title", "name", "text", "content"]) {
            let text = cleanMultiline(rawQuestion)
            if !text.isEmpty { questionTextView(text) }
        }
    }

    private func questionTextView(_ text: String) -> some View {
        LibrarySelectableQuestionText(
            text: text,
            identity: "\(questionSelectionIdentity)|stem",
            font: .systemFont(ofSize: 14.5, weight: .regular),
            lineSpacing: 5,
            onInteractionStateChange: { hasActiveQuestionTextSelection = $0 }
        )
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(webBorder, lineWidth: 0.8)
        }
        .accessibilityIdentifier(
            displayQuestionBankContext.map { "question-bank-detail-stem-\($0.question.id)" }
                ?? "library-record-detail-stem"
        )
    }

    @ViewBuilder private var optionsBlock: some View {
        let options = stringArray("options") ?? []
        let optionImages = optionImageValues
        let optionWidths = LibraryImageDisplaySetting.optionWidthFractions(
            LibraryImageDisplaySetting.optionWidthValues(from: object["optionImageWidthFractions"]), images: optionImages
        )
        let optionCount = max(options.count, optionImages.count)
        if optionCount > 0 {
            VStack(spacing: 8) {
                ForEach(0..<optionCount, id: \.self) { index in
                    let option = index < options.count ? options[index] : ""
                    let optionImage = index < optionImages.count ? optionImages[index] : ""
                    let letter = String(UnicodeScalar(65 + index)!)
                    let canShowCurrentFeedback = isRedoPractice && redoAttempt.submitted
                    let correct = isRedoPractice
                        ? (canShowCurrentFeedback && answerLetters.contains(letter))
                        : answerLetters.contains(letter)
                    let chosen = isRedoPractice
                        ? redoAttempt.selectedLetters.contains(letter)
                        : userAnswerLetters.contains(letter)
                    let hasText = !clean(option).isEmpty
                    let answerAction: (() -> Void)? = isRedoPractice && !redoAttempt.submitted ? {
                        updateRedoAttempt(activeRecordID) { attempt in
                            if answerLetters.count == 1 {
                                attempt.selectedLetters = [letter]
                            } else if attempt.selectedLetters.contains(letter) {
                                attempt.selectedLetters.remove(letter)
                            } else {
                                attempt.selectedLetters.insert(letter)
                            }
                            attempt.submitted = !answerLetters.isEmpty
                        }
                    } : nil
                    let row = optionRow(
                        option,
                        image: optionImage,
                        letter: letter,
                        index: index,
                        imageWidthFraction: index < optionWidths.count ? optionWidths[index] : LibraryImageDisplaySetting.maximumWidthFraction,
                        hasText: hasText,
                        correct: correct,
                        chosen: chosen,
                        answerAction: answerAction,
                        onTextSelectionStateChange: { hasActiveQuestionTextSelection = $0 }
                    )
                    let paddedRow = row
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    Group {
                        if let answerAction {
                            paddedRow
                                .background {
                                    Button(action: answerAction) {
                                        Color.clear.contentShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHidden(true)
                                }
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("选项\(letter)：\(clean(option))")
                                .accessibilityAddTraits(chosen ? .isSelected : [])
                                .accessibilityAction(named: Text("选择选项\(letter)")) {
                                    answerAction()
                                }
                        } else {
                            paddedRow
                        }
                    }
                    .background(optionBackground(correct: correct, chosen: chosen), in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                optionBorderColor(correct: correct, chosen: chosen),
                                lineWidth: (chosen || correct) ? 1 : 0.8
                            )
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func optionRow(
        _ option: String,
        image: String,
        letter: String,
        index: Int,
        imageWidthFraction: Double,
        hasText: Bool,
        correct: Bool,
        chosen: Bool,
        answerAction: (() -> Void)?,
        onTextSelectionStateChange: @escaping (Bool) -> Void
    ) -> some View {
        let marker = StudyOptionMarker(
            letter: letter,
            state: optionMarkerState(correct: correct, chosen: chosen),
            diameter: 26,
            font: .system(size: 14)
        )
        return HStack(
            alignment: StudyOptionRowLayout.verticalAlignment(hasText: hasText),
            spacing: 8
        ) {
            if let answerAction {
                Button(action: answerAction) { marker }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
            } else {
                marker
            }
            VStack(alignment: .leading, spacing: 8) {
                if hasText {
                    LibrarySelectableQuestionText(
                        text: cleanMultiline(option),
                        identity: "\(questionSelectionIdentity)|option|\(letter)",
                        font: .systemFont(ofSize: 15, weight: .regular),
                        lineSpacing: 5.5,
                        onTap: answerAction,
                        onInteractionStateChange: onTextSelectionStateChange
                    )
                }
                if !image.isEmpty {
                    if let answerAction {
                        Button(action: answerAction) { sizedOptionImage(image, index: index, widthFraction: imageWidthFraction) }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                    } else {
                        sizedOptionImage(image, index: index, widthFraction: imageWidthFraction)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.firstTextBaseline) { dimensions in
                dimensions[.firstTextBaseline]
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func sizedOptionImage(_ image: String, index: Int, widthFraction: Double) -> some View {
        if widthFraction < LibraryImageDisplaySetting.maximumWidthFraction {
            LibraryOptionImageWidthLayout(widthFraction: widthFraction) {
                optionImageView(image, index: index)
            }
        } else {
            optionImageView(image, index: index)
        }
    }

    @ViewBuilder
    private func optionImageView(_ image: String, index: Int) -> some View {
        if let asset = displayQuestionBankContext?.assetsByID[image] {
            LegacyQuestionBankAssetImage(asset: asset, sizing: .option)
        } else {
            let optionImageIDs = object["optionImageIDs"] as? [String] ?? []
            let optionImageID = optionImageIDs.indices.contains(index) ? optionImageIDs[index] : ""
            LibraryDetailImage(
                source: image,
                cacheKey: imageCacheKey(kind: "option", index: index, source: image, metadataID: optionImageID),
                availableWidth: nil,
                widthFraction: LibraryImageDisplaySetting.maximumWidthFraction
            )
        }
    }

    private var answerAndSource: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let accuracy = formattedAccuracy {
                supportingLine("参考正确率", value: accuracy, systemImage: "chart.bar.fill")
            }
            questionSourceBlock
        }
        .padding(.top, 4)
    }

    @ViewBuilder private var questionSourceBlock: some View {
        if !questionSourceRows.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("题目来源", systemImage: "books.vertical.fill")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                Text(questionSourceRows.joined(separator: " · "))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("question-source-rows")
            .padding(.vertical, 2)
        }
    }

    private var questionSourceRows: [String] {
        if let context = displayQuestionBankContext, !context.sourceRows.isEmpty {
            return context.sourceRows
        }
        if kind == .errors, scope.reviewSource == .mock {
            let examID = firstText(["sourceExamId"]) ?? ""
            let examObject = records.first(where: { $0.collection == "exams" && $0.recordID == examID })?.indexObject
            let linkedTitle = [examObject?["name"] as? String, examObject?["title"] as? String]
                .compactMap { $0 }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let title = clean(firstText(["sourceExamTitle", "mockExamTitle"]) ?? linkedTitle ?? "")
            let cleanedNumber = firstText(["questionNumber"]).map { clean($0) } ?? ""
            let number = cleanedNumber.isEmpty ? nil : cleanedNumber
            let questionNumber = number.map { $0.contains("第") || $0.contains("题") ? $0 : "第\($0)题" }
            return [([title.isEmpty ? "未关联套卷" : title] + (questionNumber.map { [$0] } ?? [])).joined(separator: " · ")]
        }
        guard let source = firstText(["questionSource", "source"]) else {
            if kind == .errors, scope.reviewSource == .real {
                let cleanedNumber = firstText(["questionNumber"]).map { clean($0) } ?? ""
                let number = cleanedNumber.isEmpty ? nil : cleanedNumber
                let displayNumber = number.map { $0.contains("第") || $0.contains("题") ? $0 : "第\($0)题" }
                return [(["真题来源未填写"] + (displayNumber.map { [$0] } ?? [])).joined(separator: " · ")]
            }
            if kind == .errors, scope.reviewSource == .pending { return ["来源待确认"] }
            return []
        }
        let fallbackNumber = sourceQuestionNumber(in: firstText(["questionNumber"]) ?? "")
        var seen = Set<String>()
        return source.components(separatedBy: .newlines).compactMap { rawRow in
            let cleanedRow = clean(rawRow)
            guard !cleanedRow.isEmpty else { return nil }
            let number = sourceQuestionNumber(in: cleanedRow) ?? fallbackNumber
            let fileNameInput = cleanedRow.replacingOccurrences(
                of: #"[·／/\-\s]*(?:原)?第?\s*\d+\s*题"#,
                with: "",
                options: .regularExpression
            )
            let fileName = QuestionBankSourceDisplay.cleanedFileName(fileNameInput)
            guard !fileName.isEmpty else { return nil }
            let row = number.map { "\(fileName)·第\($0)题" } ?? fileName
            return seen.insert(row).inserted ? row : nil
        }
    }

    private func sourceQuestionNumber(in value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }) { return trimmed }
        guard let range = trimmed.range(
            of: #"(?:原)?第?\s*\d+\s*题"#,
            options: .regularExpression
        ) else { return nil }
        let digits = String(trimmed[range].filter { $0.isNumber })
        return digits.isEmpty ? nil : digits
    }

    @ViewBuilder private var explanationBlock: some View {
        if let explanation = firstText(["explanation"]),
           !clean(explanation).isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("解析", systemImage: "text.book.closed")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(cleanMultiline(explanation))
                    .font(.system(size: 14))
                    .lineSpacing(5)
                    .textSelection(.enabled)
            }
            .padding(.top, 5)
        }
    }

    @ViewBuilder private var comparisonBlock: some View {
        let words = linkedWordRecords
        if isLogicFillError || !words.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("关联词语库")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    if isLogicFillError {
                        Button("选择关联") { showWordSelection = true }
                            .font(.system(size: 12, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(AppTheme.accent)
                    }
                }
                if words.isEmpty {
                    Text("尚未关联词语，可在这里直接选择词语库内容")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
                ForEach(words, id: \.compoundID) { word in
                    relatedRecordRow(LibraryRecordSnapshot(record: word)) {
                        if let onOpenLinkedWord { onOpenLinkedWord(word.recordID) }
                        else { linkedWordDetailTarget = LinkedWordDetailTarget(recordID: word.recordID) }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private var linkedNoteRecords: [StoredRecord] {
        let ids = kind == .errors ? LibraryRecordSnapshot.linkedNoteIDs(in: object) : []
        guard !ids.isEmpty else { return [] }
        let wanted = Set(ids)
        let byID = Dictionary(uniqueKeysWithValues: records.lazy
            .filter { $0.collection == "notes" && wanted.contains($0.recordID) }
            .map { ($0.recordID, $0) })
        return ids.compactMap { byID[$0] }
    }

    @ViewBuilder private var linkedNoteBlock: some View {
        let notes = linkedNoteRecords
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("关联笔记").font(.system(size: 13, weight: .medium))
                ForEach(notes, id: \.compoundID) { note in
                    relatedRecordRow(LibraryRecordSnapshot(record: note)) {
                        if let onOpenLinkedNote { onOpenLinkedNote(note.recordID) }
                        else { linkedNoteDetailID = note.recordID }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func relatedRecordRow(_ snapshot: LibraryRecordSnapshot, onOpen: @escaping () -> Void) -> some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.title).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                    if !snapshot.summary.isEmpty {
                        Text(snapshot.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var noteBlock: some View {
        Group {
            if let record {
                LibraryInlineNoteView(
                    record: record,
                    session: noteSession,
                    commitMode: .explicit,
                    readNote: {
                        let payload = object
                        if let note = payload["note"] as? String { return note }
                        return ["content", "errorNote", "analysis"]
                            .compactMap { payload[$0] as? String }
                            .first ?? ""
                    },
                    onSaved: { note in
                        guard activeRecordID == record.compoundID else { return }
                        var updated = loadedPayloadObject
                        updated["note"] = note
                        refreshObject(updated)
                        lastLocallySavedNoteUpdate = record.updatedAt
                    },
                    onFinishConfirmed: { note in
                        guard activeRecordID == record.compoundID else { return }
                        var updated = loadedPayloadObject
                        updated["note"] = note
                        lastLocallySavedNoteUpdate = record.updatedAt
                        refreshObject(updated)
                        updateRedoActionAvailability(for: record, payload: updated)
                    }
                )
                .id(activeRecordID)
            }
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var linkedErrorBlock: some View {
        if displayQuestionBankContext != nil, !linkedErrorRecords.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Label("关联错题", systemImage: "link")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                ForEach(linkedErrorRecords, id: \.compoundID) { error in
                    let snapshot = LibraryRecordSnapshot(record: error)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(snapshot.title).font(.system(size: 13, weight: .medium))
                        if !snapshot.summary.isEmpty {
                            Text(snapshot.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var reviewBlock: some View {
        if let value = firstText(["reviewNote", "reviewPlan", "nextReviewAt"]), !clean(value).isEmpty {
            let key = existingAttributeKey(["reviewNote", "reviewPlan", "nextReviewAt"], fallback: "reviewNote")
            let content = VStack(alignment: .leading, spacing: 8) {
                Label("复盘记录", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(cleanMultiline(value))
                    .font(.system(size: 14, weight: .regular))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if canEditReviewAttributes {
                Button {
                    beginAttributeEdit(key: key, label: "复盘记录", value: cleanMultiline(value))
                } label: { content }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .padding(.top, 4)
            } else {
                content.padding(.top, 4)
            }
        }
    }

    private enum MetadataTagEmphasis: Equatable { case strong, subtle }

    @ViewBuilder
    private func metadataTagLine(
        _ label: String, values: [String], emphasis: MetadataTagEmphasis, tagKind: ManagedTagKind
    ) -> some View {
        let cleanedValues = values.map(clean).filter { !$0.isEmpty }
        if !cleanedValues.isEmpty {
            let stars = LibraryTagStarRepository.stars(in: records)
            let references = tagKind == .mistakeTag
                ? LibraryMistakeTagPolicy.references(from: object)
                : LibraryKnowledgePointReferencePolicy.references(
                    from: object, fallbackValue: cleanedValues.joined(separator: "、"),
                    knownNames: Set(cleanedValues)
                )
            let starred = Set(LibraryTagStar.names(
                for: references, kind: tagKind, subject: activeSubject, module: activeModule, in: stars
            ).map(clean))
            let row = HStack(alignment: .top, spacing: 6) {
                Text("\(label)：")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.top, 3)
                    .fixedSize(horizontal: true, vertical: false)
                NativeTagFlow(spacing: 5) {
                    ForEach(cleanedValues, id: \.self) { value in
                        HStack(spacing: LibraryTagStarIcon.spacing) {
                            if starred.contains(value) { LibraryTagStarIcon() }
                            Text(value)
                                .font(.system(size: 12.5, weight: emphasis == .strong ? .medium : .regular))
                                .foregroundStyle(emphasis == .strong ? AppTheme.accent : Color.secondary)
                        }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                emphasis == .strong ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canEditReviewAttributes {
                Button {
                    if kind == .errors, LibraryErrorTypeSubject(rawValue: activeSubject) != nil, label == "考点" {
                        let references = LibraryKnowledgePointReferencePolicy.references(
                            from: object,
                            fallbackValue: cleanedValues.joined(separator: "、"),
                            knownNames: typedKnowledgePointNames
                        )
                        let localNames = typedKnowledgePointNames
                        verbalKnowledgePointReferences = LibraryKnowledgePointReferencePolicy.resolvingLocalReferences(
                            references,
                            currentModule: activeModule,
                            availableNames: localNames
                        )
                        verbalKnowledgePointDisplaySelection = LibraryKnowledgePointReferencePolicy
                            .displayNames(from: verbalKnowledgePointReferences)
                            .joined(separator: "、")
                        showVerbalKnowledgePointSelection = true
                    } else if kind == .errors, tagKind == .mistakeTag {
                        mistakeTagReferences = LibraryMistakeTagPolicy.references(from: object)
                        mistakeTagDisplaySelection = LibraryKnowledgePointReferencePolicy
                            .displayNames(from: mistakeTagReferences)
                            .joined(separator: "、")
                        showMistakeTagSelection = true
                    } else {
                        let key = attributeKey(for: label)
                        beginAttributeEdit(key: key, label: label, value: cleanedValues.joined(separator: "、"))
                    }
                } label: { row }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
            } else {
                row
            }
        }
    }

    @ViewBuilder private func metadataTextLine(_ label: String, value: String) -> some View {
        let cleanedValue = clean(value)
        if !cleanedValue.isEmpty {
            let row = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(label)：")
                Text(cleanedValue)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(.primary)
            if canEditReviewAttributes {
                Button {
                    let key = attributeKey(for: label)
                    beginAttributeEdit(key: key, label: label, value: cleanedValue)
                } label: { row }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
            } else {
                row
            }
        }
    }

    private func editableMetadataText(_ label: String, value: String, key: String, choices: [String] = []) -> some View {
        Group {
            if canEditReviewAttributes {
                Button {
                    beginAttributeEdit(key: key, label: label, value: value, choices: choices)
                } label: {
                    Text(value)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(statusColor(value))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(statusColor(value).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            } else {
                Text(value)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor(value))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(statusColor(value).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    @ViewBuilder private func editableMetadataBadge(
        _ title: String,
        color: Color,
        key: String,
        value: String,
        choices: [String]
    ) -> some View {
        if canEditReviewAttributes {
            Button {
                beginAttributeEdit(key: key, label: title, value: value, choices: choices)
            } label: { metadataBadge(title, color: color) }
                .buttonStyle(.plain)
        } else {
            metadataBadge(title, color: color)
        }
    }

    private func supportingLine(_ label: String, value: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text("\(label)：")
                .foregroundStyle(.secondary)
            Text(value)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12, weight: .regular))
    }

    private var answerLetters: Set<String> { letterSet(firstText(["correctOption", "answer", "correctAnswer"])) }
    private var userAnswerLetters: Set<String> { letterSet(firstText(["userOption", "myAnswer"])) }

    private var redoAttempt: LibraryRedoAttempt { redoAttempts[activeRecordID] ?? LibraryRedoAttempt() }

    private func updateRedoAttempt(_ recordID: String, _ change: (inout LibraryRedoAttempt) -> Void) {
        guard !recordID.isEmpty else { return }
        var attempt = redoAttempts[recordID] ?? LibraryRedoAttempt()
        change(&attempt)
        redoAttempts[recordID] = attempt
    }

    private var isRedoPractice: Bool {
        supportsRedoMode && redoPracticeEnabled
    }

    private var supportsRedoMode: Bool {
        kind == .errors
            && redoActionsAvailable
            && redoActionsRecordID == activeRecordID
            && (!isPayloadLoading || displaysPreviousQuestionSnapshot)
            && displayQuestionBankContext == nil
    }

    private var shouldShowExplanation: Bool {
        if let displayQuestionBankContext {
            return displayQuestionBankContext.isAnswerRevealed
        }
        return !isRedoPractice || (redoAttempt.submitted && !answerLetters.isEmpty)
    }

    private var canShowReviewContentInCurrentMode: Bool {
        !isRedoPractice || shouldShowExplanation
    }

    private func reviewContent<Content: View>(_ content: Content) -> some View {
        let visible = canShowReviewContentInCurrentMode
        return content
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }

    @ViewBuilder private var redoFeedbackBlock: some View {
        if redoAttempt.submitted {
            let isCorrect = !answerLetters.isEmpty && redoAttempt.selectedLetters == answerLetters
            VStack(alignment: .leading, spacing: 7) {
                Label(isCorrect ? "本次回答正确" : "本次回答错误", systemImage: isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isCorrect ? StudyOptionFeedbackPalette.correct : StudyOptionFeedbackPalette.incorrect)
                Text("正确答案：\(answerLetters.sorted().joined())")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("library-redo-correct-answer")
                Button("重新作答") {
                    updateRedoAttempt(activeRecordID) { $0 = LibraryRedoAttempt() }
                }
                .font(.system(size: 12, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
            }
            .padding(.top, 4)
        } else if answerLetters.isEmpty {
            Text(redoAttempt.selectedLetters.isEmpty
                ? "暂无标准答案；选择只会保留本次记录"
                : "已记录你的选择；暂无标准答案，暂不显示解析")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func letterSet(_ value: String?) -> Set<String> {
        Set((value ?? "").uppercased().filter { "ABCD".contains($0) }.map(String.init))
    }
    private func optionBackground(correct: Bool, chosen: Bool) -> Color {
        if isRedoPractice && !redoAttempt.submitted { return .white }
        guard displayQuestionBankContext == nil || questionBankShowsAnswer else { return .white }
        if correct { return StudyOptionFeedbackPalette.correctBackground }
        if chosen { return StudyOptionFeedbackPalette.incorrectBackground }
        return .white
    }

    private func optionMarkerState(correct: Bool, chosen: Bool) -> StudyOptionMarkerState {
        if isRedoPractice && !redoAttempt.submitted {
            return chosen ? .selectedFilled : .unselected
        }
        guard questionBankShowsAnswer || displayQuestionBankContext == nil else {
            return chosen ? .selected : .unselected
        }
        if correct { return .correct }
        if chosen { return .incorrect }
        return .unselected
    }

    private func optionBorderColor(correct: Bool, chosen: Bool) -> Color {
        if isRedoPractice && !redoAttempt.submitted { return webBorder }
        guard displayQuestionBankContext == nil || questionBankShowsAnswer else { return webBorder }
        return correct ? StudyOptionFeedbackPalette.correct : (chosen ? StudyOptionFeedbackPalette.incorrect : webBorder)
    }

    private var questionBankShowsAnswer: Bool {
        guard let displayQuestionBankContext else { return false }
        return displayQuestionBankContext.isAnswerRevealed
            && !displayQuestionBankContext.currentQuestion.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func metadataBadge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var entryClassificationBadge: some View {
        Group {
            if entryClassification == "错题" {
                Text(entryClassification)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(red: 196 / 255, green: 47 / 255, blue: 50 / 255))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color(red: 253 / 255, green: 235 / 255, blue: 236 / 255), in: RoundedRectangle(cornerRadius: 6))
            } else {
                metadataBadge(entryClassification, color: entryClassificationColor)
            }
        }
            .accessibilityLabel("题目分类：\(entryClassification)")
    }

    private var errorClassificationAndMasteryRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                detailStatusBadges
                Spacer(minLength: 8)
                dataAnalysisMaterialAction
            }

            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    detailStatusBadges
                    Spacer(minLength: 0)
                }
                HStack { Spacer(minLength: 0); dataAnalysisMaterialAction }
            }
        }
        .alert("掌握状态未保存", isPresented: Binding(
            get: { detailAttributeSaveError != nil },
            set: { if !$0 { detailAttributeSaveError = nil } }
        )) {
            Button("好", role: .cancel) { detailAttributeSaveError = nil }
        } message: {
            Text(detailAttributeSaveError ?? "")
        }
    }

    private var detailStatusBadges: some View {
        HStack(spacing: 7) {
            entryClassificationBadge
            Menu {
                ForEach(["未掌握", "已掌握"], id: \.self) { value in
                    Button {
                        let attribute = LibraryDetailAttribute(
                            key: existingAttributeKey(["status", "masteryStatus"], fallback: "status"),
                            label: "掌握状态",
                            value: masteryStatus,
                            choices: ["未掌握", "已掌握"]
                        )
                        if let message = saveDetailAttribute(attribute, value: value) {
                            detailAttributeSaveError = message
                        }
                    } label: {
                        if masteryStatus == value { Label(value, systemImage: "checkmark") }
                        else { Text(value) }
                    }
                }
            } label: {
                Group {
                    if masteryStatus == "未掌握" {
                        Text(masteryStatus)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(red: 168 / 255, green: 86 / 255, blue: 18 / 255))
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Color(red: 255 / 255, green: 241 / 255, blue: 227 / 255), in: RoundedRectangle(cornerRadius: 6))
                    } else {
                        Text(masteryStatus)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(statusColor(masteryStatus))
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(statusColor(masteryStatus).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("掌握状态：\(masteryStatus)")
        }
    }

    @ViewBuilder
    private var dataAnalysisCauseMetadata: some View {
        let values = LibraryDataAnalysisCauseLayout.values(in: object)
        if !values.isEmpty {
            let row = HStack(alignment: .top, spacing: 6) {
                Text("\(ManagedTagKind.errorCause.displayTitle)：")
                    .fixedSize(horizontal: true, vertical: false)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        Text(value)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color(red: 165 / 255, green: 91 / 255, blue: 26 / 255))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color(red: 255 / 255, green: 244 / 255, blue: 230 / 255), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if canEditReviewAttributes {
                Button {
                    editingDataAnalysisCauses = LibraryDetailAttribute(
                        key: LibraryDataAnalysisCauseLayout.storageKey(in: object),
                        label: ManagedTagKind.errorCause.displayTitle,
                        value: values.joined(separator: "\n")
                    )
                } label: { row }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
            } else {
                row
            }
        }
    }

    @ViewBuilder
    private var quantityErrorCauseMetadata: some View {
        let values = quantityErrorCauseValues.map(clean).filter { !$0.isEmpty }
        let row = HStack(alignment: .top, spacing: 6) {
            Text("\(ManagedTagKind.errorCause.displayTitle)：")
                .fixedSize(horizontal: true, vertical: false)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary)
                .padding(.top, values.isEmpty ? 2 : 4)
            if values.isEmpty {
                Text("点击添加说明")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        Text(value)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if canEditReviewAttributes {
            Button {
                editingDataAnalysisCauses = LibraryDetailAttribute(
                    key: "errorCause",
                    label: ManagedTagKind.errorCause.displayTitle,
                    value: values.joined(separator: "\n")
                )
            } label: { row }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
        } else {
            row
        }
    }

    private var webBorder: Color { Color(red: 240.0 / 255.0, green: 240.0 / 255.0, blue: 242.0 / 255.0) }

    private var questionSelectionIdentity: String {
        if let displayQuestionBankContext {
            return "question-bank|\(displayQuestionBankContext.question.id)"
        }
        return activeRecordID
    }

    private var detailBackground: Color { Color(red: 245.0 / 255.0, green: 245.0 / 255.0, blue: 247.0 / 255.0) }

    private var canEditReviewAttributes: Bool {
        supportsRedoMode && !isRedoPractice
    }

    private var masteryStatus: String {
        firstText(["status", "masteryStatus"]).map(clean) ?? "未掌握"
    }

    private var entryClassification: String {
        switch clean(firstText(["type"]) ?? "") {
        case "不确定题", "不确定": "不确定"
        case "不会做": "不会做"
        default: "错题"
        }
    }

    private var entryClassificationColor: Color {
        switch entryClassification {
        case "不确定": AppTheme.warning
        case "不会做": AppTheme.danger
        default: AppTheme.accent
        }
    }

    private func existingAttributeKey(_ keys: [String], fallback: String) -> String {
        keys.first { key in
            if let value = object[key] as? String {
                return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if let values = object[key] as? [String] { return !values.isEmpty }
            return object[key] != nil
        } ?? keys.first(where: { object[$0] != nil }) ?? fallback
    }

    private func attributeKey(for label: String) -> String {
        if label.contains("逻辑结构") {
            return existingAttributeKey(["logicStructure", "questionLogicStructure"], fallback: "logicStructure")
        }
        if label.contains("考点") || label.contains("知识") {
            return existingAttributeKey(["knowledgePoints", "knowledgePoint", "point", "topic"], fallback: "knowledgePoints")
        }
        if label.contains("弱项") {
            return existingAttributeKey(["weaknessTags"], fallback: "weaknessTags")
        }
        if label == ManagedTagKind.errorCause.displayTitle {
            if isQuantityRelations { return "errorCause" }
            return existingAttributeKey(["errorCause", "cause", "reason"], fallback: "errorCause")
        }
        if label == "提醒" || label == "常识" { return "reminder" }
        if label.contains("结构") { return "quantityStructure" }
        if label.contains("规律") { return existingAttributeKey(["graphRule", "patternRule"], fallback: "graphRule") }
        if label.contains("识别") { return existingAttributeKey(["recognition", "recognitionPath"], fallback: "recognition") }
        if label.contains("题型") { return "module" }
        return label
    }

    private func beginAttributeEdit(
        key: String,
        label: String,
        value: String,
        choices: [String] = []
    ) {
        guard canEditReviewAttributes else { return }
        let rawValue = object[key]
        let resolvedValue: String
        if let values = rawValue as? [String] {
            resolvedValue = values.joined(separator: "、")
        } else if let boolean = rawValue as? Bool {
            resolvedValue = boolean ? "是" : "否"
        } else if let number = rawValue as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            resolvedValue = number.boolValue ? "是" : "否"
        } else {
            resolvedValue = value
        }
        let inferredChoices = (rawValue is Bool || (rawValue as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true)
            ? ["否", "是"] : choices
        editingAttribute = LibraryDetailAttribute(key: key, label: label, value: resolvedValue, choices: inferredChoices)
    }

    private func applyDetailKnowledgePointMutation(_ result: LibraryTagMutationResult) {
        guard result.kind == .knowledgePoint,
              let change = result.recordChanges.first(where: {
                  $0.collection == "errors" && $0.recordID == activeRecordID
              }),
              let updated = (try? JSONSerialization.jsonObject(with: change.afterPayload)) as? [String: Any]
        else { return }
        refreshObject(updated)
    }

    private func saveDetailKnowledgePointReferences(_ references: [LibraryKnowledgePointReference]) -> String? {
        guard let record, record.collection == "errors", LibraryErrorTypeSubject(rawValue: activeSubject) != nil else {
            return "题目记录不存在，修改未保存。"
        }
        let localNames = typedKnowledgePointNames
        let resolvedReferences = LibraryKnowledgePointReferencePolicy.resolvingLocalReferences(
            references,
            currentModule: activeModule,
            availableNames: localNames
        )
        let names = LibraryKnowledgePointReferencePolicy.displayNames(from: resolvedReferences)
        var updated = object
        updated["knowledgePointRefs"] = resolvedReferences.map(\.jsonValue)
        updated["knowledgePoints"] = names
        updated["knowledgePoint"] = names.first ?? ""
        updated["updatedAt"] = ISO8601DateFormatter().string(from: .now)
        guard JSONSerialization.isValidJSONObject(updated),
              let payload = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys]) else {
            return "考点数据格式无效，修改未保存。"
        }

        let previousPayload = record.payload
        let previousIndexPayload = record.indexPayload
        let previousUpdatedAt = record.updatedAt
        let wasAutosaveEnabled = modelContext.autosaveEnabled
        modelContext.autosaveEnabled = false
        defer { modelContext.autosaveEnabled = wasAutosaveEnabled }
        record.replacePayload(payload)
        record.updatedAt = .now
        do {
            try modelContext.save()
            refreshObject(updated)
            return nil
        } catch {
            record.payload = previousPayload
            record.indexPayload = previousIndexPayload
            record.updatedAt = previousUpdatedAt
            return "保存失败：\(error.localizedDescription)"
        }
    }

    private func applyDetailMistakeTagMutation(_ result: LibraryTagMutationResult) {
        guard result.kind == .mistakeTag,
              let change = result.recordChanges.first(where: {
                  $0.collection == "errors" && $0.recordID == activeRecordID
              }),
              let updated = (try? JSONSerialization.jsonObject(with: change.afterPayload)) as? [String: Any]
        else { return }
        refreshObject(updated)
    }

    private func saveDetailMistakeTagReferences(_ references: [LibraryKnowledgePointReference]) -> String? {
        guard let record, record.collection == "errors" else {
            return "题目记录不存在，修改未保存。"
        }
        let resolvedReferences = LibraryKnowledgePointReferencePolicy.uniqueReferences(references)
        var updated = object
        updated["mistakeTagRefs"] = resolvedReferences.map(\.jsonValue)
        updated["updatedAt"] = ISO8601DateFormatter().string(from: .now)
        guard JSONSerialization.isValidJSONObject(updated),
              let payload = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys]) else {
            return "错因数据格式无效，修改未保存。"
        }

        let previousPayload = record.payload
        let previousIndexPayload = record.indexPayload
        let previousUpdatedAt = record.updatedAt
        let wasAutosaveEnabled = modelContext.autosaveEnabled
        modelContext.autosaveEnabled = false
        defer { modelContext.autosaveEnabled = wasAutosaveEnabled }
        record.replacePayload(payload)
        record.updatedAt = .now
        do {
            try modelContext.save()
            refreshObject(updated)
            return nil
        } catch {
            record.payload = previousPayload
            record.indexPayload = previousIndexPayload
            record.updatedAt = previousUpdatedAt
            return "保存失败：\(error.localizedDescription)"
        }
    }

    private func saveDetailAttribute(_ attribute: LibraryDetailAttribute, value: String) -> String? {
        guard let record else { return "题目记录不存在，修改未保存。" }
        var updated = object
        let originalValue = updated[attribute.key]
        if LibraryDataAnalysisCauseLayout.causeKeys.contains(attribute.key) {
            LibraryDataAnalysisCauseLayout.store(value, in: &updated, isQuantity: isQuantityRelations)
            if isQuantityRelations {
                LibraryQuantityErrorCauseCompatibility.markAuthoritative(in: &updated)
            }
        } else if originalValue is Bool || (originalValue as? NSNumber).map({ CFGetTypeID($0) == CFBooleanGetTypeID() }) == true {
            updated[attribute.key] = value == "是"
        } else if originalValue is [String] {
            updated[attribute.key] = value
                .split(whereSeparator: { "、,，\n".contains($0) })
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            updated[attribute.key] = value
        }
        updated["updatedAt"] = ISO8601DateFormatter().string(from: .now)
        guard JSONSerialization.isValidJSONObject(updated),
              let payload = try? JSONSerialization.data(withJSONObject: updated, options: [.sortedKeys]) else {
            return "字段格式无效，修改未保存。"
        }

        let previousPayload = record.payload
        let previousIndexPayload = record.indexPayload
        let previousUpdatedAt = record.updatedAt
        let previousModule = record.module
        let wasAutosaveEnabled = modelContext.autosaveEnabled
        modelContext.autosaveEnabled = false
        defer { modelContext.autosaveEnabled = wasAutosaveEnabled }
        record.replacePayload(payload)
        if attribute.key == "module" { record.module = value }
        record.updatedAt = .now
        do {
            try modelContext.save()
            refreshObject(updated)
            return nil
        } catch {
            record.payload = previousPayload
            record.indexPayload = previousIndexPayload
            record.updatedAt = previousUpdatedAt
            record.module = previousModule
            return "保存失败：\(error.localizedDescription)"
        }
    }

    private var knowledgePoints: [String] {
        if let values = stringArray("knowledgePoints"), !values.isEmpty { return values }
        return textValues(["knowledgePoint", "point", "topic"])
            .flatMap { $0.split(whereSeparator: { "、,，".contains($0) }).map(String.init) }
    }

    private var currentTagDisplaySettings: LibraryTagDisplaySettings {
        let storedSubject = [
            displaysPreviousQuestionSnapshot ? nil : record?.subject,
            object["subject"] as? String, activeSubject
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        let storedModule = [
            displaysPreviousQuestionSnapshot ? nil : record?.module,
            object["module"] as? String, activeModule
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        return tagDisplayPreferences.settings(
            for: LibraryTagDisplayScope(subject: storedSubject, module: storedModule)
        )
    }

    private var showsKnowledgePointAttribute: Bool {
        guard isXingceTagDisplayScope else { return true }
        return currentTagDisplaySettings.showsKnowledgePointAttribute
    }

    private var showsMistakeTagAttribute: Bool {
        guard isXingceTagDisplayScope else { return true }
        return currentTagDisplaySettings.showsMistakeTagAttribute
    }

    private var isXingceTagDisplayScope: Bool {
        kind == .errors && (activeSubject == "数量关系" || LibraryErrorTypeSubject(rawValue: activeSubject) != nil)
    }

    private var displayQuestionBankContext: QuestionBankQuestionAnalysisContext? {
        guard !resolvedLinkedQuestionRecordID.isEmpty, resolvedLinkedQuestionRecordID == activeRecordID else { return nil }
        return linkedQuestionBankContext
    }

    private var linkedQuestionFallbackObject: [String: Any] {
        resolvedLinkedQuestionRecordID == activeRecordID ? resolvedLinkedQuestionObject : [:]
    }

    private var isWaitingForQuestionContent: Bool {
        if isPayloadLoading { return true }
        let key = linkedQuestionContextKey
        return !key.isEmpty && key != resolvedLinkedQuestionKey
    }

    private var displaysPreviousQuestionSnapshot: Bool {
        guard kind == .errors, let activePayloadKey, let loadedPayloadKey else { return false }
        return isPayloadLoading && loadedPayloadKey.recordID == activePayloadKey.recordID
    }

    private var linkedQuestionContextKey: String {
        guard !isPayloadLoading, !payloadDecodeFailed else { return "" }
        return linkedQuestionContextKey(for: object)
    }

    private func linkedQuestionContextKey(for payload: [String: Any]) -> String {
        guard kind == .errors,
              let paperID = payload["questionBankPaperID"] as? String,
              let questionID = payload["questionBankQuestionID"] as? String else { return "" }
        let rawQuestion = (payload["question"] as? String) ?? (payload["title"] as? String) ?? ""
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = payload["options"] as? [String] ?? []
        let imageReferences = (payload["images"] as? [String] ?? [])
            + (payload["optionImages"] as? [String] ?? [])
        let hasLinkedImageReference = imageReferences.contains { value in
            !value.isEmpty && value.utf8.prefix(256).count < 256 && !value.contains("://") && !value.hasPrefix("/")
        }
        let materialID = (payload["materialID"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.isEmpty || options.isEmpty || hasLinkedImageReference || !materialID.isEmpty else {
            return ""
        }
        return "\(activeRecordKey)|\(paperID)|\(questionID)"
    }

    @MainActor
    private func loadLinkedQuestionContext() {
        guard !displaysPreviousQuestionSnapshot else { return }
        let contextKey = linkedQuestionContextKey
        guard contextKey != resolvedLinkedQuestionKey else { return }
        loadLinkedQuestionContext(for: object, contextKey: contextKey)
    }

    @MainActor
    private func loadLinkedQuestionContext(for payload: [String: Any], contextKey: String) {
        guard !contextKey.isEmpty,
              let paperID = payload["questionBankPaperID"] as? String,
              let questionID = payload["questionBankQuestionID"] as? String else {
            if linkedQuestionBankContext != nil { pageContentRevision &+= 1 }
            linkedQuestionBankContext = nil
            resolvedLinkedQuestionKey = ""
            resolvedLinkedQuestionRecordID = ""
            resolvedLinkedQuestionObject = [:]
            return
        }
        let startedAt = ProcessInfo.processInfo.systemUptime
        LibraryPerformanceLog.event(
            "detail.linked-context.begin id=\(LibraryPerformanceLog.shortIdentifier(activeRecordID))"
        )
        defer {
            LibraryPerformanceLog.mark("detail.linked-context.end", since: startedAt)
        }
        let context = QuestionBankQuestionAnalysisContext.linkedErrorContext(
            paperID: paperID,
            questionID: questionID,
            selectedOption: payload["userOption"] as? String ?? "",
            context: modelContext
        )
        linkedQuestionBankContext = context
        resolvedLinkedQuestionKey = contextKey
        resolvedLinkedQuestionRecordID = activeRecordID
        resolvedLinkedQuestionObject = context?.detailObject ?? [:]
        pageContentRevision &+= 1
    }

    private var imageValues: [String] {
        if let values = object["images"] as? [String], !values.isEmpty { return values }
        if let values = linkedQuestionFallbackObject["images"] as? [String], !values.isEmpty { return values }
        return firstText(["image"]).map { [$0] } ?? []
    }

    private var linkedWordRecords: [StoredRecord] {
        guard let record else { return [] }
        let errorID = record.recordID
        let directIDs = Set(object["linkedWordIds"] as? [String] ?? [])
        return records.filter { word in
            word.collection == "words"
                && (directIDs.contains(word.recordID) || word.wordLinkedErrorIDs.contains(errorID))
        }
    }

    private var linkedWordIDs: [String] {
        let matchedIDs = linkedWordRecords.map(\.recordID)
        return LibraryWordErrorAssociationPolicy.uniqueExistingIDs(
            (object["linkedWordIds"] as? [String] ?? []) + matchedIDs,
            existingIDs: Set(matchedIDs)
        )
    }

    private var linkedErrorRecords: [StoredRecord] {
        let ids = Set(object["linkedErrorRecordIDs"] as? [String] ?? [])
        return records.filter { $0.collection == "errors" && ids.contains($0.recordID) }
    }

    private var optionImageValues: [String] {
        if let values = object["optionImages"] as? [String], !values.isEmpty { return values }
        return linkedQuestionFallbackObject["optionImages"] as? [String] ?? []
    }

    private var weaknessTags: [String] {
        if let values = stringArray("weaknessTags"), !values.isEmpty { return values }
        return textValues(["weaknessTags"])
            .flatMap { $0.split(whereSeparator: { "、,，".contains($0) }).map(String.init) }
    }

    private var mistakeTags: [String] {
        LibraryKnowledgePointReferencePolicy.displayNames(
            from: LibraryMistakeTagPolicy.references(from: object)
        )
    }

    private var detailQuestionType: String? {
        guard kind == .errors,
              (!isWaitingForQuestionContent || displaysPreviousQuestionSnapshot),
              !payloadDecodeFailed,
              (loadedPayloadKey == activePayloadKey || displaysPreviousQuestionSnapshot || justCommittedDetail != nil) else { return nil }
        guard let record,
              record.collection == kind.collection,
              record.recordID == activeRecordKey,
              record.compoundID == activeRecordID else { return nil }
        let currentPayload = object

        if activeSubject == "数量关系" {
            let rawModule = currentPayload.keys.contains("module")
                ? (currentPayload["module"] as? String ?? "")
                : (record.module ?? "")
            return LibraryQuantityTypeSelectionPolicy.concreteType(
                selected: rawModule,
                availableTypes: QuantityQuestionTypeRepository.types(records: records)
            )
        }

        guard let typeSubject = LibraryErrorTypeSubject(rawValue: activeSubject),
              let rawID = currentPayload["errorTypeID"] as? String else { return nil }
        let typeID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typeID.isEmpty else { return nil }
        let module = (currentPayload["module"] as? String ?? record.module ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let type = LibraryErrorTypeRepository.types(for: typeSubject, records: records)
                .first(where: {
                    $0.id == typeID && typeSubject.accepts($0, in: module)
                }) else { return nil }
        let name = type.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private var quantityErrorCauseValues: [String] {
        LibraryQuantityErrorCauseCompatibility.values(in: object)
    }

    private var isLogicFillError: Bool {
        activeSubject == "言语理解" && activeModule == "逻辑填空"
    }

    private var isLogicJudgment: Bool {
        activeSubject == "判断推理" && activeModule == SubjectDefinition.argumentReasoningModule
    }

    private var isAnalogyReasoning: Bool {
        activeSubject == "判断推理" && activeModule == "类比推理"
    }

    private var isDataAnalysis: Bool {
        activeSubject == "资料分析"
    }

    private var isQuantityRelations: Bool {
        activeSubject == "数量关系"
    }

    private var isGraphReasoning: Bool {
        activeSubject == "判断推理" && activeModule == "图形推理"
    }

    private var knowledgePointLabel: String { isLogicJudgment ? "题干逻辑结构" : "考点" }
    private func splitTags(_ value: String) -> [String] {
        value.split(whereSeparator: { "、,，".contains($0) })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var dateBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let createdAt = record?.createdAt {
                Text("收录于 \(Self.dateFormatter.string(from: createdAt))")
            }
            if let updatedAt = record?.updatedAt {
                Text("上次更新 \(Self.dateFormatter.string(from: updatedAt))")
            }
        }
        .font(.system(size: 11, weight: .regular))
        .foregroundStyle(.tertiary)
        .padding(.top, 8)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    private var linkedWordSelection: Binding<[String]> {
        Binding(
            get: { linkedWordIDs },
            set: { newIDs in
                if let record {
                    try? LibraryRecordRepository.updateLinkedWords(
                        error: record,
                        newIDs: newIDs,
                        wordRecords: records,
                        context: modelContext
                    )
                }
            }
        )
    }

    private func linkNewWord(_ id: String) {
        var ids = linkedWordIDs
        if !ids.contains(id) { ids.append(id) }
        if let record {
            try? LibraryRecordRepository.updateLinkedWords(
                error: record,
                newIDs: ids,
                wordRecords: records,
                context: modelContext
            )
        }
    }

    private var formattedAccuracy: String? {
        let legacyAccuracy = displayQuestionBankContext?.currentQuestion.accuracy.map {
            String(format: "%.0f", $0 > 1 ? $0 : $0 * 100)
        }
        let raw = firstText(["accuracy", "correctRate"]) ?? legacyAccuracy
        guard let raw, !clean(raw).isEmpty else { return nil }
        let value = clean(raw)
        return value.contains("%") ? value : "\(value)%"
    }

    private func statusColor(_ value: String) -> Color {
        if value.contains("不确定") { return AppTheme.warning }
        if value.contains("已掌握") { return AppTheme.success }
        return AppTheme.danger
    }

    private func textValues(_ keys: [String]) -> [String] {
        firstText(keys).map { [$0] } ?? []
    }

    private func openDoodle() {
        guard canOpenDoodle else { return }
        if doodleSession.isDismissing {
            pendingDoodleExitRequest = LibraryDoodleExitRequest(recordID: activeRecordID, action: .reopen)
            return
        }
        guard !doodleSession.isPresented else { return }
        cancelPendingEditorRequest()
        let openStart = ProcessInfo.processInfo.systemUptime
        LibraryPerformanceLog.event("doodle.tap id=\(LibraryPerformanceLog.shortIdentifier(activeRecordID))")
        let opensSplitDoodle = isMaterialPaneOpen && showsDetachedDataAnalysisMaterial
        let targetRecord = record
        let targetContext = modelContext
        let targetSession = doodleSession
        let drawingData = firstText(["pencilKitData", "drawingData"]) ?? ""
        let targetID = activeRecordID
        let targetPayload = object
        let storedSplitValues = opensSplitDoodle ? storedSplitDoodleValues(in: targetPayload) : [:]
        let hasPendingValuesForTarget = doodleSession.hasPendingSplitDrawingChanges
            && doodleSession.splitDrawingRecordID == targetID
        let initialSplitValues = hasPendingValuesForTarget ? doodleSession.splitDrawingValues : storedSplitValues
        let initialSplitBaseline = hasPendingValuesForTarget
            ? doodleSession.splitDrawingBaselineValues()
            : storedSplitValues
        let initialDrawing = opensSplitDoodle
            ? initialSplitValues[splitDoodleStorageKey(pane: .material, layout: splitDoodleLayoutDirection)] ?? ""
            : drawingData
        doodleSession.present(
            targetRecordID: targetID,
            drawingData: initialDrawing,
            legacyPreviewDataURL: opensSplitDoodle ? "" : (drawingData.isEmpty
                ? (firstText(["drawingPreview", "doodle", "drawingDataURL"]) ?? "") : ""),
            source: "library-record-detail",
            isSplitDrawing: opensSplitDoodle,
            splitDrawingValues: initialSplitValues,
            splitDrawingBaseline: initialSplitBaseline,
            splitDrawingLayoutDirection: splitDoodleLayoutDirection,
            interactionStartedAt: openStart,
            onFirstCanvasFrame: {
                noteSession.finish { _ in }
            },
            deferCanvasActivation: true,
            canvasHostID: opensSplitDoodle
                ? "library-record-detail|\(targetID)|split|\(splitDoodleLayoutDirection.rawValue)|material"
                : "library-record-detail|\(targetID)",
            splitCanvasHostNamespace: opensSplitDoodle ? "library-record-detail" : nil,
            exitsBeforeEncoding: kind == .errors,
            onSave: { updatedDrawing, legacyPreviewCleared, _, _ in
                guard let targetRecord else { return "涂鸦未保存：题目记录已不存在。" }
                await backgroundDoodleSaveTask?.value
                if targetSession.hasPendingSplitDrawingChanges,
                   targetSession.splitDrawingRecordID == targetID,
                   let error = await saveSplitDoodleChanges(
                       record: targetRecord, context: targetContext, session: targetSession
                   ) {
                    return error
                }
                if opensSplitDoodle { return nil }
                return await saveOrdinaryDoodle(
                    record: targetRecord,
                    context: targetContext,
                    drawingData: updatedDrawing,
                    legacyPreviewCleared: legacyPreviewCleared
                )
            }
        )
    }

    private func persistDoodleForBackground() {
        guard doodleSession.isPresented,
              !doodleSession.isDismissing,
              !doodleSession.isLoadingDrawing,
              doodleSession.targetRecordID == activeRecordID,
              let targetRecord = record,
              doodleSession.hasUnsavedDrawingChanges || doodleSession.hasPendingDrawingPublish else { return }
        let targetID = activeRecordID
        let saveKey = "\(targetID)|\(doodleSession.presentationGeneration)|\(doodleSession.userDrawingRevision)|\(doodleSession.hasPendingSplitDrawingChanges)"
        guard doodleSession.hasPendingDrawingPublish || lastBackgroundDoodleSaveKey != saveKey,
              backgroundDoodleSaveRequestID == nil,
              backgroundDoodleSaveTask == nil else { return }

        let requestID = UUID()
        backgroundDoodleSaveRequestID = requestID
        let backgroundTask = LibraryDoodleRecoveryBackgroundTask()
        let targetSession = doodleSession
        let targetContext = modelContext
        let saveSnapshot: () -> Void = { [self] in
            guard backgroundDoodleSaveRequestID == requestID,
                  targetSession.targetRecordID == targetID,
                  !targetSession.isDismissing else {
                if backgroundDoodleSaveRequestID == requestID { backgroundDoodleSaveRequestID = nil }
                backgroundTask.finish()
                return
            }
            let isSplitDrawing = targetSession.isSplitDrawingSession
            let drawingData = targetSession.canvas.drawingData
            let legacyPreviewCleared = targetSession.canvas.controller.legacyPreviewCleared
            backgroundDoodleSaveTask = Task<Void, Never> { @MainActor in
                defer {
                    if backgroundDoodleSaveRequestID == requestID { backgroundDoodleSaveRequestID = nil }
                    backgroundDoodleSaveTask = nil
                    backgroundTask.finish()
                }
                let error: String?
                if isSplitDrawing {
                    error = await saveSplitDoodleChanges(
                        record: targetRecord, context: targetContext, session: targetSession
                    )
                } else {
                    error = await saveOrdinaryDoodle(
                        record: targetRecord,
                        context: targetContext,
                        drawingData: drawingData,
                        legacyPreviewCleared: legacyPreviewCleared
                    )
                }
                if let error {
                    targetSession.saveError = "后台切换前未能保存涂鸦：\(error)"
                } else {
                    lastBackgroundDoodleSaveKey = saveKey
                }
            }
        }
        targetSession.commitCurrentDrawing(saveSnapshot)
    }

    private func saveOrdinaryDoodle(
        record: StoredRecord,
        context: ModelContext,
        drawingData: String,
        legacyPreviewCleared: Bool
    ) async -> String? {
        let isErrorDetail = kind == .errors
        let onCommitted: LibraryDoodlePersistence.CommitObserver?
        if isErrorDetail {
            onCommitted = adoptCommittedDoodle
        } else {
            onCommitted = nil
        }
        return await LibraryDoodlePersistence.save(
            record: record,
            context: context,
            drawingData: drawingData,
            legacyPreviewCleared: legacyPreviewCleared,
            savesPreviewTogether: isErrorDetail,
            onCommitted: onCommitted
        )
    }

    private var activeRecordID: String {
        record?.compoundID ?? ""
    }

    private var activePayloadKey: LibraryDetailPayloadKey? {
        guard let record else { return nil }
        return LibraryDetailPayloadKey(record: record)
    }

    private var activePayloadLoadTrigger: LibraryDetailLoadTrigger {
        LibraryDetailLoadTrigger(payloadKey: activePayloadKey, retryCount: payloadRetryCount)
    }

    private var justCommittedDetail: LibraryPreparedErrorDetail? {
        guard kind == .errors, let record,
              loadedPayloadKey != LibraryDetailPayloadKey(record: record) else { return nil }
        return preparedDetailWrite(for: record)
    }

    private func preparedDetailWrite(for record: StoredRecord) -> LibraryPreparedErrorDetail? {
        LibraryErrorDetailWarmCache.preparedDoodleWrite.prepared(for: record)
            ?? LibraryErrorDetailWarmCache.committedEdit.prepared(for: record)
    }

    private func adoptCommittedDoodle(
        _ previousKey: LibraryDetailPayloadKey,
        _ key: LibraryDetailPayloadKey,
        _ payload: LibraryDecodedJSONPayload
    ) {
        guard key == activePayloadKey else { return }
        let usesBaseSnapshot = loadedPayloadKey == previousKey
        // Only reuse the reading host if the visible content is already based on this write.
        if usesBaseSnapshot, let previousDate = previousKey.updatedAt, let currentDate = key.updatedAt,
           Calendar.current.isDate(previousDate, inSameDayAs: currentDate) {
            let readingKey = doodleReadingVersion.flatMap {
                $0.committedKey == previousKey ? $0.readingKey : nil
            } ?? previousKey
            doodleReadingVersion = (key, readingKey)
        } else {
            doodleReadingVersion = nil
        }
        if usesBaseSnapshot {
            loadedPayloadObject = payload.object
            loadedPayloadKey = key
        } else {
            refreshObject(payload.object)
        }
        payloadLoadState = .loaded(key: key)
    }

    private var activePayloadLoadRequestID: UUID? {
        guard let activePayloadKey,
              case let .loading(key, requestID) = payloadLoadState,
              key == activePayloadKey else { return nil }
        return requestID
    }

    private var isPayloadLoading: Bool {
        guard let key = activePayloadKey else { return !payloadDecodeFailed }
        if justCommittedDetail != nil { return false }
        switch payloadLoadState {
        case let .loaded(loadedKey):
            return loadedKey != key
        case let .failed(failedKey, _, _):
            return failedKey != key
        case .loading:
            return true
        case .idle:
            return loadedPayloadKey != key
        }
    }

    private var payloadDecodeFailed: Bool {
        guard justCommittedDetail == nil else { return false }
        guard case let .failed(failedKey, _, _) = payloadLoadState else { return false }
        return failedKey == activePayloadKey
    }

    private var payloadLoadFailureMessage: String {
        guard case let .failed(failedKey, _, message) = payloadLoadState,
              failedKey == activePayloadKey else {
            return "本次详情读取没有完成。你可以重试，或直接返回题目列表。"
        }
        return message
    }

    @MainActor
    private func loadActivePayload(for trigger: LibraryDetailLoadTrigger) async {
        guard !Task.isCancelled, trigger == activePayloadLoadTrigger else { return }
        let requestID = UUID()
        guard let key = trigger.payloadKey,
              let record,
              record.compoundID == key.recordID else {
            loadedPayloadObject = [:]
            imageSourceIdentities = [:]
            loadedPayloadKey = nil
            redoActionsAvailable = false
            redoActionsRecordID = nil
            payloadLoadState = .failed(
                key: trigger.payloadKey,
                requestID: requestID,
                message: "当前错题记录已不可用，笔记和编辑已停止，原始数据未被修改。"
            )
            LibraryPerformanceLog.event(
                "detail.payload.missing id=\(LibraryPerformanceLog.shortIdentifier(activeRecordID)) req=\(requestID.uuidString.prefix(8))"
            )
            return
        }
        if loadedPayloadKey == key {
            updateRedoActionAvailability(for: record, payload: loadedPayloadObject)
            payloadLoadState = .loaded(key: key)
            return
        }
        if kind == .errors, let committed = preparedDetailWrite(for: record) {
            payloadDecodeTask?.cancel()
            payloadDecodeTask = nil
            refreshObject(committed.object, preparedImageIdentities: committed.imageSourceIdentities)
            payloadLoadState = .loaded(key: key)
            updateRedoActionAvailability(for: record, payload: committed.object)
            return
        }
        if let lastLocallySavedNoteUpdate,
           key.updatedAt == lastLocallySavedNoteUpdate {
            self.lastLocallySavedNoteUpdate = nil
            loadedPayloadKey = key
            payloadLoadState = .loaded(key: key)
            return
        }

        payloadLoadState = .loading(key: key, requestID: requestID)
        let payload = record.payload
        LibraryPerformanceLog.event(
            "detail.payload.begin id=\(LibraryPerformanceLog.shortIdentifier(key.recordID)) req=\(requestID.uuidString.prefix(8)) bytes=\(payload.count)"
        )
        let isRetry = payloadRetryKey == key
        payloadRetryKey = nil
        let source = isRetry ? "detail-retry-\(requestID)" : "payload"
        let task = Task {
            await LibraryPayloadDecodeCoordinator.shared.decode(
                key: LibraryPayloadDecodeKey(
                    recordID: key.recordID,
                    updatedAt: key.updatedAt,
                    payloadByteCount: payload.count,
                    source: source
                ),
                payload: payload,
                priority: .userInitiated
            )
        }
        payloadDecodeTask = task
        let decoded = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled {
            if activePayloadKey == key,
               case let .loading(currentKey, currentRequestID) = payloadLoadState,
               currentKey == key,
               currentRequestID == requestID {
                payloadLoadState = .failed(
                    key: key,
                    requestID: requestID,
                    message: "本次详情读取被中断。你可以重试，或直接返回题目列表。"
                )
                payloadDecodeTask = nil
                LibraryPerformanceLog.event(
                    "detail.payload.cancel id=\(LibraryPerformanceLog.shortIdentifier(key.recordID)) req=\(requestID.uuidString.prefix(8))"
                )
            }
            return
        }
        guard activePayloadLoadTrigger == trigger,
              activePayloadKey == key,
              case let .loading(currentKey, currentRequestID) = payloadLoadState,
              currentKey == key,
              currentRequestID == requestID else { return }

        payloadDecodeTask = nil
        if let decoded {
            if displaysPreviousQuestionSnapshot {
                let contextKey = linkedQuestionContextKey(for: decoded.object)
                if !contextKey.isEmpty || !resolvedLinkedQuestionKey.isEmpty {
                    loadLinkedQuestionContext(for: decoded.object, contextKey: contextKey)
                }
            }
            refreshObject(decoded.object)
            loadedPayloadKey = key
            payloadLoadState = .loaded(key: key)
            updateRedoActionAvailability(for: record, payload: decoded.object)
            LibraryPerformanceLog.event(
                "detail.payload.success id=\(LibraryPerformanceLog.shortIdentifier(key.recordID)) req=\(requestID.uuidString.prefix(8)) bytes=\(payload.count)"
            )
        } else {
            refreshObject([:])
            loadedPayloadKey = nil
            payloadLoadState = .failed(
                key: key,
                requestID: requestID,
                message: "原始记录数据无法解析。笔记和编辑保存已停止，以保留数据库中的原始内容。"
            )
            redoActionsAvailable = false
            redoActionsRecordID = key.recordID
            LibraryPerformanceLog.event(
                "detail.payload.decode-failed id=\(LibraryPerformanceLog.shortIdentifier(key.recordID)) req=\(requestID.uuidString.prefix(8)) bytes=\(payload.count)"
            )
        }
    }

    private func failPayloadLoadIfTimedOut(key: LibraryDetailPayloadKey, requestID: UUID) async {
        do {
            try await Task.sleep(nanoseconds: 20_000_000_000)
        } catch {
            return
        }
        guard !Task.isCancelled,
              activePayloadKey == key,
              case let .loading(currentKey, currentRequestID) = payloadLoadState,
              currentKey == key,
              currentRequestID == requestID else { return }
        payloadLoadState = .failed(
            key: key,
            requestID: requestID,
            message: "题目读取超过 20 秒仍未完成。你可以重试，或直接返回题目列表。"
        )
        payloadDecodeTask?.cancel()
        payloadDecodeTask = nil
        LibraryPerformanceLog.event(
            "detail.payload.timeout id=\(LibraryPerformanceLog.shortIdentifier(key.recordID)) req=\(requestID.uuidString.prefix(8)) bytes=\(key.payloadCount)"
        )
    }

    private func retryPayloadLoad() {
        guard payloadDecodeFailed else { return }
        loadedPayloadObject = [:]
        imageSourceIdentities = [:]
        loadedPayloadKey = nil
        redoActionsAvailable = false
        redoActionsRecordID = nil
        payloadRetryKey = activePayloadKey
        payloadLoadState = .idle
        payloadRetryCount &+= 1
    }

    private func loadFailedPayloadPreview() async {
        guard payloadDecodeFailed, let key = activePayloadKey, let index = record?.indexPayload else { return }
        let decoded = await LibraryPayloadDecodeCoordinator.shared.decode(
            key: LibraryPayloadDecodeKey(
                recordID: key.recordID, updatedAt: key.updatedAt, payloadByteCount: index.count, source: "index"
            ),
            payload: index,
            priority: .userInitiated
        )
        guard !Task.isCancelled, payloadDecodeFailed, key == activePayloadKey, let indexed = decoded?.object else { return }
        failedPreviewText = ["question", "title"].compactMap { indexed[$0] as? String }
            .map(cleanMultiline).first { !$0.isEmpty }
        failedPreviewKey = key
        pageContentRevision &+= 1
    }

    private func updateRedoActionAvailability(for record: StoredRecord, payload: [String: Any]) {
        redoActionsAvailable = kind == .errors && Self.permitsRedo(for: record, payload: payload)
        redoActionsRecordID = record.compoundID
    }

    private static func permitsRedo(for record: StoredRecord, payload: [String: Any]) -> Bool {
        let recordSubject = record.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let payloadSubject = (payload["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isShenlun = recordSubject == "申论"
            || payloadSubject == "申论"
            || (payload["isShenlun"] as? Bool) == true
        return !isShenlun
            && payload["questionBankPaperID"] == nil
            && payload["questionBankQuestionID"] == nil
    }

    private var record: StoredRecord? {
        if selectedRecord.recordID == activeRecordKey,
           selectedRecord.modelContext != nil, !selectedRecord.isDeleted {
            return selectedRecord
        }
        return records.first { $0.collection == kind.collection && $0.recordID == activeRecordKey && !$0.isDeleted }
    }

    private var object: [String: Any] {
        if let committed = justCommittedDetail { return committed.object }
        if let activePayloadKey, loadedPayloadKey == activePayloadKey || displaysPreviousQuestionSnapshot {
            return loadedPayloadObject
        }
        return [:]
    }

    private func imageCacheKey(kind: String, index: Int, source: String, metadataID: String) -> String {
        let slot = "\(kind):\(index)"
        let identity = imageSourceIdentities[slot]
        let prepared = identity?.source == source ? nil : justCommittedDetail?.imageSourceIdentities[slot]
        let version = identity?.source == source
            ? identity?.cacheToken
            : (prepared?.source == source ? prepared?.cacheToken : nil)
        return "detail-\(activeRecordID)-\(slot)-\(metadataID.isEmpty ? "legacy" : metadataID)-\(version ?? "untracked")"
    }

    private func refreshObject(
        _ value: [String: Any],
        preparedImageIdentities: [String: LibraryDetailImageSourceIdentity] = [:]
    ) {
        let candidates = imageSourceIdentities.merging(preparedImageIdentities) { previous, prepared in
            previous.source == prepared.source ? previous : prepared
        }
        imageSourceIdentities = Self.reconciledImageSourceIdentities(for: value, previous: candidates)
        loadedPayloadObject = value
        loadedPayloadKey = activePayloadKey
        pageContentRevision &+= 1
    }

    fileprivate static func makeImageSourceIdentities(for object: [String: Any]) -> [String: LibraryDetailImageSourceIdentity] {
        reconciledImageSourceIdentities(for: object, previous: [:])
    }

    private static func reconciledImageSourceIdentities(
        for object: [String: Any],
        previous: [String: LibraryDetailImageSourceIdentity]
    ) -> [String: LibraryDetailImageSourceIdentity] {
        var result: [String: LibraryDetailImageSourceIdentity] = [:]
        let imageValues = (object["images"] as? [String]).flatMap { $0.isEmpty ? nil : $0 }
            ?? (object["image"] as? String).map { [$0] }
            ?? []
        let optionValues = object["optionImages"] as? [String] ?? []
        for (kind, values) in [("image", imageValues), ("option", optionValues)] {
            for (index, source) in values.enumerated() where !source.isEmpty {
                let slot = "\(kind):\(index)"
                if let existing = previous[slot], existing.source == source {
                    result[slot] = existing
                } else {
                    result[slot] = LibraryDetailImageSourceIdentity(source: source, cacheToken: UUID().uuidString)
                }
            }
        }
        return result
    }

    private var activeSubject: String {
        let previousSubject = displaysPreviousQuestionSnapshot ? object["subject"] as? String : nil
        let storedSubject = previousSubject ?? record?.subject
        let localSubject = storedSubject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return localSubject.isEmpty
            ? (firstText(["subject"]) ?? displayQuestionBankContext?.typeMapping.subject ?? scope.subject ?? "")
            : localSubject
    }

    private var activeModule: String {
        let previousModule = displaysPreviousQuestionSnapshot ? object["module"] as? String : nil
        let storedModule = previousModule ?? record?.module
        let localModule = storedModule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if localModule.isEmpty, activeSubject == SubjectDefinition.dataAnalysisSubject {
            return object["module"] as? String ?? ""
        }
        return localModule.isEmpty
            ? (displayQuestionBankContext?.typeMapping.module ?? scope.module ?? "")
            : localModule
    }

    private func firstText(_ keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
            if let value = object[key] as? NSNumber { return value.stringValue }
            if let value = linkedQuestionFallbackObject[key] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
            if let value = linkedQuestionFallbackObject[key] as? NSNumber { return value.stringValue }
        }
        return nil
    }

    private var typedKnowledgePointNames: Set<String> {
        let catalogModule = isDataAnalysis ? LibraryTagScopeMigration.dataAnalysisModule : activeModule
        var names = Set(TagLibraryRepository.tags(kind: .knowledgePoint, module: catalogModule, records: records))
        guard let typeSubject = LibraryErrorTypeSubject(rawValue: activeSubject) else { return names }
        for type in LibraryErrorTypeRepository.types(for: typeSubject, records: records) where typeSubject.accepts(type, in: activeModule) {
            names.formUnion(VerbalReasoningKnowledgePointRepository.tags(
                module: catalogModule, typeID: type.id, records: records, subject: activeSubject
            ))
        }
        return names
    }
    private func stringArray(_ key: String) -> [String]? {
        if let values = object[key] as? [String], !values.isEmpty { return values }
        if let values = object[key] as? [[String: Any]] { return values.compactMap { ($0["text"] ?? $0["content"] ?? $0["value"]) as? String } }
        if let values = linkedQuestionFallbackObject[key] as? [String], !values.isEmpty { return values }
        return nil
    }
    private func clean(_ value: String) -> String {
        value
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "(?:^|\\s)[.#]?[a-zA-Z][^{}\\n]{0,80}\\{[^}]*\\}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cleanMultiline(_ value: String) -> String {
        value
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<style[\\s\\S]*?</style>", with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

private struct LibraryErrorDetailBackButton: View {
    @State private var confirmsReturn = false
    let isBlocked: Bool
    let onReturn: () -> Void

    var body: some View {
        Button {
            confirmsReturn = true
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NativeToolbarPressStyle(highlightDiameter: 38, showsConfirmedPress: confirmsReturn))
        .disabled(isBlocked || confirmsReturn)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("library-error-detail-back")
        .task(id: confirmsReturn && !isBlocked) {
            guard confirmsReturn, !isBlocked else { return }
            do {
                try await Task.sleep(for: .milliseconds(70))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            onReturn()
        }
        .onChange(of: isBlocked) { _, blocked in
            if blocked { confirmsReturn = false }
        }
        .onDisappear { confirmsReturn = false }
    }
}

fileprivate struct LibraryDetailImageSourceIdentity {
    let source: String
    let cacheToken: String
}

struct LibraryDetailImage: View {
    let source: String
    let cacheKey: String
    let availableWidth: CGFloat?
    let widthFraction: Double
    var showsFrame = true
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if showsFrame {
                imageContent
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
                    }
            } else {
                imageContent
            }
        }
        .task(id: cacheKey) {
            didFail = false
            if let cached = LibraryImageLoader.cachedImage(cacheKey: cacheKey, maximumPixelSize: 2_400) {
                image = cached
                LibraryPerformanceLog.event("image.cache-hit id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
                return
            }
            LibraryPerformanceLog.event("image.request id=\(LibraryPerformanceLog.shortIdentifier(cacheKey)) pixel=2400")
            let loadedImage = await LibraryImageLoader.image(
                from: source,
                cacheKey: cacheKey,
                maximumPixelSize: 2_400,
                requestID: UUID()
            )
            guard !Task.isCancelled else { return }
            image = loadedImage
            didFail = loadedImage == nil
            if loadedImage == nil {
                LibraryPerformanceLog.event("image.decode-failed id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
            }
        }
        .onChange(of: cacheKey) { _, newValue in
            image = LibraryImageLoader.cachedImage(cacheKey: newValue, maximumPixelSize: 2_400)
            didFail = false
        }
        .onAppear {
            image = LibraryImageLoader.cachedImage(cacheKey: cacheKey, maximumPixelSize: 2_400)
            didFail = false
        }
        .onDisappear { image = nil }
    }

    private var imageContent: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Color(uiColor: .secondarySystemBackground)
                    .frame(height: 120)
                    .overlay {
                        if didFail {
                            Label("图片无法加载", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .frame(width: availableWidth.map { max(1, $0 * CGFloat(widthFraction)) })
        .frame(maxWidth: availableWidth == nil ? .infinity : nil)
    }
}

@MainActor
private struct LibraryDetailAttributeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let attribute: LibraryDetailAttribute
    let onSave: (String) -> String?
    @State private var value: String
    @State private var errorMessage: String?

    init(attribute: LibraryDetailAttribute, onSave: @escaping (String) -> String?) {
        self.attribute = attribute
        self.onSave = onSave
        _value = State(initialValue: attribute.value)
    }

    private var choices: [String] {
        guard !attribute.choices.isEmpty else { return [] }
        return attribute.choices.contains(value) ? attribute.choices : attribute.choices + [value]
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if choices.isEmpty {
                    TextEditor(text: $value)
                        .modifier(NativeDirectionalTextFieldNavigation())
                        .font(.system(size: 15))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 180)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityIdentifier("library-detail-attribute-editor")
                } else {
                    Picker(attribute.label, selection: $value) {
                        ForEach(choices, id: \.self) { choice in
                            Text(choice).tag(choice)
                        }
                    }
                    .accessibilityIdentifier("library-detail-attribute-picker")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle(attribute.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        if let error = onSave(value) {
                            errorMessage = error
                        } else {
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

@MainActor
private struct LibraryDataAnalysisCauseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let attribute: LibraryDetailAttribute
    let onSave: (String) -> String?
    @State private var value: String
    @State private var errorMessage: String?

    init(attribute: LibraryDetailAttribute, onSave: @escaping (String) -> String?) {
        self.attribute = attribute
        self.onSave = onSave
        _value = State(initialValue: attribute.value)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                LibraryMultilinePlainTextInput(label: attribute.label, text: $value)
                    .padding(12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.8))
                if let errorMessage {
                    Text(errorMessage).font(.system(size: 12)).foregroundStyle(AppTheme.danger)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle(attribute.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let error = onSave(value) { errorMessage = error }
                        else { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct LibraryMaterialActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Color.primary.opacity(0.07) : Color.clear,
                in: Capsule()
            )
            .contentShape(Capsule())
    }
}

private final class LegacyQuestionBankImageBox: @unchecked Sendable {
    let image: UIImage

    init(image: UIImage) {
        self.image = image
    }
}

private enum LegacyQuestionBankImageCache {
    static let images: NSCache<NSString, LegacyQuestionBankImageBox> = {
        let cache = NSCache<NSString, LegacyQuestionBankImageBox>()
        cache.countLimit = 48
        cache.totalCostLimit = 80 * 1_024 * 1_024
        return cache
    }()

    static func cachedImage(for key: String) -> UIImage? {
        images.object(forKey: key as NSString)?.image
    }

    static func decode(url: URL, cacheKey: String, maximumPixelSize: Int) -> LegacyQuestionBankImageBox? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              !Task.isCancelled else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        let box = LegacyQuestionBankImageBox(image: UIImage(cgImage: image))
        let cost = max(1, image.bytesPerRow * image.height)
        images.setObject(box, forKey: cacheKey as NSString, cost: cost)
        return box
    }
}

private struct LegacyQuestionBankAssetImage: View {
    enum Sizing: String {
        case material
        case stem
        case option
    }

    let asset: QuestionBankAssetReference
    let sizing: Sizing
    @State private var image: UIImage?
    @State private var failedToLoad = false

    private var cacheKey: String {
        [asset.compoundID, asset.assetRelativePath ?? "", String(asset.contentRevision), sizing.rawValue]
            .joined(separator: "|")
    }

    var body: some View {
        Group {
            if let image {
                imageView(image)
            } else if failedToLoad {
                Label("图片无法读取", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .center)
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(uiColor: .secondarySystemBackground))
                    .overlay { ProgressView().controlSize(.small) }
                    .frame(height: 72)
            }
        }
        .task(id: cacheKey) {
            image = nil
            failedToLoad = false
            if let cached = LegacyQuestionBankImageCache.cachedImage(for: cacheKey) {
                image = cached
                return
            }
            guard let url = LegacyQuestionBankAssetStore.url(for: asset.assetRelativePath) else {
                failedToLoad = true
                return
            }
            let key = cacheKey
            let maximumPixelSize = sizing == .option ? 900 : 2_400
            let decodeTask = Task.detached(priority: .userInitiated) {
                LegacyQuestionBankImageCache.decode(
                    url: url,
                    cacheKey: key,
                    maximumPixelSize: maximumPixelSize
                )
            }
            let result = await withTaskCancellationHandler {
                await decodeTask.value
            } onCancel: {
                decodeTask.cancel()
            }
            guard !Task.isCancelled, cacheKey == key else { return }
            image = result?.image
            failedToLoad = result == nil
        }
        .onAppear {
            image = LegacyQuestionBankImageCache.cachedImage(for: cacheKey)
            failedToLoad = false
        }
    }

    @ViewBuilder
    private func imageView(_ image: UIImage) -> some View {
        switch sizing {
        case .material, .stem:
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, alignment: .leading)
        case .option:
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 220, maxHeight: 126, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
