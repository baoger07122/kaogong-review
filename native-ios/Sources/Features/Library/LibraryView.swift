import Foundation
import SwiftData
import SwiftUI

struct LibraryView: View {
    @Binding var navigationPath: [LibraryRoute]
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var tagDisplayPreferences = LibraryTagDisplayPreferences.shared
    @ObservedObject private var cardSizePreferences = LibraryCardSizePreferences.shared
    @Query(filter: #Predicate<StoredRecord> { record in
        record.collection == "errors"
            || record.collection == "notes"
            || record.collection == "stickies"
            || record.collection == "words"
            || record.collection == "exams"
            || record.collection == "keyvalue"
    }) private var records: [StoredRecord]
    @Query(filter: #Predicate<StoredRecord> { $0.collection == "data_analysis_question_sets" })
    private var analysisSetRecords: [StoredRecord]
    @State private var scope = LibraryScope()
    @State private var expandedSubject: String?
    @State private var analysisCategory: LibraryDataAnalysisCategory = .single
    @State private var kind: LibraryContentKind = .errors
    @State private var searchText = ""
    @State private var selectedTag = ""
    @State private var knowledgePointFiltersBySource: [LibraryReviewSource: [LibraryKnowledgePointReference]] = [:]
    @State private var mistakeTagFiltersBySource: [LibraryReviewSource: [LibraryKnowledgePointReference]] = [:]
    @State private var showsKnowledgePointFilter = false
    @State private var showsMistakeTagFilter = false
    @AppStorage("native.library.errors.redoMode") private var redoPracticeEnabled = false
    @AppStorage("native.library.errors.includeMastered.v1") private var includesMasteredErrors = false
    @AppStorage("native.library.controls.category.v2") private var showsCategoryControl = false
    @AppStorage("native.library.controls.card-size.v2") private var showsCardSizeControl = false
    @State private var showNewNoteType = false
    @State private var noteTypeDraft = ""
    @State private var noteTypeColor = NoteTypeRepository.colors[0]
    @State private var noteTypeError: String?
    @State private var deleteTarget: LibraryDeleteTarget?
    @State private var showSearch = false
    @State private var wordCategory: WordCategory = .idiomDefinition
    @State private var wordSentiment = ""
    @State private var wordEntryKind = ""
    @State private var renderLimit = 40
    @State private var selectedQuantityType = ""
    @State private var selectedErrorType = LibraryErrorTypeFilter.all
    @State private var snapshotCache = LibrarySnapshotCache()
    @State private var recordListCache = LibraryRecordListCache()
    @State private var partitionStates: [LibraryReviewSource: LibraryPartitionState] = [:]
    @State private var showBulkSourcePicker = false
    @State private var sourceAssignmentError: String?
    @State private var flashcardDoodleError: String?
    @State private var pendingEditorRouteKey: String?
    @State private var preparedEditDrafts: [String: LibraryRecordDraft] = [:]
    @State private var errorDetailWarmCache = LibraryErrorDetailWarmCache()
    @AppStorage("native.library.graphDisplayMode") private var graphDisplayMode = "cards"
    @AppStorage("native.library.legacyIndexMigrationVersion") private var legacyIndexMigrationVersion = 0

    var body: some View {
        GeometryReader { proxy in
            let navigationWidth = sidebarWidth(in: proxy.size.width)
            let contentWidth = max(0, proxy.size.width - navigationWidth)
            HStack(spacing: 0) {
                LibrarySidebar(
                    records: records,
                    analysisQuestionSets: analysisSetSummaries,
                    scope: $scope,
                    expandedSubject: $expandedSubject,
                    analysisCategory: $analysisCategory,
                    compact: usesCompactSidebar(in: proxy.size.width),
                    onScopeChanged: resetContextFilters,
                    onAnalysisCategorySelected: { kind = .errors }
                )
                .frame(width: navigationWidth)
                Group {
                    if showsAnalysisSets {
                        analysisSetContent(windowWidth: proxy.size.width)
                    } else {
                        content(availableWindowWidth: proxy.size.width, contentWidth: contentWidth)
                    }
                }
                .frame(width: contentWidth)
            }
        }
        .background(AppTheme.groupedBackground)
        .stableRootNavigationBar()
        .onAppear { NativePerformanceLog.event("library onAppear") }
        .onReceive(NotificationCenter.default.publisher(for: .legacyBackupRestoreDidComplete)) { _ in
            errorDetailWarmCache.reset()
            LibraryErrorDetailWarmCache.committedEdit.reset()
            snapshotCache.invalidate()
            recordListCache.invalidate()
            ReviewSourceMetadataCache.shared.removeAll()
            flattenAnalysisTagScope()
        }
        .task {
            flattenAnalysisTagScope()
            await runLegacyIndexMigrationIfNeeded()
        }
        .onChange(of: quantityQuestionTypes) { _, values in
            if !selectedQuantityType.isEmpty,
               selectedQuantityType != "未分类",
               !values.contains(selectedQuantityType) {
                selectedQuantityType = ""
            }
        }
        .onChange(of: errorTypes) { _, values in
            if let id = selectedErrorType.selectedID, !values.contains(where: { $0.id == id }) {
                selectedErrorType = .all
            }
        }
        .onChange(of: scope) { oldScope, newScope in
            guard oldScope.subject != newScope.subject || oldScope.module != newScope.module else { return }
            pruneKnowledgePointFiltersForCurrentScope()
        }
        .onChange(of: selectedErrorType) { _, _ in pruneKnowledgePointFiltersForCurrentScope() }
        .onChange(of: selectedQuantityType) { _, _ in pruneKnowledgePointFiltersForCurrentScope() }
        .onChange(of: showsCategoryControl) { oldValue, newValue in
            if oldValue && !newValue {
                knowledgePointFiltersBySource[scope.reviewSource] = []
                mistakeTagFiltersBySource[scope.reviewSource] = []
            }
        }
        .onChange(of: mistakeTagFilterCacheKey) { _, _ in
            renderLimit = 40
        }
        .onChange(of: hasUnclassifiedTypeAvailable) { _, isAvailable in
            if !isAvailable { clearUnclassifiedTypeSelection() }
        }
        .onChange(of: navigationPath) { _, path in
            let activeEditorKey: String? = path.last.flatMap { route in
                guard case let .editor(kind, recordID) = route, let recordID else { return nil }
                return "\(kind.collection)|\(recordID)"
            }
            if let activeEditorKey, let draft = preparedEditDrafts[activeEditorKey] {
                if preparedEditDrafts.count > 1 { preparedEditDrafts = [activeEditorKey: draft] }
            } else if !preparedEditDrafts.isEmpty {
                preparedEditDrafts = [:]
            }
        }
        .navigationDestination(for: LibraryRoute.self) { route in
            destination(for: route)
                .secondaryPageTabBarHidden()
        }
        .sheet(isPresented: $showBulkSourcePicker) {
            LibraryBulkSourceAssignmentView(records: pendingSourceRecords) { selected, source in
                assignPendingRecords(selected, to: source)
            }
        }
        .alert("来源确认失败", isPresented: Binding(
            get: { sourceAssignmentError != nil },
            set: { if !$0 { sourceAssignmentError = nil } }
        )) {
            Button("好", role: .cancel) { sourceAssignmentError = nil }
        } message: { Text(sourceAssignmentError ?? "") }
        .alert("涂鸦未保存", isPresented: Binding(
            get: { flashcardDoodleError != nil },
            set: { if !$0 { flashcardDoodleError = nil } }
        )) {
            Button("好", role: .cancel) { flashcardDoodleError = nil }
        } message: { Text(flashcardDoodleError ?? "") }
        .overlay {
            if showsKnowledgePointFilter {
                LibraryKnowledgePointFilterDialog(
                    filterTitle: "考点",
                    scopeTitle: knowledgePointFilterScopeTitle,
                    entries: knowledgePointFilterEntries,
                    groups: knowledgePointFilterGroups,
                    initialSelection: selectedKnowledgePointFilters,
                    onClose: { showsKnowledgePointFilter = false },
                    onConfirm: { values in
                        knowledgePointFiltersBySource[scope.reviewSource] = values
                        showsKnowledgePointFilter = false
                        renderLimit = 40
                    }
                )
                .id("library-filter-knowledge-points")
            } else if showsMistakeTagFilter {
                LibraryKnowledgePointFilterDialog(
                    filterTitle: "错因",
                    scopeTitle: mistakeTagFilterScopeTitle,
                    entries: mistakeTagFilterEntries,
                    groups: mistakeTagFilterGroups,
                    initialSelection: selectedMistakeTagFilters,
                    onClose: { showsMistakeTagFilter = false },
                    onConfirm: { values in
                        mistakeTagFiltersBySource[scope.reviewSource] = values
                        showsMistakeTagFilter = false
                        renderLimit = 40
                    }
                )
                .id("library-filter-mistake-tags")
            } else if showNewNoteType {
                noteTypeDialog
            } else if let deleteTarget {
                NativeDeleteDialog(
                    title: "删除\(deleteTarget.kind.rawValue)",
                    message: "删除后无法在 App 内恢复。",
                    onDelete: { remove(deleteTarget); self.deleteTarget = nil },
                    onCancel: { self.deleteTarget = nil }
                )
            }
        }
    }

    private func openEditorAfterMenuDismisses(
        kind: LibraryContentKind,
        recordID: String,
        preparedDraft: LibraryRecordDraft? = nil
    ) {
        let routeKey = "\(kind.collection)|\(recordID)"
        guard pendingEditorRouteKey == nil else { return }
        if let preparedDraft { preparedEditDrafts[routeKey] = preparedDraft }
        pendingEditorRouteKey = routeKey
        LibraryPerformanceLog.editorTransition(
            "push-request",
            recordID: recordID,
            begins: true,
            transitionKey: "route-push"
        )
        Task { @MainActor in
            guard pendingEditorRouteKey == routeKey else { return }
            LibraryPerformanceLog.editorTransition("push-start", recordID: recordID, transitionKey: "route-push")
            await Task.yield()
            guard pendingEditorRouteKey == routeKey else { return }
            LibraryPerformanceLog.editorTransition("push-append", recordID: recordID, transitionKey: "route-push")
            if kind == .errors,
               let record = records.first(where: { $0.collection == kind.collection && $0.recordID == recordID }),
               record.isShenlunRecord,
               record.requiresShenlunAdaptation {
                navigationPath.append(.shenlunAdaptation(recordID: recordID))
            } else {
                navigationPath.append(.editor(kind: kind, recordID: recordID))
            }
            pendingEditorRouteKey = nil
            LibraryPerformanceLog.editorTransition(
                "push-end",
                recordID: recordID,
                completes: true,
                transitionKey: "route-push"
            )
        }
    }

    private func cancelPendingEditorRoute(kind: LibraryContentKind, recordID: String) {
        let routeKey = "\(kind.collection)|\(recordID)"
        guard pendingEditorRouteKey == routeKey else { return }
        pendingEditorRouteKey = nil
        preparedEditDrafts[routeKey] = nil
        LibraryPerformanceLog.editorTransition(
            "push-cancel",
            recordID: recordID,
            details: "detail-action-cancelled",
            completes: true,
            transitionKey: "route-push"
        )
    }

    @ViewBuilder
    private func destination(for route: LibraryRoute) -> some View {
        switch route {
        case let .analysisSetDetail(recordID):
            analysisSetDetailDestination(recordID)
        case let .analysisSetEditor(recordID, source):
            analysisSetEditorDestination(recordID, source: source)
        case .wordMigrationList:
            LibraryWordMigrationListView()
        case let .wordMigrationDetail(recordID):
            if let record = records.first(where: { $0.collection == "words" && $0.recordID == recordID }) {
                LibraryWordMigrationDetailView(record: record)
            } else {
                NativeStatusCard(
                    title: "词语已更新",
                    detail: "原记录已变化或删除，请返回迁移列表后重试。",
                    systemImage: "exclamationmark.triangle",
                    color: AppTheme.warning
                )
                .padding(20)
            }
        case let .shenlunAdaptation(recordID):
            shenlunAdaptationDestination(recordID: recordID)
        case let .editor(kind, recordID):
            editorDestination(kind: kind, recordID: recordID)
        case let .detail(kind, recordID, cardEntry):
            if let record = detailRecord(kind: kind, recordID: recordID) {
                if kind == .words {
                    WordLibraryRecordDetailView(
                        record: record,
                        onEdit: { openEditorAfterMenuDismisses(kind: .words, recordID: recordID) },
                        onDelete: {
                            remove(LibraryDeleteTarget(kind: kind, recordID: recordID))
                            popCurrentRoute()
                        },
                        onMigrateLegacyWord: {
                            navigationPath.append(.wordMigrationDetail(recordID: recordID))
                        },
                        onOpenLinkedError: { navigationPath.append(.detail(kind: .errors, recordID: $0)) }
                    )
                } else if kind == .errors, record.isShenlunRecord {
                    ShenlunRecordDetailView(
                        record: record,
                        onEdit: { openEditorAfterMenuDismisses(kind: kind, recordID: recordID) },
                        onDelete: {
                            remove(LibraryDeleteTarget(kind: kind, recordID: recordID))
                            popCurrentRoute()
                        }
                    )
                } else if kind == .notes {
                    LibraryNoteDocumentView(scope: scope, record: record)
                } else {
                    standardDetailDestination(record: record, kind: kind, cardEntry: cardEntry)
                }
            } else {
                NativeStatusCard(title: "记录不存在", detail: "这条记录可能已经被删除", systemImage: "exclamationmark.triangle", color: .secondary)
                    .padding(20)
            }
        }
    }

    @ViewBuilder
    private func analysisSetDetailDestination(_ recordID: String) -> some View {
        if let record = analysisSetRecord(id: recordID) {
            LibraryDataAnalysisSetReader(record: record) { set, _ in
                LibraryDataAnalysisSetDetail(
                    set: set,
                    questions: analysisSetMembers(set),
                    onOpenQuestion: { navigationPath.append(.detail(kind: .errors, recordID: $0)) },
                    onEdit: { navigationPath.append(.analysisSetEditor(recordID: recordID, source: set.reviewSource)) }
                )
            }
            .navigationTitle("资料分析套题")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            missingAnalysisSet
        }
    }

    @ViewBuilder
    private func analysisSetEditorDestination(_ recordID: String?, source: LibraryReviewSource) -> some View {
        if let recordID {
            if let record = analysisSetRecord(id: recordID) {
                LibraryDataAnalysisSetReader(record: record, reloadsOnChange: false) { set, originalPayload in
                    LibraryDataAnalysisSetEditor(source: source, existing: set, originalPayload: originalPayload) { _ in
                        popCurrentRoute()
                    }
                }
                .navigationTitle("编辑套题")
                .navigationBarTitleDisplayMode(.inline)
            } else {
                missingAnalysisSet
            }
        } else {
            LibraryDataAnalysisSetEditor(source: source) { id in
                replaceCurrentRoute(with: .analysisSetDetail(recordID: id))
            }
        }
    }

    private var missingAnalysisSet: some View {
        NativeStatusCard(title: "套题不存在", detail: "该套题可能已被移除。", systemImage: "doc.text", color: .secondary)
            .padding(14)
    }

    private func standardDetailDestination(
        record: StoredRecord, kind: LibraryContentKind, cardEntry: LibraryErrorCardEntry?
    ) -> some View {
        let recordID = record.recordID
        let group = record.dataAnalysisSetID.flatMap { analysisSetRecord(id: $0) }
        let groupIDs = group.flatMap(LibraryDataAnalysisSetSummary.init(record:))?.questionIDs ?? []
        let isGroupMember = groupIDs.contains(recordID)
        let pagerIDs = isGroupMember ? groupIDs.filter { id in
            detailRecord(kind: .errors, recordID: id)?.dataAnalysisSetID == group?.recordID
        } : (cardEntry?.visibleIDs ?? [recordID])
        return LibraryRecordDetailView(
            kind: kind,
            scope: scope,
            record: record,
            preparedErrorDetail: kind == .errors ? errorDetailWarmCache.prepared(for: record) : nil,
            onEdit: { openEditorAfterMenuDismisses(kind: kind, recordID: $0) },
            onEditPrepared: { openEditorAfterMenuDismisses(kind: kind, recordID: $0, preparedDraft: $1) },
            onDelete: {
                remove(LibraryDeleteTarget(kind: kind, recordID: $0))
                popCurrentRoute()
            },
            onCancelEditRequest: { cancelPendingEditorRoute(kind: kind, recordID: $0) },
            orderedRecordIDs: kind == .errors ? pagerIDs : [],
            cardTapUptime: cardEntry?.tapUptime,
            loadOrderedRecordIDs: kind == .errors && !isGroupMember ? { orderedVisibleErrorRecordIDs } : nil,
            analysisSetRecord: isGroupMember ? group : nil,
            onOpenLinkedWord: { navigationPath.append(.detail(kind: .words, recordID: $0)) },
            onOpenLinkedNote: { navigationPath.append(.detail(kind: .notes, recordID: $0)) },
            onOpenLinkedError: { navigationPath.append(.detail(kind: .errors, recordID: $0)) }
        )
    }

    private func detailRecord(kind: LibraryContentKind, recordID: String) -> StoredRecord? {
        records.first(where: { $0.collection == kind.collection && $0.recordID == recordID })
            ?? fetchLibraryRecord(collection: kind.collection, recordID: recordID)
    }

    private func analysisSetRecord(id: String) -> StoredRecord? {
        analysisSetRecords.first(where: { $0.recordID == id })
            ?? fetchLibraryRecord(collection: LibraryDataAnalysisSetRepository.collection, recordID: id)
    }

    private func analysisSetMembers(_ set: LibraryDataAnalysisQuestionSet) -> [String: StoredRecord] {
        var members: [String: StoredRecord] = [:]
        for id in set.questionIDs {
            if let record = detailRecord(kind: .errors, recordID: id), record.dataAnalysisSetID == set.id {
                members[id] = record
            }
        }
        return members
    }

    private func fetchLibraryRecord(collection: String, recordID: String) -> StoredRecord? {
        // After a new record is saved, navigation can resolve before @Query publishes the insertion.
        var descriptor = FetchDescriptor<StoredRecord>(predicate: #Predicate {
            $0.collection == collection && $0.recordID == recordID
        })
        descriptor.fetchLimit = 1
        do {
            return try modelContext.fetch(descriptor).first
        } catch {
            LibraryPerformanceLog.event("record.detail.lookup-failed collection=\(collection)", minimumInterval: 0)
            return nil
        }
    }

    @ViewBuilder
    private func shenlunAdaptationDestination(recordID: String) -> some View {
        if let record = records.first(where: { $0.collection == "errors" && $0.recordID == recordID }) {
            ShenlunAdaptationView(record: record) {
                replaceCurrentRoute(with: .editor(kind: .errors, recordID: recordID))
            }
        } else {
            NativeStatusCard(
                title: "记录不存在",
                detail: "无法载入需要适配的申论记录",
                systemImage: "exclamationmark.triangle",
                color: AppTheme.warning
            )
            .padding(20)
        }
    }

    @ViewBuilder
    private func editorDestination(kind: LibraryContentKind, recordID: String?) -> some View {
        if kind == .notes, recordID == nil {
            LibraryNoteDocumentView(
                scope: creationScope(for: .notes),
                preferredType: noteContext.map { context in
                    NoteTypeRepository.types(subject: context.subject, module: context.module, records: records)
                        .first(where: { $0.name == selectedTag })?.name ?? ""
                } ?? ""
            )
        } else if let recordID {
            if let record = records.first(where: { $0.collection == kind.collection && $0.recordID == recordID }) {
                if kind == .notes {
                    LibraryNoteDocumentView(scope: scope, record: record)
                } else if kind == .errors, record.isShenlunRecord, record.requiresShenlunAdaptation {
                    ShenlunAdaptationView(record: record) {
                        replaceCurrentRoute(with: .editor(kind: .errors, recordID: recordID))
                    }
                } else {
                    recordEditor(kind: kind, recordID: recordID, record: record)
                }
            } else {
                NativeStatusCard(
                    title: "记录不存在",
                    detail: "无法载入原记录，已阻止进入空白新建页面",
                    systemImage: "exclamationmark.triangle",
                    color: AppTheme.warning
                )
                .padding(20)
            }
        } else {
            recordEditor(kind: kind, recordID: nil, record: nil)
        }
    }

    private func recordEditor(kind: LibraryContentKind, recordID: String?, record: StoredRecord?) -> some View {
        let preparedDraft = recordID.flatMap { preparedEditDrafts["\(kind.collection)|\($0)"] }
        return LibraryRecordEditorView(
            kind: kind,
            scope: recordID == nil ? creationScope(for: kind) : scope,
            record: record,
            preferredType: recordID == nil ? (kind == .words ? wordCategory.rawValue : selectedTag) : "",
            preferredErrorTypeID: recordID == nil && kind == .errors ? selectedErrorType.selectedID : nil,
            preparedDraft: preparedDraft,
            dismissAfterSave: !(recordID == nil && (kind == .errors || kind == .words)),
            onMigrateLegacyWord: recordID.map { id in
                { replaceCurrentRoute(with: .wordMigrationDetail(recordID: id)) }
            },
            onSaved: { savedID in
                guard recordID == nil, kind == .errors || kind == .words else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard navigationPath.last == .editor(kind: kind, recordID: nil) else { return }
                    replaceCurrentRoute(with: .detail(kind: kind, recordID: savedID))
                    LibraryPerformanceLog.event("record.save.open-detail collection=\(kind.collection)", minimumInterval: 0)
                }
            }
        )
    }

    private func creationScope(for kind: LibraryContentKind) -> LibraryScope {
        if kind == .errors, scope.subject == LibraryErrorTypeSubject.verbalReasoning.rawValue,
           scope.module == nil,
           let id = selectedErrorType.selectedID,
           let module = errorTypes.first(where: { $0.id == id })?.module {
            return LibraryScope(subject: scope.subject, module: module, reviewSource: scope.reviewSource)
        }
        guard scope.subject == "数量关系" else { return scope }
        return LibraryScope(
            subject: "数量关系",
            module: LibraryQuantityTypeSelectionPolicy.concreteType(
                selected: selectedQuantityType,
                availableTypes: quantityQuestionTypes
            ),
            reviewSource: scope.reviewSource
        )
    }

    private func popCurrentRoute() {
        guard !navigationPath.isEmpty else { return }
        navigationPath.removeLast()
    }

    private func replaceCurrentRoute(with route: LibraryRoute) {
        guard !navigationPath.isEmpty else { return }
        navigationPath[navigationPath.count - 1] = route
    }

    @MainActor
    private func flattenAnalysisTagScope() {
        do {
            try LibraryTagScopeMigration.flattenAnalysisIfNeeded(in: modelContext)
        } catch {
            NativePerformanceLog.event("library analysis tag scope migration failed: \(error.localizedDescription)")
        }
    }

    @MainActor
    private func runLegacyIndexMigrationIfNeeded() async {
        guard legacyIndexMigrationVersion < LibraryLegacyIndexMigration.currentVersion else {
            NativePerformanceLog.event("library legacy index migration already current")
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            _ = try await LibraryLegacyIndexMigration.runIfNeeded(
                in: modelContext.container,
                storedVersion: legacyIndexMigrationVersion
            )
            legacyIndexMigrationVersion = LibraryLegacyIndexMigration.currentVersion
            NativePerformanceLog.mark("library legacy index migration task", since: started)
        } catch {
            NativePerformanceLog.event("library legacy index migration failed: \(error.localizedDescription)")
        }
    }

    private func content(availableWindowWidth: CGFloat, contentWidth: CGFloat) -> some View {
        let listHorizontalPadding: CGFloat = 14
        let scopedRecords = sortedScopedRecords
        let tagFilteredRecords: [StoredRecord]
        if kind == .words {
            tagFilteredRecords = scopedRecords
        } else if kind == .errors {
            let knowledgePointMatches = filterRecords(matchingKnowledgePoints: selectedKnowledgePointFilters, from: scopedRecords)
            let mistakeTagMatches = filterRecords(matchingMistakeTags: selectedMistakeTagFilters, from: knowledgePointMatches)
            tagFilteredRecords = selectedTag.isEmpty
                ? mistakeTagMatches
                : filterRecords(matching: selectedTag, from: mistakeTagMatches)
        } else if kind == .notes {
            if let context = noteContext, !selectedTag.isEmpty {
                let selectedScope = NoteTypeScope(subject: context.subject, module: context.module)
                tagFilteredRecords = scopedRecords.filter { record in
                    NoteTypeScope(record: record) == selectedScope
                        && NoteTypeRepository.name(in: record.compatibilityIndexObject ?? [:]) == selectedTag
                }
            } else {
                tagFilteredRecords = scopedRecords
            }
        } else {
            tagFilteredRecords = filterRecords(matching: selectedTag, from: scopedRecords)
        }
        let renderedSnapshots = snapshots(from: tagFilteredRecords)
        let visibleRecords = displayedRecords(from: renderedSnapshots)
        let visibleErrorIDs = kind == .errors ? visibleRecords.map { $0.record.recordID } : []
        let visibleTags = kind != .errors && showsCategoryControl && canShowCategoryControl
            ? availableTags(from: scopedRecords) : []
        let hasMoreVisibleRecords = renderLimit < tagFilteredRecords.count
        let showsTypeFilterOptions = hasVisibleTypeFilterOptions
        let typeFilterStartsImmediately = showsTypeFilterOptions && pendingSourceCount == 0 && !showSearch
        return VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if pendingSourceCount > 0 {
                        HStack(spacing: 9) {
                            Image(systemName: "questionmark.folder.fill")
                                .foregroundStyle(AppTheme.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("有 \(pendingSourceCount) 条记录待确认来源")
                                    .font(AppTheme.inputFont.weight(.semibold))
                                Text("确认后可在真题或模拟题复盘中筛选。")
                                    .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("确认") { showBulkSourcePicker = true }
                                .font(AppTheme.auxiliaryFont.weight(.semibold))
                        }
                        .padding(11)
                        .background(AppTheme.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                    }
                    if showSearch {
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField(searchPrompt, text: $searchText)
                                .modifier(NativeDirectionalTextFieldNavigation())
                                .font(AppTheme.inputFont)
                            Button { searchText = ""; showSearch = false } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: showsTypeFilterOptions ? 8 : 12) {
                        if showsTypeFilterOptions {
                            if usesQuantityTypeFilter { quantityTypeBar }
                            if usesErrorTypeFilter { errorTypeBar }
                        }
                        filterBar(availableTags: visibleTags)
                    }
                    if kind == .words { wordCategoryBar }
                    if kind == .notes, noteContext != nil { noteTypeBar }
                    if kind == .stickies, stickyContext != nil { stickyTagBar }
                    if visibleRecords.isEmpty {
                        VStack(spacing: 10) {
                            NativeStatusCard(
                                title: emptyTitle,
                                detail: emptyDetail,
                                systemImage: emptyIcon,
                                color: .secondary
                            )
                            if kind == .words {
                                Button(action: importWordSamples) {
                                    Label("导入当前分类示例", systemImage: "square.and.arrow.down")
                                }
                                .buttonStyle(NativeSecondaryButtonStyle())
                            }
                        }
                    } else if isGraphReasoningContext, selectedGraphDisplayMode == "flashcards" {
                        GraphReasoningFlashcardView(
                            records: visibleRecords,
                            onDoodleSaveError: { flashcardDoodleError = $0 }
                        )
                    } else {
                        LibraryMasonryGrid(
                            records: visibleRecords,
                            kind: kind,
                            cardSize: cardSize,
                            availableWidth: max(0, contentWidth - 2 * listHorizontalPadding),
                            partitionKey: "\(kind.collection)|\(scope.subject ?? "")|\(scope.module ?? "")|\(scope.reviewSource.rawValue)|\(includesMasteredErrors)|\(selectedTag)|\(knowledgePointFilterCacheKey)|\(mistakeTagFilterCacheKey)|\(selectedQuantityType)|\(selectedErrorType)|\(searchText)|tag-display-\(tagDisplayPreferences.revision)|graph-mode-\(isGraphReasoningContext ? selectedGraphDisplayMode : "none")",
                            onOpen: { open($0, visibleErrorIDs: visibleErrorIDs) },
                            onDelete: { deleteTarget = LibraryDeleteTarget(kind: kind, recordID: $0.record.recordID) },
                            onWarmDetail: warmErrorDetail,
                            hiddenTags: kind == .notes && !selectedTag.isEmpty ? [selectedTag] : [],
                            noteTitlesByID: kind == .errors ? snapshotCache.noteTitles(in: records) : [:],
                            usesMemoryCardPresentation: isGraphReasoningContext && selectedGraphDisplayMode == "memoryCards"
                        )
                    }
                    if hasMoreVisibleRecords {
                        Button {
                            renderLimit += 40
                        } label: {
                            Label("加载更多", systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NativeSecondaryButtonStyle())
                    }
                }
                .padding(.horizontal, listHorizontalPadding)
                .padding(.top, typeFilterStartsImmediately ? 2 : 14)
                .padding(.bottom, 14)
            }
            .contentMargins(.bottom, 12, for: .scrollContent)
        }
        .overlay(alignment: .bottomTrailing) {
            GeometryReader { _ in
                if canCreateRecord {
                    NativeFloatingCreateButton(
                        windowWidth: availableWindowWidth,
                        tabBarVisible: navigationPath.isEmpty,
                        label: "新增\(kind.rawValue)",
                        identifier: "library-add-record"
                    ) {
                        navigationPath.append(.editor(kind: kind, recordID: nil))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
    }

    private var showsAnalysisSets: Bool {
        kind == .errors && scope.subject == SubjectDefinition.dataAnalysisSubject && analysisCategory == .set
    }

    private var analysisSetSummaries: [LibraryDataAnalysisSetSummary] {
        analysisSetRecords.compactMap(LibraryDataAnalysisSetSummary.init(record:))
    }

    private func analysisSetContent(windowWidth: CGFloat) -> some View {
        let sets = analysisSetSummaries.filter { $0.source == scope.reviewSource }
            .sorted { ($0.createdAt ?? .distantPast, $0.id) > ($1.createdAt ?? .distantPast, $1.id) }
        return VStack(spacing: 0) {
            header
            LibraryDataAnalysisSetList(sets: sets) { id in
                navigationPath.append(.analysisSetDetail(recordID: id))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if canCreateRecord {
                NativeFloatingCreateButton(
                    windowWidth: windowWidth, tabBarVisible: navigationPath.isEmpty,
                    label: "新增套题", identifier: "library-add-data-analysis-set"
                ) {
                    navigationPath.append(.analysisSetEditor(recordID: nil, source: scope.reviewSource))
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                reviewSourceSelector
                Spacer(minLength: 0)
                if kind == .errors {
                    LibraryReadingModeToggle(isRedoPractice: $redoPracticeEnabled)
                    .accessibilityLabel(redoPracticeEnabled ? "默认刷题模式" : "默认看题模式")
                }
                if !showsAnalysisSets { headerMenu }
            }

            HStack(spacing: 4) {
                ForEach(availableKinds) { value in
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { kind = value }
                        selectedTag = ""
                        renderLimit = 40
                    } label: {
                        Text(value.rawValue)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(kind == value ? AppTheme.accent : Color.primary)
                            .background(kind == value ? AppTheme.secondaryBackground : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("library-kind-\(value.rawValue)")
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(AppTheme.groupedBackground)
    }

    private var headerMenu: some View {
        Menu {
            Button { showSearch = true } label: { Label("搜索", systemImage: "magnifyingglass") }
            if kind == .words, scope.isLogicFill {
                Section("词语管理") {
                    Button { navigationPath.append(.wordMigrationList) } label: {
                        Label("迁移旧词语", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            if kind == .errors {
                Button { redoPracticeEnabled.toggle() } label: {
                    Label(redoPracticeEnabled ? "错题模式" : "重做模式", systemImage: redoPracticeEnabled ? "doc.text" : "arrow.counterclockwise")
                }
                Toggle(isOn: $includesMasteredErrors) {
                    Label("已掌握", systemImage: "checkmark.circle")
                }
            }
            Section("显示控件") {
                if canShowCategoryControl {
                    Toggle(isOn: $showsCategoryControl) {
                        Label("标签筛选", systemImage: "tag")
                    }
                }
                Toggle(isOn: $showsCardSizeControl) { Label("题卡大小", systemImage: "rectangle.grid.2x2") }
            }
        if hasActiveFilterConditions {
                Section("当前生效筛选") {
                    if !selectedTag.isEmpty { Text("分类：\(selectedTag)") }
                if kind == .errors, !selectedKnowledgePointFilters.isEmpty {
                    Text("考点：已选 \(selectedKnowledgePointFilters.count) 项")
                }
                    if kind == .errors, !selectedMistakeTagFilters.isEmpty {
                        Text("错因：已选 \(selectedMistakeTagFilters.count) 项")
                    }
                    if !selectedQuantityType.isEmpty { Text("题型：\(selectedQuantityType)") }
                    if kind == .words, let category = WordCategory(rawValue: wordCategory.rawValue) {
                        Text("词语类别：\(category.shortTitle)")
                    }
                    Button(role: .destructive, action: clearActiveFilters) {
                        Label("清除筛选", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            Section("来源") {
                Button { selectReviewSource(.pending) } label: {
                    Label("待确认来源（\(pendingSourceCount)）", systemImage: "questionmark.folder")
                }
                if pendingSourceCount > 0 {
                    Button { showBulkSourcePicker = true } label: {
                        Label("批量确认来源（\(pendingSourceCount)）", systemImage: "checkmark.square")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Color.white, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("题库设置与筛选")
    }

    private var reviewSourceSelector: some View {
        HStack(spacing: 2) {
            ForEach([LibraryReviewSource.real, .mock], id: \.self) { source in
                Button { selectReviewSource(source) } label: {
                    Text(source.title)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 116, height: 34)
                        .foregroundStyle(scope.reviewSource == source ? AppTheme.accent : Color.primary)
                        .background(scope.reviewSource == source ? Color.primary.opacity(0.075) : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(width: 116, height: 44)
                .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 44)
        .background {
            Capsule().fill(Color.primary.opacity(0.04)).frame(height: 36)
        }
    }

    private var pendingSourceCount: Int {
        let reviewSources = recordListCache.reviewSources(for: records)
        return records.lazy.filter { record in
            ["errors", "notes", "stickies"].contains(record.collection)
                && scope.contains(record)
                && reviewSources[record.compoundID] == .pending
        }.count
    }

    private var pendingSourceRecords: [StoredRecord] {
        let reviewSources = recordListCache.reviewSources(for: records)
        return records.filter { record in
            ["errors", "notes", "stickies"].contains(record.collection)
                && scope.contains(record)
                && reviewSources[record.compoundID] == .pending
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func assignPendingRecords(_ selectedRecords: [StoredRecord], to source: LibraryReviewSource) {
        do {
            try LibraryReviewSourceRepository.assign(source, to: selectedRecords, allRecords: records, context: modelContext)
            showBulkSourcePicker = false
        } catch {
            sourceAssignmentError = error.localizedDescription
        }
    }

    private func selectReviewSource(_ source: LibraryReviewSource) {
        guard source != scope.reviewSource else { return }
        partitionStates[scope.reviewSource] = LibraryPartitionState(
            scope: scope,
            expandedSubject: expandedSubject,
            kind: kind,
            searchText: searchText,
            selectedTag: selectedTag,
            selectedQuantityType: selectedQuantityType,
            selectedErrorType: selectedErrorType,
            renderLimit: renderLimit,
            wordCategory: wordCategory,
            wordSentiment: wordSentiment,
            wordEntryKind: wordEntryKind
        )
        if let saved = partitionStates[source] {
            scope = saved.scope
            expandedSubject = saved.expandedSubject
            kind = saved.kind
            searchText = saved.searchText
            selectedTag = saved.selectedTag
            selectedQuantityType = saved.selectedQuantityType
            selectedErrorType = saved.selectedErrorType
            renderLimit = saved.renderLimit
            wordCategory = saved.wordCategory
            wordSentiment = saved.wordSentiment
            wordEntryKind = saved.wordEntryKind
            if selectedErrorType == .unclassified || selectedQuantityType == LibraryQuantityTypeSelectionPolicy.unclassifiedTitle,
               !hasUnclassifiedTypeAvailable {
                clearUnclassifiedTypeSelection()
            }
        } else {
            scope = LibraryScope(reviewSource: source)
            expandedSubject = nil
            kind = .errors
            resetContextFilters()
        }
        if kind == .words {
            selectedTag = ""
            wordSentiment = ""
            wordEntryKind = ""
        }
    }

    @ViewBuilder
    private func filterBar(availableTags: [String]) -> some View {
        if hasVisibleFilterControls {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    categoryFilterControl(availableTags: availableTags)
                    cardSizeControl
                    graphModeControl
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        categoryFilterControl(availableTags: availableTags)
                        cardSizeControl
                    }
                    graphModeControl
                }

                VStack(alignment: .leading, spacing: 8) {
                    categoryFilterControl(availableTags: availableTags)
                    cardSizeControl
                    graphModeControl
                }
            }
        }
    }

    @ViewBuilder
    private func categoryFilterControl(availableTags: [String]) -> some View {
            if kind == .errors, showsCategoryControl, canShowCategoryControl {
                let selectedFilterCount = selectedKnowledgePointFilters.count + selectedMistakeTagFilters.count
                Menu {
                    if !knowledgePointFilterEntries.isEmpty || !selectedKnowledgePointFilters.isEmpty {
                        Button("考点 · \(selectedKnowledgePointFilters.count)") { showsKnowledgePointFilter = true }
                    }
                    if !mistakeTagFilterEntries.isEmpty || !selectedMistakeTagFilters.isEmpty {
                        Button("错因 · \(selectedMistakeTagFilters.count)") { showsMistakeTagFilter = true }
                    }
                } label: {
                    filterLabel(selectedFilterCount == 0 ? "筛选标签" : "筛选标签 · \(selectedFilterCount)")
                }
                .accessibilityIdentifier("library-label-filter")
            } else if kind != .words, showsCategoryControl && canShowCategoryControl && !availableTags.isEmpty {
                Menu {
                    Button(kind == .notes ? "全部标签" : "全部标签/标记") { selectTag("") }
                    ForEach(availableTags, id: \.self) { tag in
                        Button(tag) { selectTag(tag) }
                    }
                } label: {
                    filterLabel(selectedTag.isEmpty ? "标签/标记" : selectedTag)
                }
            }
    }

    @ViewBuilder
    private var cardSizeControl: some View {
        if showsCardSizeControl {
            let selectedSize = cardSize
            HStack(spacing: 1) {
                ForEach(LibraryCardSize.allCases) { size in
                    Button(size.rawValue) {
                        cardSizePreferences.set(size, for: kind, in: scope, quantityType: selectedQuantityType)
                    }
                    .font(AppTheme.auxiliaryFont.weight(selectedSize == size ? .semibold : .regular))
                    .foregroundStyle(selectedSize == size ? AppTheme.accent : Color.secondary)
                    .frame(width: 27, height: 28)
                    .background(selectedSize == size ? AppTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    .buttonStyle(.plain)
                    .accessibilityLabel("题卡大小：\(size.rawValue)")
                    .accessibilityAddTraits(selectedSize == size ? .isSelected : [])
                }
            }
            .padding(3)
            .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private var graphModeControl: some View {
            if isGraphReasoningContext {
                HStack(spacing: 1) {
                    graphModeButton("卡片", value: "cards")
                    graphModeButton("默卡", value: "memoryCards")
                    graphModeButton("闪卡", value: "flashcards")
                }
                .padding(3)
                .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
    }

    private var canShowCategoryControl: Bool {
        guard kind == .errors else { return false }
        return !knowledgePointFilterEntries.isEmpty || !mistakeTagFilterEntries.isEmpty
    }

    private var hasVisibleFilterControls: Bool {
        (showsCategoryControl && canShowCategoryControl)
            || showsCardSizeControl
            || isGraphReasoningContext
    }

    private var hasActiveFilterConditions: Bool {
        !selectedTag.isEmpty || (kind == .errors && !selectedKnowledgePointFilters.isEmpty)
            || (kind == .errors && !selectedMistakeTagFilters.isEmpty)
            || !selectedQuantityType.isEmpty || selectedErrorType != .all
    }

    private func clearActiveFilters() {
        selectedTag = ""
        knowledgePointFiltersBySource[scope.reviewSource] = []
        mistakeTagFiltersBySource[scope.reviewSource] = []
        selectedQuantityType = ""
        selectedErrorType = .all
        wordEntryKind = ""
        wordSentiment = ""
        renderLimit = 40
    }

    private func graphModeButton(_ title: String, value: String) -> some View {
        Button { graphDisplayMode = value } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selectedGraphDisplayMode == value ? AppTheme.accent : Color.secondary)
                .frame(width: 38, height: 28)
                .background(selectedGraphDisplayMode == value ? AppTheme.accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(selectedGraphDisplayMode == value ? "已选中" : "未选中")
    }

    private var selectedGraphDisplayMode: String {
        ["cards", "memoryCards", "flashcards"].contains(graphDisplayMode) ? graphDisplayMode : "cards"
    }

    private func filterLabel(_ value: String) -> some View {
        HStack(spacing: 4) {
            Text(value).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .font(AppTheme.auxiliaryFont)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var availableKinds: [LibraryContentKind] {
        var values: [LibraryContentKind] = [.errors, .notes]
        if scope.isLogicFill { values.append(.words) }
        values.append(.stickies)
        return values
    }

    private func snapshots(from scopedRecords: [StoredRecord]) -> [LibraryRecordSnapshot] {
        let wordNames = snapshotCache.wordNames(in: records)
        let examTitles = snapshotCache.examTitles(in: records)
        let typesBySubject = kind == .errors ? snapshotCache.knowledgePointCatalog(records: records).typesBySubject : [:]
        let stars = kind == .errors ? snapshotCache.tagStars(in: records) : []
        return Array(scopedRecords.prefix(renderLimit)).map { record in
            let subject = SubjectModuleTitle.normalized(nonEmpty(record.subject) ?? record.indexObject?["subject"] as? String)
            return snapshotCache.snapshot(
                record: record,
                linkedWordNamesByID: wordNames,
                includeImages: includesQuestionImages(in: record),
                reviewSource: scope.reviewSource,
                sourceExamTitlesByID: examTitles,
                knowledgePointNames: knowledgePointNames(for: record),
                tagDisplaySettings: tagDisplaySettings(for: record),
                errorTypes: typesBySubject[subject] ?? [],
                tagStars: stars
            )
        }
    }

    private func tagDisplaySettings(for record: StoredRecord) -> LibraryTagDisplaySettings {
        guard record.collection == "errors" else { return .defaults }
        let object = record.indexObject ?? [:]
        let subject = [record.subject, object["subject"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        let module = [record.module, object["module"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        return tagDisplayPreferences.settings(
            for: LibraryTagDisplayScope(subject: subject, module: module)
        )
    }

    private func knowledgePointNames(for record: StoredRecord) -> Set<String> {
        guard record.collection == "errors" else { return [] }
        let object = record.indexObject ?? [:]
        let subject = [record.subject, object["subject"] as? String, scope.subject]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        let module = [record.module, object["module"] as? String, scope.module]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard !module.isEmpty else { return [] }
        return snapshotCache.knowledgePointCatalog(records: records).names(subject: subject, module: module)
    }

    private func includesQuestionImages(in record: StoredRecord) -> Bool {
        guard kind == .errors, record.collection == "errors" else { return false }
        let indexObject = record.indexObject ?? [:]
        if (indexObject["imageCount"] as? NSNumber)?.intValue == 0 { return false }
        let subject = [record.subject, indexObject["subject"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { SubjectModuleTitle.normalized($0) } ?? ""
        if LibraryRecordSnapshot.usesSingleCardImagePreview(subject: subject) { return true }
        guard subject == "判断推理" else { return false }
        let module = [record.module, indexObject["module"] as? String]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { SubjectModuleTitle.normalized($0) } ?? ""
        return module == "图形推理"
    }

    private var isQuantityContext: Bool { scope.subject == "数量关系" && scope.module == nil }
    private var usesQuantityTypeFilter: Bool {
        isQuantityContext && (kind == .errors || kind == .notes)
    }
    private var usesErrorTypeFilter: Bool {
        kind == .errors && errorTypeSubject != nil
    }
    private var hasVisibleTypeFilterOptions: Bool {
        if usesQuantityTypeFilter {
            return !quantityQuestionTypes.isEmpty
        }
        return usesErrorTypeFilter && !errorTypes.isEmpty
    }

    private func clearUnclassifiedTypeSelection() {
        if usesQuantityTypeFilter, selectedQuantityType == LibraryQuantityTypeSelectionPolicy.unclassifiedTitle {
            selectedQuantityType = ""
        } else if usesErrorTypeFilter, selectedErrorType == .unclassified {
            selectedErrorType = .all
        }
    }

    private var hasUnclassifiedTypeAvailable: Bool {
        guard hasVisibleTypeFilterOptions else { return false }
        let keyword = normalizedSearch(searchText)
        let linkedWordNames = keyword.isEmpty ? [:] : snapshotCache.wordNames(in: records)
        let examTitles = !keyword.isEmpty && scope.reviewSource == .mock
            ? snapshotCache.examTitles(in: records)
            : [:]
        let referenceIndex = selectedKnowledgePointFilters.isEmpty ? [:] : knowledgePointReferenceIndex
        return recordListCache.hasVisibleUnclassifiedTypeRecord(
            records: records,
            kind: kind,
            scope: scope,
            selectedTag: selectedTag,
            selectedKnowledgePoints: selectedKnowledgePointFilters,
            selectedMistakeTags: selectedMistakeTagFilters,
            search: keyword,
            includesMasteredErrors: includesMasteredErrors,
            validErrorTypeIDs: Set(errorTypes.map(\.id)),
            quantityTypes: Set(quantityQuestionTypes)
        ) { record in
            snapshotCache.snapshot(
                record: record,
                linkedWordNamesByID: linkedWordNames,
                includeImages: false,
                reviewSource: scope.reviewSource,
                sourceExamTitlesByID: examTitles,
                knowledgePointNames: knowledgePointNames(for: record)
            )
        } mistakeTagMatches: { record in
            LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: mistakeTagReferences(for: record),
                selectedReferences: selectedMistakeTagFilters
            )
        } knowledgePointMatches: { record in
            LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: referenceIndex[record.compoundID] ?? [],
                selectedReferences: selectedKnowledgePointFilters
            )
        }
    }
    private var cardSize: LibraryCardSize {
        cardSizePreferences.size(for: kind, in: scope, quantityType: selectedQuantityType)
    }
    private var isGraphReasoningContext: Bool {
        kind == .errors && scope.subject == "判断推理" && scope.module == "图形推理"
    }
    private var quantityQuestionTypes: [String] { recordListCache.quantityTypes(records: records) }

    private var errorTypeSubject: LibraryErrorTypeSubject? {
        scope.subject.flatMap(LibraryErrorTypeSubject.init(rawValue:))
    }

    private var errorTypes: [LibraryErrorType] {
        guard let errorTypeSubject else { return [] }
        let entries = snapshotCache.knowledgePointCatalog(records: records).types(for: errorTypeSubject)
        guard let module = scope.module else { return entries }
        return entries.filter { $0.isAvailable(in: module) }
    }

    private var selectedKnowledgePointFilters: [LibraryKnowledgePointReference] {
        knowledgePointFiltersBySource[scope.reviewSource] ?? []
    }

    private var selectedMistakeTagFilters: [LibraryKnowledgePointReference] {
        mistakeTagFiltersBySource[scope.reviewSource] ?? []
    }

    private var knowledgePointFilterCacheKey: String {
        selectedKnowledgePointFilters.map(\.id).sorted().joined(separator: "\u{1e}")
    }

    private var mistakeTagFilterCacheKey: String {
        selectedMistakeTagFilters.map(\.id).sorted().joined(separator: "\u{1e}")
    }

    private var knowledgePointFilterScopeTitle: String {
        if let selectedID = selectedErrorType.selectedID,
           let type = errorTypes.first(where: { $0.id == selectedID }) {
            return "\(scope.title) · \(type.name)"
        }
        if scope.subject == "数量关系", !selectedQuantityType.isEmpty {
            return "数量关系 · \(selectedQuantityType)"
        }
        return scope.title
    }

    private var knowledgePointFilterGroups: [LibraryKnowledgePointGroup] {
        if let subject = errorTypeSubject {
            if subject == .dataAnalysis, selectedErrorType != .all {
                return LibraryKnowledgePointGroupRepository.groups(
                    subject: subject.rawValue, module: LibraryTagScopeMigration.dataAnalysisModule,
                    typeID: selectedErrorType.selectedID, records: records
                )
            }
            if let selectedID = selectedErrorType.selectedID,
               let type = errorTypes.first(where: { $0.id == selectedID }),
               let module = type.module ?? scope.module {
                return LibraryKnowledgePointGroupRepository.groups(
                    subject: subject.rawValue, module: module, typeID: selectedID, records: records
                )
            }
            if selectedErrorType == .unclassified, let module = scope.module {
                return LibraryKnowledgePointGroupRepository.groups(subject: subject.rawValue, module: module, records: records)
            }
            return []
        }
        guard let module = knowledgePointFilterModule else { return [] }
        return LibraryKnowledgePointGroupRepository.groups(subject: scope.subject ?? "", module: module, records: records)
    }

    private var knowledgePointFilterModule: String? {
        if errorTypeSubject == .dataAnalysis { return LibraryTagScopeMigration.dataAnalysisModule }
        if let module = scope.module { return module }
        if scope.subject == "言语理解",
           let selectedID = selectedErrorType.selectedID,
           let type = errorTypes.first(where: { $0.id == selectedID }) {
            return type.module
        }
        if scope.subject == "数量关系", !selectedQuantityType.isEmpty,
           selectedQuantityType != LibraryQuantityTypeSelectionPolicy.unclassifiedTitle {
            return selectedQuantityType
        }
        return nil
    }

    private var knowledgePointFilterEntries: [LibraryKnowledgePointPickerEntry] {
        guard kind == .errors else { return [] }
        let errorTypeKey = selectedErrorType.selectedID
            ?? (selectedErrorType == .unclassified ? "unclassified" : "all")
        let key = [
            scope.subject ?? "", scope.module ?? "", scope.reviewSource.rawValue,
            selectedQuantityType, errorTypeKey
        ].joined(separator: "\u{1f}")
        return recordListCache.knowledgePointEntries(records: records, key: key) {
            buildKnowledgePointFilterEntries()
        }
    }

    private var mistakeTagFilterScopeTitle: String {
        if let selectedID = selectedErrorType.selectedID,
           let type = errorTypes.first(where: { $0.id == selectedID }) {
            return "\(scope.title) · \(type.name)"
        }
        if scope.subject == "数量关系", !selectedQuantityType.isEmpty {
            return "数量关系 · \(selectedQuantityType)"
        }
        return scope.title
    }

    private var mistakeTagFilterScope: (module: String, typeID: String?)? {
        if errorTypeSubject == .dataAnalysis, selectedErrorType != .all {
            return (LibraryTagScopeMigration.dataAnalysisModule, selectedErrorType.selectedID)
        }
        if let selectedID = selectedErrorType.selectedID,
           let type = errorTypes.first(where: { $0.id == selectedID }) {
            let modules = type.module.map { [$0] }
                ?? scope.module.map { [$0] }
                ?? Array(Set(sortedScopedRecords.compactMap { nonEmpty($0.module) ?? nonEmpty($0.indexObject?["module"] as? String) })).sorted()
            guard modules.count == 1, let module = modules.first else { return nil }
            return (module, selectedID)
        }
        if selectedErrorType == .unclassified, let module = scope.module {
            return (module, nil)
        }
        if scope.subject == "数量关系", !selectedQuantityType.isEmpty {
            return (
                selectedQuantityType == LibraryQuantityTypeSelectionPolicy.unclassifiedTitle ? "" : selectedQuantityType,
                nil
            )
        }
        if let module = scope.module { return (module, nil) }
        return nil
    }

    private var mistakeTagFilterGroups: [LibraryKnowledgePointGroup] {
        guard let subject = scope.subject, let filterScope = mistakeTagFilterScope else { return [] }
        return LibraryKnowledgePointGroupRepository.groups(
            subject: subject,
            module: filterScope.module,
            typeID: filterScope.typeID,
            category: .mistakeTag,
            records: records
        )
    }

    private var mistakeTagFilterEntries: [LibraryKnowledgePointPickerEntry] {
        guard kind == .errors else { return [] }
        let errorTypeKey = selectedErrorType.selectedID
            ?? (selectedErrorType == .unclassified ? "unclassified" : "all")
        let key = [
            "mistakeTag", scope.subject ?? "", scope.module ?? "", scope.reviewSource.rawValue,
            selectedQuantityType, errorTypeKey
        ].joined(separator: "\u{1f}")
        return recordListCache.mistakeTagEntries(records: records, key: key) {
            buildMistakeTagFilterEntries()
        }
    }

    private func buildMistakeTagFilterEntries() -> [LibraryKnowledgePointPickerEntry] {
        guard kind == .errors else { return [] }
        let modules = errorTypeSubject == .dataAnalysis ? [LibraryTagScopeMigration.dataAnalysisModule] :
            Array(Set(sortedScopedRecords.compactMap { record in
            nonEmpty(record.module) ?? nonEmpty(record.indexObject?["module"] as? String)
        }).union(scope.module.map { [$0] } ?? [])).sorted()
        var catalogScopes: [(module: String, typeID: String?)] = []

        if errorTypeSubject != nil {
            if let selectedID = selectedErrorType.selectedID,
               let type = errorTypes.first(where: { $0.id == selectedID }) {
                let typeModules = errorTypeSubject == .dataAnalysis
                    ? modules : (type.module.map { [$0] } ?? scope.module.map { [$0] } ?? modules)
                catalogScopes.append(contentsOf: typeModules.map { ($0, selectedID) })
            } else if selectedErrorType != .unclassified {
                for type in errorTypes {
                    let typeModules = errorTypeSubject == .dataAnalysis
                        ? modules : (type.module.map { [$0] } ?? scope.module.map { [$0] } ?? modules)
                    catalogScopes.append(contentsOf: typeModules.map { ($0, type.id) })
                }
            }
            if selectedErrorType == .all || selectedErrorType == .unclassified {
                catalogScopes.append(contentsOf: modules.map { ($0, nil) })
            }
        } else if scope.subject == "数量关系" {
            if !selectedQuantityType.isEmpty {
                let module = selectedQuantityType == LibraryQuantityTypeSelectionPolicy.unclassifiedTitle
                    ? ""
                    : selectedQuantityType
                catalogScopes.append((module, nil))
            } else {
                catalogScopes.append(contentsOf: modules.map { ($0, nil) })
                if sortedScopedRecords.contains(where: { nonEmpty($0.module) == nil && nonEmpty($0.indexObject?["module"] as? String) == nil }) {
                    catalogScopes.append(("", nil))
                }
            }
        } else {
            catalogScopes.append(contentsOf: modules.map { ($0, nil) })
        }

        var seenScopes = Set<String>()
        catalogScopes = catalogScopes.filter { seenScopes.insert("\($0.module)\u{1f}\($0.typeID ?? "")").inserted }
        var references: [LibraryKnowledgePointReference] = []
        for catalogScope in catalogScopes {
            references.append(contentsOf: LibraryMistakeTagRepository.tags(
                subject: scope.subject ?? "",
                module: catalogScope.module,
                typeID: catalogScope.typeID,
                records: records
            ).map {
                LibraryKnowledgePointReference(module: catalogScope.module.isEmpty ? nil : catalogScope.module,
                                               typeID: catalogScope.typeID, name: $0)
            })
        }
        for record in sortedScopedRecords {
            references.append(contentsOf: mistakeTagReferences(for: record))
        }

        let unique = LibraryKnowledgePointFilterPolicy.unique(references)
        let nameCounts = unique.reduce(into: [String: Int]()) { counts, reference in
            counts[reference.name, default: 0] += 1
        }
        let typeCatalog = errorTypeSubject.map { LibraryErrorTypeRepository.types(for: $0, records: records) } ?? []
        let filterScope = mistakeTagFilterScope
        let filterGroups = mistakeTagFilterGroups
        let groupIDs = Set(filterGroups.map(\.id))

        return unique.map { reference in
            let title: String
            if nameCounts[reference.name, default: 0] > 1 {
                if let typeID = reference.typeID {
                    let typeName = typeCatalog.first(where: { $0.id == typeID })?.name ?? "题型已删除"
                    title = "\(reference.module ?? scope.subject ?? "未分类") · \(typeName) · \(reference.name)"
                } else {
                    title = "\(reference.module ?? "未分类") · 未分类 · \(reference.name)"
                }
            } else {
                title = reference.name
            }
            let groupID: String?
            if let filterScope,
               (reference.module ?? "") == filterScope.module,
               reference.typeID == filterScope.typeID {
                let candidate = filterGroups.first(where: { $0.memberNames.contains(reference.name) })?.id
                groupID = candidate.flatMap { groupIDs.contains($0) ? $0 : nil }
            } else {
                groupID = nil
            }
            return LibraryKnowledgePointPickerEntry(
                item: LibraryKnowledgePointTagItem(reference: reference, title: title, isSelected: false),
                groupID: groupID
            )
        }
    }

    private func buildKnowledgePointFilterEntries() -> [LibraryKnowledgePointPickerEntry] {
        guard kind == .errors else { return [] }
        var catalogReferences: [LibraryKnowledgePointReference] = []
        var recordReferences: [LibraryKnowledgePointReference] = []
        let referenceIndex = knowledgePointReferenceIndex
        let typeCatalog = errorTypeSubject.map { LibraryErrorTypeRepository.types(for: $0, records: records) } ?? []
        let modules = errorTypeSubject == .dataAnalysis ? Set([LibraryTagScopeMigration.dataAnalysisModule]) :
            Set(sortedScopedRecords.compactMap { record in
            nonEmpty(record.module) ?? nonEmpty(record.indexObject?["module"] as? String)
        }).union(knowledgePointFilterModule.map { [$0] } ?? [])

        for record in sortedScopedRecords {
            recordReferences.append(contentsOf: referenceIndex[record.compoundID] ?? [])
        }

        if let typeSubject = errorTypeSubject {
            for type in errorTypes {
                if let selectedID = selectedErrorType.selectedID, selectedID != type.id { continue }
                if selectedErrorType == .unclassified { continue }
                let module: String? = typeSubject == .dataAnalysis
                    ? LibraryTagScopeMigration.dataAnalysisModule : (type.module ?? scope.module)
                for name in VerbalReasoningKnowledgePointRepository.tags(
                    module: module ?? "", typeID: type.id, records: records,
                    subject: typeSubject.rawValue
                ) {
                    catalogReferences.append(LibraryKnowledgePointReference(module: module, typeID: type.id, name: name))
                }
            }
            if selectedErrorType == .all || selectedErrorType == .unclassified {
                for module in modules {
                    for name in TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: records) {
                        catalogReferences.append(LibraryKnowledgePointReference(module: module, name: name))
                    }
                }
            }
        } else {
            for module in modules {
                for name in TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: records) {
                    catalogReferences.append(LibraryKnowledgePointReference(module: module, name: name))
                }
            }
        }

        let unique = LibraryKnowledgePointFilterPolicy.unique(catalogReferences + recordReferences)
        let nameCounts = unique.reduce(into: [String: Int]()) { counts, reference in
            counts[reference.name, default: 0] += 1
        }
        let filterGroups = knowledgePointFilterGroups
        let selectedGroupIDs = Set(filterGroups.map(\.id))
        return unique.map { reference in
            let title: String
            if nameCounts[reference.name, default: 0] > 1 {
                let module = SubjectDefinition.moduleTitle(reference.module ?? scope.subject ?? "旧考点", subject: scope.subject)
                if let typeID = reference.typeID {
                    let typeName = typeCatalog.first(where: { $0.id == typeID })?.name ?? "题型已删除"
                    title = "\(module) · \(typeName) · \(reference.name)"
                } else {
                    title = "\(module) · 未分类 · \(reference.name)"
                }
            } else {
                title = reference.name
            }
            let groupID: String?
            if let module = reference.module,
               module == knowledgePointFilterModule,
               (reference.typeID == nil || !filterGroups.isEmpty) {
                let candidateID = filterGroups.first(where: { $0.memberNames.contains(reference.name) })?.id
                groupID = candidateID.flatMap { selectedGroupIDs.contains($0) ? $0 : nil }
            } else {
                groupID = nil
            }
            return LibraryKnowledgePointPickerEntry(
                item: LibraryKnowledgePointTagItem(
                    reference: reference,
                    title: title,
                    isSelected: false
                ),
                groupID: groupID
            )
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func mistakeTagReferences(for record: StoredRecord) -> [LibraryKnowledgePointReference] {
        let index = record.indexObject ?? [:]
        if index["mistakeTagRefs"] != nil {
            return LibraryMistakeTagPolicy.references(from: index)
        }
        return LibraryMistakeTagPolicy.references(from: record.jsonObject ?? index)
    }

    private var knowledgePointReferenceIndex: [String: [LibraryKnowledgePointReference]] {
        recordListCache.knowledgePointReferenceIndex(records: records, subject: scope.subject) {
            let errorRecords = records.filter { $0.collection == "errors" }
            let typeSubject = scope.subject.flatMap(LibraryErrorTypeSubject.init(rawValue:))
            let catalog = snapshotCache.knowledgePointCatalog(records: records)
            let typedTypes = typeSubject.map { catalog.types(for: $0) } ?? []
            let analysisModule = LibraryTagScopeMigration.dataAnalysisModule
            let modules = Set(errorRecords.compactMap { record in
                nonEmpty(record.module) ?? nonEmpty(record.indexObject?["module"] as? String)
            }).union([analysisModule])
            let legacyNamesByModule = Dictionary(uniqueKeysWithValues: modules.map { module in
                (module, catalog.legacyNamesByModule[module] ?? [])
            })
            var typedNamesByScope: [String: Set<String>] = [:]
            for type in typedTypes {
                let typeModules = typeSubject == .dataAnalysis
                    ? [analysisModule] : (type.module.map { [$0] } ?? Array(modules))
                for module in typeModules {
                    typedNamesByScope["\(module)\u{1f}\(type.id)"] = catalog.typedNames(
                        module: module,
                        typeID: type.id,
                        subject: typeSubject?.rawValue ?? "言语理解"
                    )
                }
            }
            return Dictionary(uniqueKeysWithValues: errorRecords.map { record in
                (record.compoundID, resolveKnowledgePointReferences(
                    for: record,
                    typedTypes: typedTypes,
                    typeSubject: typeSubject,
                    legacyNamesByModule: legacyNamesByModule,
                    typedNamesByScope: typedNamesByScope
                ))
            })
        }
    }

    private func resolveKnowledgePointReferences(
        for record: StoredRecord,
        typedTypes: [LibraryErrorType],
        typeSubject: LibraryErrorTypeSubject?,
        legacyNamesByModule: [String: Set<String>],
        typedNamesByScope: [String: Set<String>]
    ) -> [LibraryKnowledgePointReference] {
        var object = record.indexObject ?? [:]
        let isAnalysis = (record.subject ?? object["subject"] as? String) == SubjectDefinition.dataAnalysisSubject
        let recordModule: String? = isAnalysis
            ? LibraryTagScopeMigration.dataAnalysisModule : (nonEmpty(record.module) ?? nonEmpty(object["module"] as? String))
        if nonEmpty(object["knowledgePoint"] as? String) == nil,
           let fallback = nonEmpty(object["point"] as? String) ?? nonEmpty(object["topic"] as? String) {
            object["knowledgePoint"] = fallback
        }
        var knownNames = recordModule.flatMap { legacyNamesByModule[$0] } ?? []
        if let recordModule {
            let scopePrefix = "\(recordModule)\u{1f}"
            for (scope, names) in typedNamesByScope where scope.hasPrefix(scopePrefix) {
                knownNames.formUnion(names)
            }
        }
        let source = LibraryKnowledgePointReferencePolicy.references(from: object, knownNames: knownNames)
        guard typeSubject != nil, let recordModule else {
            return source.map { reference in
                guard reference.module == nil, let recordModule else { return reference }
                return LibraryKnowledgePointReference(module: recordModule, typeID: reference.typeID, name: reference.name)
            }
        }
        let rawTypeID = nonEmpty(object["errorTypeID"] as? String)
        let legacyNames = legacyNamesByModule[recordModule] ?? []
        return source.map { reference in
            if let typeID = reference.typeID {
                if reference.module != nil { return reference }
                let type = typedTypes.first { $0.id == typeID && $0.isAvailable(in: recordModule) }
                let referenceModule = isAnalysis ? recordModule : (type?.module ?? recordModule)
                return LibraryKnowledgePointReference(module: referenceModule, typeID: typeID, name: reference.name)
            }
            if reference.module != nil { return reference }
            if legacyNames.contains(reference.name) {
                return LibraryKnowledgePointReference(module: recordModule, name: reference.name)
            }
            if let rawTypeID,
               typedNamesByScope["\(recordModule)\u{1f}\(rawTypeID)"]?.contains(reference.name) == true {
                return LibraryKnowledgePointReference(module: recordModule, typeID: rawTypeID, name: reference.name)
            }
            return LibraryKnowledgePointReference(module: recordModule, name: reference.name)
        }
    }

    private func pruneKnowledgePointFiltersForCurrentScope() {
        let currentKnowledgePoints = selectedKnowledgePointFilters
        if !currentKnowledgePoints.isEmpty {
            knowledgePointFiltersBySource[scope.reviewSource] = LibraryKnowledgePointFilterPolicy.preservingAvailableSelection(
                currentKnowledgePoints,
                among: knowledgePointFilterEntries.map(\.item.reference)
            )
        }
        let currentMistakeTags = selectedMistakeTagFilters
        if !currentMistakeTags.isEmpty {
            mistakeTagFiltersBySource[scope.reviewSource] = LibraryKnowledgePointFilterPolicy.preservingAvailableSelection(
                currentMistakeTags,
                among: mistakeTagFilterEntries.map(\.item.reference)
            )
        }
    }

    private var sortedScopedRecords: [StoredRecord] {
        let scoped = recordListCache.sortedScopedRecords(
            records: records,
            kind: kind,
            scope: scope,
            selectedQuantityType: selectedQuantityType,
            errorTypeFilter: errorTypeSubject == nil ? .all : selectedErrorType,
            validErrorTypeIDs: selectedErrorType == .all ? [] : Set(errorTypes.map(\.id))
        )
        guard kind == .errors, scope.subject == SubjectDefinition.dataAnalysisSubject,
              !analysisSetRecords.isEmpty else { return scoped }
        let knownSetIDs = Set(analysisSetRecords.map(\.recordID))
        return scoped.filter { $0.dataAnalysisSetID.map(knownSetIDs.contains) != true }
    }

    private var orderedVisibleErrorRecordIDs: [String] {
        guard kind == .errors else { return [] }
        let scoped = sortedScopedRecords
        let keyword = normalizedSearch(searchText)
        let examTitles = !keyword.isEmpty && scope.reviewSource == .mock ? snapshotCache.examTitles(in: records) : [:]
        return recordListCache.visibleErrorIDs(
            tag: "\(selectedTag)|\(knowledgePointFilterCacheKey)|\(mistakeTagFilterCacheKey)", search: keyword, includesMastered: includesMasteredErrors,
            examTitleRevision: snapshotCache.examTitleRevision
        ) {
            let knowledgePointCandidates = filterRecords(matchingKnowledgePoints: selectedKnowledgePointFilters, from: scoped)
            let mistakeTagCandidates = filterRecords(matchingMistakeTags: selectedMistakeTagFilters, from: knowledgePointCandidates)
            let candidates = selectedTag.isEmpty
                ? mistakeTagCandidates
                : filterRecords(matching: selectedTag, from: mistakeTagCandidates)
            if keyword.isEmpty && selectedTag.isEmpty && selectedKnowledgePointFilters.isEmpty && selectedMistakeTagFilters.isEmpty {
                if includesMasteredErrors { return candidates.map(\.recordID) }
                return candidates.compactMap { record in
                    let index = record.indexObject ?? [:]
                    let status = [index["status"], index["masteryStatus"]]
                        .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty }
                    return status == "已掌握" ? nil : record.recordID
                }
            }
            let snapshots = candidates.map {
                LibraryRecordSnapshot(
                    record: $0,
                    sourceExamTitlesByID: examTitles,
                    reviewSource: scope.reviewSource,
                    knowledgePointNames: knowledgePointNames(for: $0)
                )
            }
            return displayedRecords(from: snapshots).map { $0.record.recordID }
        }
    }

    private func displayedRecords(from snapshots: [LibraryRecordSnapshot]) -> [LibraryRecordSnapshot] {
        let keyword = normalizedSearch(searchText)
        let referenceIndex = selectedKnowledgePointFilters.isEmpty ? [:] : knowledgePointReferenceIndex
        return snapshots.filter { snapshot in
            let matchesSearch = keyword.isEmpty || normalizedSearch(snapshot.searchableText).contains(keyword)
            let matchesMasteredVisibility = kind != .errors || includesMasteredErrors || snapshot.status != "已掌握"
            let matchesTag = kind == .words || selectedTag.isEmpty || snapshot.tags.contains(selectedTag)
            let matchesKnowledgePoint = kind != .errors || LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: referenceIndex[snapshot.record.compoundID] ?? [],
                selectedReferences: selectedKnowledgePointFilters
            )
            let matchesMistakeTag = kind != .errors || LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: mistakeTagReferences(for: snapshot.record),
                selectedReferences: selectedMistakeTagFilters
            )
            let matchesWordCategory = kind != .words || snapshot.category == wordCategory.rawValue
            return matchesSearch && matchesMasteredVisibility && matchesTag && matchesKnowledgePoint
                && matchesMistakeTag && matchesWordCategory
        }
    }

    private func normalizedSearch(_ value: String) -> String {
        LibrarySnapshotSearch.normalize(value)
    }

    private var quantityTypeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(quantityQuestionTypes, id: \.self) { type in
                    quantityTypeChip(type, value: type)
                }
                if hasUnclassifiedTypeAvailable {
                    quantityTypeChip(LibraryQuantityTypeSelectionPolicy.unclassifiedTitle, value: LibraryQuantityTypeSelectionPolicy.unclassifiedTitle)
                }
            }
        }
        .contentMargins(.horizontal, 1, for: .scrollContent)
        .accessibilityIdentifier("library-quantity-type-filter")
    }

    private func quantityTypeChip(_ title: String, value: String) -> some View {
        typeFilterChip(title, selected: selectedQuantityType == value) {
            selectedQuantityType = selectedQuantityType == value ? "" : value
            selectedTag = ""
            renderLimit = 40
        }
    }

    private var errorTypeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(errorTypes) { type in
                    let title = scope.module == nil
                        ? type.module.map { "\($0) · \(type.name)" } ?? type.name
                        : type.name
                    errorTypeChip(title, filter: .type(type.id))
                }
                if hasUnclassifiedTypeAvailable {
                    errorTypeChip("未分类", filter: .unclassified)
                }
            }
        }
        .contentMargins(.horizontal, 1, for: .scrollContent)
        .accessibilityIdentifier("library-error-type-filter")
    }

    private func errorTypeChip(_ title: String, filter: LibraryErrorTypeFilter) -> some View {
        typeFilterChip(title, selected: selectedErrorType == filter) {
            selectedErrorType = selectedErrorType == filter ? .all : filter
            selectedTag = ""
            renderLimit = 40
        }
    }

    private func typeFilterChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppTheme.auxiliaryFont.weight(.semibold))
                .foregroundStyle(selected ? AppTheme.accent : Color.primary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(selected ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var wordCategoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(WordCategory.allCases) { category in
                    Button {
                        wordCategory = category
                        wordSentiment = ""
                        wordEntryKind = ""
                    } label: {
                        Label(category.shortTitle, systemImage: category.systemImage)
                            .font(AppTheme.auxiliaryFont.weight(.semibold))
                            .foregroundStyle(wordCategory == category ? AppTheme.accent : Color.secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 31)
                            .background(
                                wordCategory == category ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func availableTags(from records: [StoredRecord]) -> [String] {
        if kind == .notes, let context = noteContext {
            return NoteTypeRepository.types(subject: context.subject, module: context.module, records: records).map(\.name)
        }
        if kind == .stickies, let context = stickyContext {
            return StickyTagRepository.tags(subject: context.subject, module: context.module, records: records).map(\.name)
        }
        return Set(recordListCache.tagIndex(for: records, buildTags: tagValues).values.flatMap { $0 }).sorted()
    }

    private func filterRecords(matching tag: String, from records: [StoredRecord]) -> [StoredRecord] {
        guard kind == .errors, !tag.isEmpty else { return records }
        let tags = recordListCache.tagIndex(for: records, buildTags: tagValues)
        return records.filter { tags[$0.compoundID]?.contains(tag) == true }
    }

    private func filterRecords(
        matchingKnowledgePoints selected: [LibraryKnowledgePointReference],
        from records: [StoredRecord]
    ) -> [StoredRecord] {
        guard kind == .errors, !selected.isEmpty else { return records }
        let referenceIndex = knowledgePointReferenceIndex
        return records.filter { record in
            LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: referenceIndex[record.compoundID] ?? [],
                selectedReferences: selected
            )
        }
    }

    private func filterRecords(
        matchingMistakeTags selected: [LibraryKnowledgePointReference],
        from records: [StoredRecord]
    ) -> [StoredRecord] {
        guard kind == .errors, !selected.isEmpty else { return records }
        return records.filter { record in
            LibraryKnowledgePointFilterPolicy.matches(
                recordReferences: mistakeTagReferences(for: record),
                selectedReferences: selected
            )
        }
    }

    private func tagValues(for record: StoredRecord) -> [String] {
        let object = record.indexObject ?? [:]
        var values: [String] = []
        let subject = record.subject ?? (object["subject"] as? String ?? "")
        let baseKeys = ["type", "category"]
        if let baseTag = baseKeys.compactMap({ object[$0] as? String }).first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            values.append(baseTag)
        }
        if record.collection == "errors" {
            let isDifficult = (object["isDifficult"] as? Bool) ?? (object["isDifficult"] as? NSNumber)?.boolValue ?? false
            let needsReview = (object["needsReview"] as? Bool) ?? (object["needsReview"] as? NSNumber)?.boolValue ?? false
            if isDifficult { values.append("难题") }
            if needsReview { values.append("待复习") }
            if subject == "数量关系" {
                values.append(contentsOf: LibraryQuantityErrorCauseCompatibility.values(in: object))
            } else {
                values.append(contentsOf: LibraryDataAnalysisCauseLayout.values(in: object))
            }
        }
        if let points = object["knowledgePoints"] as? [String] {
            values.append(contentsOf: points)
        } else if let point = object["knowledgePoint"] as? String {
            values.append(contentsOf: point.split(whereSeparator: { "、,，".contains($0) }).map(String.init))
        }
        values.append(contentsOf: object["weaknessTags"] as? [String] ?? [])
        var seen = Set<String>()
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func selectTag(_ tag: String) {
        selectedTag = tag
        renderLimit = 40
    }

    private var noteContext: (subject: String, module: String)? {
        if isQuantityContext, quantityQuestionTypes.contains(selectedQuantityType) {
            return ("数量关系", selectedQuantityType)
        }
        guard let subject = scope.subject, scope.hasModuleContext else { return nil }
        return (subject, scope.module ?? "")
    }

    private var stickyContext: (subject: String, module: String)? {
        guard let subject = scope.subject, scope.hasModuleContext else { return nil }
        return (subject, scope.module ?? "")
    }

    private var noteTypeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                noteTypeChip(title: "全部", color: "#0066CC", selected: selectedTag.isEmpty) { selectedTag = "" }
                ForEach(availableNoteTypes) { item in
                    noteTypeChip(title: item.name, color: item.color, selected: selectedTag == item.name) { selectedTag = item.name }
                }
                Button {
                    noteTypeDraft = ""
                    noteTypeError = nil
                    noteTypeColor = NoteTypeRepository.colors[0]
                    showNewNoteType = true
                } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 29, height: 29)
                        .background(Color.primary.opacity(0.055), in: Circle())
                }.buttonStyle(.plain)
            }
        }
        .onChange(of: availableNoteTypes.map(\.name)) { _, names in
            if kind == .notes, !selectedTag.isEmpty, !names.contains(selectedTag) {
                selectedTag = ""
                renderLimit = 40
            }
        }
    }

    private var availableNoteTypes: [NoteTypeDefinition] {
        guard let context = noteContext else { return [] }
        return NoteTypeRepository.types(subject: context.subject, module: context.module, records: records)
    }

    private var stickyTagBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                noteTypeChip(title: "全部", color: "#0066CC", selected: selectedTag.isEmpty) { selectedTag = "" }
                ForEach(availableStickyTags) { item in
                    noteTypeChip(title: item.name, color: item.color, selected: selectedTag == item.name) { selectedTag = item.name }
                }
            }
        }
    }

    private var availableStickyTags: [StickyTagDefinition] {
        guard let context = stickyContext else { return [] }
        return StickyTagRepository.tags(subject: context.subject, module: context.module, records: records)
    }

    private func noteTypeChip(title: String, color: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(AppTheme.auxiliaryFont.weight(.semibold))
                .foregroundStyle(selected ? Color(homeHex: color) : .secondary)
                .padding(.horizontal, 10).frame(height: 29)
                .background(selected ? Color(homeHex: color).opacity(0.10) : Color.primary.opacity(0.045), in: Capsule())
        }.buttonStyle(.plain)
    }

    private var noteTypeDialog: some View {
        NativeEditorDialog(
            title: "新增笔记标签",
            canSave: !noteTypeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: { showNewNoteType = false },
            onSave: saveNoteType
        ) {
            TextField("标签名称", text: $noteTypeDraft).textFieldStyle(NativeTextFieldStyle())
            if let noteTypeError {
                Text(noteTypeError).font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
            }
            HStack(spacing: 12) {
                ForEach(NoteTypeRepository.colors, id: \.self) { color in
                    Button { noteTypeColor = color } label: {
                        Circle().fill(Color(homeHex: color)).frame(width: 27, height: 27)
                            .overlay(Circle().stroke(noteTypeColor == color ? Color.primary : .clear, lineWidth: 2))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func saveNoteType() {
        guard let context = noteContext else { return }
        let name = noteTypeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try NoteTypeRepository.add(name, color: noteTypeColor, scope: NoteTypeScope(subject: context.subject, module: context.module), context: modelContext)
        } catch {
            noteTypeError = error.localizedDescription
            return
        }
        selectedTag = name
        showNewNoteType = false
    }

    private var emptyTitle: String {
        if kind == .notes { return kind.emptyTitle }
        if scope.reviewSource == .pending { return "暂无待确认来源的\(kind.rawValue)" }
        return kind.emptyTitle
    }

    private var emptyDetail: String {
        if kind == .notes { return kind.emptyDetail }
        if scope.reviewSource == .pending {
            return pendingSourceCount > 0 ? "有 \(pendingSourceCount) 条记录待确认，可点上方按钮批量分类。" : "当前模块没有待确认来源的记录。"
        }
        return kind.emptyDetail
    }

    private var emptyIcon: String {
        switch kind {
        case .errors: "checklist"
        case .notes: "note.text"
        case .stickies: "note"
        case .words: "character.book.closed"
        }
    }

    private var searchPrompt: String {
        switch kind {
        case .errors: "搜索错题 / 知识点"
        case .notes: "搜索笔记标题 / 内容"
        case .stickies: "搜索便签内容"
        case .words: "搜索词语 / 释义"
        }
    }

    private func resetContextFilters() {
        searchText = ""
        selectedTag = ""
        wordSentiment = ""
        wordEntryKind = ""
        selectedQuantityType = ""
        selectedErrorType = .all
        renderLimit = 40
        if kind == .words && !scope.isLogicFill { kind = .notes }
    }

    private func sidebarWidth(in width: CGFloat) -> CGFloat {
        usesCompactSidebar(in: width) ? 96 : min(184, max(156, width * 0.22))
    }

    private func usesCompactSidebar(in width: CGFloat) -> Bool {
        width < 760
    }

    private var canCreateRecord: Bool {
        scope.reviewSource != .pending
            && !(kind == .words && !scope.isLogicFill)
    }

    private func remove(_ target: LibraryDeleteTarget) {
        try? LibraryRecordRepository.remove(kind: target.kind, id: target.recordID, records: records, context: modelContext)
    }

    private func open(_ snapshot: LibraryRecordSnapshot, visibleErrorIDs: [String]) {
        let recordID = snapshot.record.recordID
        if kind == .errors {
            guard navigationPath.isEmpty else { return }
            let entry = LibraryErrorCardEntry(visibleIDs: visibleErrorIDs, tapUptime: ProcessInfo.processInfo.systemUptime)
            navigationPath.append(.detail(kind: .errors, recordID: recordID, cardEntry: entry))
        } else if kind == .words || kind == .notes {
            navigationPath.append(.detail(kind: kind, recordID: recordID))
        } else {
            navigationPath.append(.editor(kind: kind, recordID: recordID))
        }
    }

    private func warmErrorDetail(_ snapshot: LibraryRecordSnapshot) async {
        guard snapshot.subject != "申论" else { return }
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        guard !Task.isCancelled, navigationPath.isEmpty, kind == .errors else { return }
        await errorDetailWarmCache.warm(snapshot.record)
    }

    private func importWordSamples() {
        guard kind == .words, scope.isLogicFill else { return }
        let now = Date.now
        for sample in WordSampleData.samples(for: wordCategory) {
            var object = sample
            let id = "word-native-\(UUID().uuidString.lowercased())"
            object["id"] = id
            object["category"] = wordCategory.rawValue
            object["type"] = wordCategory.rawValue
            object["subject"] = "言语理解"
            object["module"] = "逻辑填空"
            object["createdAt"] = ISO8601DateFormatter().string(from: now)
            object["updatedAt"] = ISO8601DateFormatter().string(from: now)
            guard let payload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { continue }
            modelContext.insert(StoredRecord(
                collection: "words",
                recordID: id,
                payload: payload,
                subject: "言语理解",
                module: "逻辑填空",
                createdAt: now,
                updatedAt: now
            ))
        }
        try? modelContext.save()
    }
}

private struct LibraryBulkSourceAssignmentView: View {
    @Environment(\.dismiss) private var dismiss
    let records: [StoredRecord]
    let onAssign: ([StoredRecord], LibraryReviewSource) -> Void
    @State private var selectedIDs = Set<String>()
    @State private var searchText = ""

    private var visibleRecords: [StoredRecord] {
        guard !searchText.isEmpty else { return records }
        return records.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("已选 \(selectedIDs.count) / \(records.count)").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                    Spacer()
                    Button(selectedIDs.count == records.count ? "清空" : "全选当前范围") {
                        selectedIDs = selectedIDs.count == records.count ? [] : Set(records.map(\.compoundID))
                    }.font(AppTheme.auxiliaryFont.weight(.semibold))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                List(visibleRecords, id: \.compoundID) { record in
                    Button {
                        if selectedIDs.contains(record.compoundID) { selectedIDs.remove(record.compoundID) }
                        else { selectedIDs.insert(record.compoundID) }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: selectedIDs.contains(record.compoundID) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIDs.contains(record.compoundID) ? AppTheme.accent : .secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(record.title).font(AppTheme.inputFont).foregroundStyle(.primary).lineLimit(2)
                                Text("\(record.collection == "errors" ? "错题" : (record.collection == "notes" ? "笔记" : "便签")) · \([record.subject, record.moduleDisplayTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / "))")
                                    .font(AppTheme.auxiliaryFont).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }.buttonStyle(.plain)
                }
                HStack(spacing: 10) {
                    Button("设为真题") { submit(.real) }.buttonStyle(NativeSecondaryButtonStyle()).disabled(selectedIDs.isEmpty)
                    Button("设为模拟题") { submit(.mock) }.buttonStyle(NativePrimaryButtonStyle()).disabled(selectedIDs.isEmpty)
                }
                .padding(14)
            }
            .navigationTitle("确认待分类来源")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索题目或笔记")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func submit(_ source: LibraryReviewSource) {
        onAssign(records.filter { selectedIDs.contains($0.compoundID) }, source)
        dismiss()
    }
}

private struct LibraryDeleteTarget: Identifiable {
    let kind: LibraryContentKind
    let recordID: String
    var id: String { "\(kind.rawValue):\(recordID)" }
}
