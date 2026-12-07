import SwiftData
import SwiftUI

private struct HomeTodoEditorDraft {
    var title = ""
    var note = ""
    var type = "yanyu"
    var scheduleDate = Date.now
    var repeatsDaily = false
}

private struct HomeDailyTodoEditorDraft {
    var title = ""
    var ruleNote = ""
    var todayNote = ""
    var type = "yanyu"
    var startDate = Date.now
}

struct HomeView: View {
    private struct ErrorStatsRefreshKey: Equatable {
        let weekStart: Date
        let restoreGeneration: Int
    }

    private enum DailyDeleteTarget: Identifiable {
        case rule(HomeDailyTodoRule)

        var id: String {
            switch self {
            case let .rule(rule): "rule|\(rule.id)"
            }
        }
    }

    private struct DailyTodoNoteTarget: Equatable {
        let instanceID: String
        let ruleID: String
        let dailyDate: Date
    }

    private enum Editor: Equatable {
        case countdown(String?)
        case todo(String?)
        case dailyRules
        case dailyRule(String?)
        case sticky(String?)
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.rootTabSelection) private var rootTabSelection
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<StoredRecord> { record in
        record.collection == "todos"
            || record.collection == "daily_todo_rules"
            || record.collection == "stickies"
            || record.collection == "keyvalue"
    }) private var records: [StoredRecord]
    @Query(filter: #Predicate<StoredRecord> { record in
        record.collection == "words" || record.collection == "word_review_plans"
    }) private var wordReviewRecords: [StoredRecord]

    @State private var editor: Editor?
    @State private var inlineStickyID: String?
    @State private var inlineStickyText = ""
    @State private var showToast = false
    @State private var countdownNameDraft = ""
    @State private var countdownDateDraft = Date.now
    @State private var showCountdownDeleteConfirmation = false
    @State private var todoEditorInitialDraft = HomeTodoEditorDraft()
    @State private var dailyTodoEditorInitialDraft = HomeDailyTodoEditorDraft()
    @State private var todoEditorPresentationID = UUID()
    @State private var dailyTodoEditorPresentationID = UUID()
    @State private var stickyContentDraft = ""
    @State private var stickyTagDraft = ""
    @State private var stickyColorDraft = "#FFFFFF"
    @State private var stickyPinnedDraft = false
    @State private var stickyFormatSelection = ""
    @State private var errorStats: HomeErrorStats?
    @State private var saveErrorMessage: String?
    @State private var dailyDeleteTarget: DailyDeleteTarget?
    @State private var dailyTodoNoteTarget: DailyTodoNoteTarget?
    @State private var dailyRuleSortMode: EditMode = .inactive
    @State private var showsCompletedTodos = false
    @State private var homeDay = Calendar.current.startOfDay(for: .now)
    @State private var backupRestoreGeneration = 0
    @State private var wordReviewBadge: WordReviewHomeBadgeSnapshot?
    @AppStorage("native.home.todoTimersRemoved.11.17.3") private var didStopLegacyTodoTimers = false

    private var todos: [HomeTodo] { HomeRecordRepository.todos(from: records) }
    private var stickies: [HomeSticky] { HomeRecordRepository.stickies(from: records) }
    private var countdowns: [HomeCountdown] { HomeRecordRepository.countdowns(from: records) }
    private var wordReviewBadgeKey: WordReviewHomeBadgeKey {
        var hasher = Hasher()
        for record in wordReviewRecords {
            hasher.combine(record.compoundID)
            hasher.combine(record.createdAt)
            hasher.combine(record.updatedAt)
            // Hash the compact index data so same-length imports or edits
            // invalidate the badge even when their timestamps are unchanged.
            hasher.combine(record.indexPayload ?? record.payload)
        }
        return WordReviewHomeBadgeKey(
            revision: hasher.finalize(),
            reviewDay: homeDay,
            restoreGeneration: backupRestoreGeneration
        )
    }

    private var currentWordReviewBadgeCount: Int? {
        guard let wordReviewBadge, wordReviewBadge.key == wordReviewBadgeKey else { return nil }
        return wordReviewBadge.dueCount
    }

    var body: some View {
        let visibleTodos = todayTodos
        let eligibleTodos = visibleTodos.filter { !$0.isSkipped }
        let completedCount = eligibleTodos.filter(\.isCompleted).count
        let pendingCount = eligibleTodos.count - completedCount
        let progress = eligibleTodos.isEmpty
            ? 0
            : Double(completedCount) / Double(eligibleTodos.count)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                hero(pendingCount: pendingCount, completedCount: completedCount, completionProgress: progress)
                featureGrid
                todoSection(todos: visibleTodos, pendingCount: pendingCount, completionProgress: progress)
                stickySection
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 42)
        }
        .background(Color.white)
        .stableRootNavigationBar()
        .onAppear { NativePerformanceLog.event("home onAppear") }
        .task { stopLegacyTodoTimersIfNeeded() }
        .task(id: errorStatsRefreshKey) {
            if let key = errorStatsRefreshKey { await refreshErrorStats(for: key) }
        }
        .task(id: scenePhase) { await maintainDailyTodoInstancesWhileActive() }
        .task(id: wordReviewBadgeKey) { await prepareWordReviewBadge(for: wordReviewBadgeKey) }
        .onReceive(NotificationCenter.default.publisher(for: .legacyBackupRestoreDidComplete)) { _ in
            errorStats = nil
            backupRestoreGeneration &+= 1
        }
        .navigationDestination(for: AppRoute.self) { route in
            HomeShortcutView(route: route)
                .secondaryPageTabBarHidden()
        }
        .overlay { editorOverlay }
        .overlay(alignment: .top) {
            if showToast {
                NativeToast(message: "已保存")
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("好", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "操作未完成，输入内容仍保留。")
        }
        .confirmationDialog("删除整组待办", isPresented: Binding(
            get: { dailyDeleteTarget != nil },
            set: { if !$0 { dailyDeleteTarget = nil } }
        ), titleVisibility: .visible) {
            if case let .some(.rule(rule)) = dailyDeleteTarget {
                Button("删除整组待办", role: .destructive) {
                    _ = deleteDailyRule(rule.id)
                    dailyDeleteTarget = nil
                }
            }
            Button("取消", role: .cancel) { dailyDeleteTarget = nil }
        } message: {
            Text("将停止今后生成，并删除此规则下可明确关联的所有记录，包括历史和已完成项。同名但未关联的待办会保留。")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("首页")
                .font(AppTheme.pageTitleFont)
                .accessibilityIdentifier("home-page-title")
            Text("\(greeting) · \(HomeRecordRepository.chineseDate(.now))")
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
        }
    }

    private func hero(pendingCount: Int, completedCount: Int, completionProgress: Double) -> some View {
        HStack(spacing: 0) {
            heroProgress(pendingCount: pendingCount, completedCount: completedCount, completionProgress: completionProgress)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 0.7)
                .padding(.vertical, 2)
            countdownPanel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(20)
        .frame(minHeight: heroMinimumHeight)
        .background(
            LinearGradient(
                colors: [Color(red: 0.88, green: 0.93, blue: 1.0), Color(red: 0.95, green: 0.975, blue: 1.0)],
                startPoint: .leading,
                endPoint: .trailing
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.15), lineWidth: 0.8)
        }
    }

    private func heroProgress(pendingCount: Int, completedCount: Int, completionProgress: Double) -> some View {
        let stats = errorStats ?? HomeErrorStatsRepository.cached(from: records)
        let unmasteredCount = stats.map { String($0.unmastered) } ?? "—"
        let weekNewCount = errorStats.flatMap { stats in
            stats.weekStart == errorStatsWeekStart ? String(stats.weekNew) : nil
        } ?? "—"
        return VStack(alignment: .leading, spacing: 9) {
            Text("今日待办").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(pendingCount)")
                    .font(.system(size: 46, weight: .semibold, design: .rounded))
                Text("项待完成").font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(pendingCount) 项待完成")
            ProgressView(value: completionProgress)
                .tint(AppTheme.accent)
                .scaleEffect(x: 1, y: 1.35)
                .accessibilityLabel("今日待办进度")
                .accessibilityValue("已完成 \(completedCount) 项，共 \(pendingCount + completedCount) 项")
            Text("还有 \(unmasteredCount) 道错题待掌握 · 本周新增 \(weekNewCount) 道")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 20)
    }

    private var countdownPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("倒数日").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { beginCountdown(nil) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 18, weight: .semibold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新增倒数日")
            }

            if countdowns.isEmpty {
                Text("暂无倒数日").font(AppTheme.bodyFont).foregroundStyle(.secondary)
            } else {
                ForEach(countdowns.prefix(4)) { countdown in
                    Button { beginCountdown(countdown) } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(countdown.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Text(countdownDateText(countdown)).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Text(countdownRemainingText(countdown))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.accent)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 42)
                        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var featureGrid: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { featureLinks }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                featureLinks
            }
        }
    }

    private var featureLinks: some View {
        ForEach(HomeFeature.all) { feature in
            NavigationLink(value: feature.route) {
                VStack(spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: feature.systemImage)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(feature.color)
                            .frame(width: 56, height: 56)
                        if feature.id == "word-review",
                           let count = currentWordReviewBadgeCount,
                           count > 0 {
                            Text("\(count)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Color.red, in: Capsule())
                                .overlay(Capsule().stroke(Color.white, lineWidth: 1.2))
                                .offset(x: 5, y: -5)
                                .accessibilityHidden(true)
                        }
                    }
                    .background(feature.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                    Text(feature.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                .frame(minWidth: 56, maxWidth: .infinity, minHeight: 84)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(NativePressButtonStyle())
            .accessibilityIdentifier("home-shortcut-\(feature.id)")
            .accessibilityLabel(feature.id == "word-review"
                ? (currentWordReviewBadgeCount.map { "词语复习，待复习 \($0) 项" } ?? "词语复习")
                : feature.title)
        }
    }

    private func todoSection(todos visibleTodos: [HomeTodo], pendingCount: Int, completionProgress: Double) -> some View {
        let unfinishedTodos = visibleTodos.filter { !$0.isCompleted }
        let completedTodos = visibleTodos.filter(\.isCompleted)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("今日待办", systemImage: "checkmark.square")
                    .font(AppTheme.sectionTitleFont)
                    .foregroundStyle(.primary)
                Text("\(pendingCount)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AppTheme.accent.opacity(0.10), in: Capsule())
                Spacer()
                Button { editor = .dailyRules } label: {
                    Image(systemName: "repeat.circle")
                        .font(.system(size: 19, weight: .semibold))
                }
                .accessibilityLabel("管理每日待办")
                Button { beginTodo(nil) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 19, weight: .semibold))
                }
                .accessibilityLabel("新增待办")
            }

            ProgressView(value: completionProgress)
                .tint(AppTheme.accent)
                .scaleEffect(x: 1, y: 1.18)

            if visibleTodos.isEmpty {
                NativeStatusCard(
                    title: "还没有待办事项",
                    detail: "点击右上角新增，开启今日计划",
                    systemImage: "checkmark.square",
                    color: AppTheme.accent,
                    minimumHeight: 176
                )
            } else {
                VStack(spacing: 0) {
                    if !unfinishedTodos.isEmpty {
                        todoCollection(items: unfinishedTodos)
                    }
                    if !completedTodos.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { showsCompletedTodos.toggle() }
                        } label: {
                            HStack(spacing: 8) {
                                Text("已完成（\(completedTodos.count)）")
                                Spacer()
                                Image(systemName: showsCompletedTodos ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14)
                        if showsCompletedTodos {
                            todoCollection(items: completedTodos)
                        }
                    }
                }
                .padding(.vertical, 2)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.06), lineWidth: 0.6) }
            }
        }
    }

    private func todoCollection(items: [HomeTodo]) -> some View {
        HomeTodoCollection(
            items: items,
            onToggleCompleted: toggleCompleted,
            onEdit: beginTodo,
            onDelete: deleteTodo,
            onSkipToday: { setDailyTodoSkipped($0, skipped: !$0.isSkipped) },
            onDeleteToday: deleteDailyTodoForToday
        )
        .padding(.horizontal, 14)
    }

    private var stickySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("便签", systemImage: "note.text")
                    .font(AppTheme.sectionTitleFont)
                    .foregroundStyle(.primary)
                Text("\(stickies.count)").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                Spacer()
                Button { beginSticky(nil) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 19, weight: .semibold))
                }
                .accessibilityLabel("新增便签")
            }

            if stickies.isEmpty {
                NativeStatusCard(
                    title: "还没有便签",
                    detail: "点击右上角新增，写下第一条便签",
                    systemImage: "note.text",
                    color: AppTheme.accent,
                    minimumHeight: 176
                )
            } else {
                HStack(alignment: .top, spacing: 10) {
                    stickyColumn(even: true)
                    stickyColumn(even: false)
                }
            }
        }
    }

    private var heroMinimumHeight: CGFloat {
        switch countdowns.count {
        case 0: 150
        case 1: 166
        case 2: 198
        default: 228
        }
    }

    private func stickyColumn(even: Bool) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(stickies.enumerated()).filter { $0.offset.isMultiple(of: 2) == even }, id: \.element.id) { _, sticky in
                HomeStickyCard(
                    sticky: sticky,
                    isInlineEditing: inlineStickyID == sticky.id,
                    inlineText: $inlineStickyText,
                    onBeginInlineEdit: {
                        inlineStickyID = sticky.id
                        inlineStickyText = sticky.content
                    },
                    onFinishInlineEdit: { finishInlineSticky(sticky) },
                    onOpenEditor: { beginSticky(sticky) },
                    onDelete: { deleteSticky(sticky.id) }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var editorOverlay: some View {
        switch editor {
        case .countdown(let id): countdownEditor(id: id)
        case .todo(let id):
            HomeTodoEditorForm(
                id: id,
                initialDraft: todoEditorInitialDraft,
                onClose: closeEditor,
                onSave: { saveTodo(draft: $0) }
            )
            .id("todo-editor-\(id ?? "new")-\(todoEditorPresentationID.uuidString)")
        case .dailyRules: dailyRulesManager
        case .dailyRule(let id):
            HomeDailyTodoEditorForm(
                id: id,
                initialDraft: dailyTodoEditorInitialDraft,
                showsTodayNote: dailyTodoNoteTarget != nil,
                onClose: closeEditor,
                onSave: { saveDailyRule(draft: $0) }
            )
            .id("daily-rule-editor-\(id ?? "new")-\(dailyTodoNoteTarget?.instanceID ?? "")-\(dailyTodoEditorPresentationID.uuidString)")
        case .sticky(let id): stickyEditor(id: id)
        case nil: EmptyView()
        }
    }

    private func countdownEditor(id: String?) -> some View {
        NativeEditorDialog(
            title: id == nil ? "新增倒数日" : "编辑倒数日",
            canSave: !countdownNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: closeEditor,
            onSave: saveCountdown,
            deleteAction: id == nil ? nil : ("删除倒数日", { showCountdownDeleteConfirmation = true })
        ) {
            VStack(alignment: .leading, spacing: 12) {
                NativeFieldLabel(title: "名称")
                TextField("请输入倒数日名称", text: $countdownNameDraft).textFieldStyle(NativeTextFieldStyle())
                DatePicker("目标日期", selection: $countdownDateDraft, displayedComponents: .date)
                    .font(AppTheme.inputFont)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
        }
        .alert("删除倒数日？", isPresented: $showCountdownDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            if let id {
                Button("删除", role: .destructive) { deleteCountdown(id) }
            }
        } message: {
            if let name = countdowns.first(where: { $0.id == id })?.name {
                Text("确定删除「\(name)」？")
            }
        }
    }

    private var dailyRulesManager: some View {
        GeometryReader { geometry in
            let dialogWidth = min(440, max(0, geometry.size.width - 48))
            let dialogHeight = min(620, max(320, geometry.size.height - 48))
            let listHeight = max(160, dialogHeight - 154)

            ZStack {
                Color.black.opacity(0.28).ignoresSafeArea().onTapGesture(perform: closeEditor)
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("每日待办").font(AppTheme.sectionTitleFont)
                        Spacer()
                        Button("完成", action: closeEditor).font(.system(size: 14, weight: .medium))
                    }

                    HStack(spacing: 8) {
                        Button { beginDailyRule(nil) } label: {
                            Label("新增每日待办", systemImage: "plus.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button(dailyRuleSortMode.isEditing ? "完成排序" : "管理次序") {
                            dailyRuleSortMode = dailyRuleSortMode.isEditing ? .inactive : .active
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .disabled(dailyRules.count < 2 && !dailyRuleSortMode.isEditing)
                    }

                    if dailyRules.isEmpty {
                        NativeStatusCard(
                            title: "还没有每日待办",
                            detail: "创建后会从开始日期起每天自动加入今日待办",
                            systemImage: "repeat",
                            color: AppTheme.accent,
                            minimumHeight: 150
                        )
                    } else {
                        dailyRuleList
                            .frame(height: listHeight)
                    }
                }
                .padding(20)
                .frame(width: dialogWidth, height: dialogHeight)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .transition(.opacity)
    }

    private var dailyRuleList: some View {
        let rules = dailyRules
        return List {
            ForEach(rules) { rule in
                HomeDailyTodoRuleRow(
                    rule: rule,
                    onEdit: { beginDailyRule(rule) },
                    onTogglePause: { setDailyRulePaused(rule, paused: !rule.isPaused) },
                    onDelete: { dailyDeleteTarget = .rule(rule) },
                    isReordering: dailyRuleSortMode.isEditing
                )
                .listRowInsets(EdgeInsets(top: 16, leading: 12, bottom: 16, trailing: 12))
                .listRowSeparator(.hidden)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 13)
                        .fill(Color.primary.opacity(0.035))
                        .padding(.vertical, 4)
                )
            }
            .onMove(perform: dailyRuleSortMode.isEditing ? { source, destination in
                let displayedIDs = rules.map(\.id)
                guard displayedIDs == dailyRules.map(\.id) else {
                    saveErrorMessage = "每日待办列表已更新，请重新拖动排序。"
                    return
                }
                var reordered = displayedIDs
                reordered.move(fromOffsets: source, toOffset: destination)
                saveDailyRuleOrder(reordered)
            } : nil)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, 0, for: .scrollContent)
        .environment(\.editMode, $dailyRuleSortMode)
    }

    private func stickyEditor(id: String?) -> some View {
        NativeEditorDialog(
            title: id == nil ? "新增便签" : "编辑便签",
            canSave: !stickyContentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: closeEditor,
            onSave: saveSticky,
            preferredSize: CGSize(width: 560, height: 500),
            spacing: 12
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    NativeRichTextEditor(html: $stickyContentDraft, minHeight: 200, mode: .compact, documentStyle: true)
                        .padding(12)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
                        }
                        .accessibilityIdentifier("home-sticky-editor-body")

                    Menu {
                        Button("无标签") { stickyTagDraft = "" }
                        ForEach(homeStickyTags) { item in Button(item.name) { stickyTagDraft = item.name } }
                    } label: {
                        NativePropertyRow(title: "便签标签", value: stickyTagDraft.isEmpty ? "无标签" : stickyTagDraft, systemImage: "tag") {}
                            .allowsHitTesting(false)
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            stickyColors
                            Spacer(minLength: 0)
                            stickyPinnedToggle
                        }
                        VStack(alignment: .trailing, spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) { stickyColors }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            stickyPinnedToggle
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
        }
    }

    private var stickyColors: some View {
        HStack(spacing: 10) {
            ForEach(HomeRecordRepository.stickyColors, id: \.self) { hex in
                let selected = stickyColorDraft == hex
                Button { stickyColorDraft = hex } label: {
                    Circle()
                        .fill(Color(homeHex: hex))
                        .frame(width: 26, height: 26)
                        .overlay {
                            Circle().strokeBorder(selected ? AppTheme.accent : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 0.7)
                        }
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var stickyPinnedToggle: some View {
        Toggle("置顶", isOn: $stickyPinnedDraft)
            .font(.system(size: 12, weight: .medium))
            .fixedSize()
    }

    private var todayTodos: [HomeTodo] {
        let currentDayTodos = todos.filter { todo in
            if todo.dailyRuleID != nil {
                guard let dailyDate = todo.dailyDate, Calendar.current.isDateInToday(dailyDate) else { return false }
                return true
            }
            if !todo.isCompleted { return true }
            guard let completedAt = todo.completedAt else {
                return Calendar.current.isDateInToday(todo.scheduledAt)
            }
            return Calendar.current.isDateInToday(completedAt)
        }
        return HomeDailyTodoPolicy.reorderingRecurringTodoSlots(
            currentDayTodos,
            ruleOrder: dailyRules.map(\.id),
            isCompleted: { $0.isCompleted },
            ruleID: { $0.dailyRuleID }
        )
    }

    private var dailyRules: [HomeDailyTodoRule] { HomeRecordRepository.dailyRules(from: records) }

    private var homeStickyTags: [StickyTagDefinition] {
        StickyTagRepository.tags(subject: "", module: "", records: records)
    }

    private var errorStatsWeekStart: Date {
        HomeErrorStatsRepository.startOfWeek(for: homeDay)
    }

    private var errorStatsRefreshKey: ErrorStatsRefreshKey? {
        guard rootTabSelection.wrappedValue == .home, scenePhase == .active else { return nil }
        return ErrorStatsRefreshKey(weekStart: errorStatsWeekStart, restoreGeneration: backupRestoreGeneration)
    }

    @MainActor
    private func refreshErrorStats(for key: ErrorStatsRefreshKey) async {
        guard !Task.isCancelled, key == errorStatsRefreshKey else { return }
        errorStats = nil
        let started = ProcessInfo.processInfo.systemUptime
        let stats = try? await HomeErrorStatsRepository.rebuild(in: modelContext.container)
        guard !Task.isCancelled, key == errorStatsRefreshKey else { return }
        errorStats = stats
        NativePerformanceLog.mark("home stats background rebuild", since: started)
    }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 0..<11: "早上好"
        case 11..<14: "中午好"
        case 14..<19: "下午好"
        default: "晚上好"
        }
    }

    private func beginCountdown(_ countdown: HomeCountdown?) {
        countdownNameDraft = countdown?.name ?? ""
        countdownDateDraft = countdown?.date ?? Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now
        withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .countdown(countdown?.id) }
    }

    private func beginTodo(_ todo: HomeTodo?) {
        if let todo, let dailyRuleID = todo.dailyRuleID,
           let rule = dailyRules.first(where: { $0.id == dailyRuleID }) {
            beginDailyRule(rule, instance: todo)
            return
        }
        dailyTodoNoteTarget = nil
        todoEditorInitialDraft = HomeTodoEditorDraft(
            title: todo?.title ?? "",
            note: todo?.note ?? "",
            type: todo?.type ?? "yanyu",
            scheduleDate: todo?.scheduledAt ?? .now,
            repeatsDaily: false
        )
        todoEditorPresentationID = UUID()
        withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .todo(todo?.id) }
    }

    private func beginDailyRule(_ rule: HomeDailyTodoRule?, instance: HomeTodo? = nil) {
        dailyTodoNoteTarget = instance.flatMap { todo in
            guard let date = todo.dailyDate, let dailyRuleID = todo.dailyRuleID else { return nil }
            return DailyTodoNoteTarget(instanceID: todo.id, ruleID: dailyRuleID, dailyDate: date)
        }
        dailyTodoEditorInitialDraft = HomeDailyTodoEditorDraft(
            title: rule?.title ?? "",
            ruleNote: rule?.note ?? "",
            todayNote: instance?.note ?? "",
            type: rule?.type ?? "yanyu",
            startDate: rule?.startDate ?? .now
        )
        dailyTodoEditorPresentationID = UUID()
        withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .dailyRule(rule?.id) }
    }

    private func beginSticky(_ sticky: HomeSticky?) {
        inlineStickyID = nil
        stickyContentDraft = sticky?.content ?? ""
        stickyTagDraft = sticky?.tag ?? ""
        stickyColorDraft = sticky?.colorHex ?? "#FFFFFF"
        stickyPinnedDraft = sticky?.isPinned ?? false
        stickyFormatSelection = ""
        withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .sticky(sticky?.id) }
    }

    private func closeEditor() {
        showCountdownDeleteConfirmation = false
        dailyTodoNoteTarget = nil
        dailyRuleSortMode = .inactive
        withAnimation(.easeOut(duration: 0.16)) { editor = nil }
    }

    private func saveCountdown() {
        guard case .countdown(let id) = editor else { return }
        let name = countdownNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var values = countdowns
        if let id, let index = values.firstIndex(where: { $0.id == id }) {
            values[index].name = name
            values[index].date = countdownDateDraft
        } else {
            values.append(HomeRecordRepository.makeCountdown(name: name, date: countdownDateDraft))
        }
        do { try HomeRecordRepository.save(countdowns: values, records: records, context: modelContext); completeSave() }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func saveTodo(draft: HomeTodoEditorDraft) {
        guard case .todo(let id) = editor else { return }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if draft.repeatsDaily {
            var rule = HomeRecordRepository.makeDailyRule(title: title, type: draft.type, startAndTime: draft.scheduleDate)
            rule.scheduledTime = Calendar.current.startOfDay(for: draft.scheduleDate)
            rule.note = draft.note
            do {
                try HomeRecordRepository.saveDailyRuleAndReconcileToday(rule: rule, context: modelContext)
                completeSave()
            } catch { saveErrorMessage = error.localizedDescription }
            return
        }
        let existing = id.flatMap { key in todos.first(where: { $0.id == key }) }
        var value = existing
            ?? HomeRecordRepository.makeTodo(title: title, note: "", type: draft.type, scheduledAt: draft.scheduleDate)
        value.title = title
        value.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        value.type = draft.type
        value.scheduledAt = HomeRecordRepository.dateOnly(draft.scheduleDate, preservingTimeFrom: existing?.scheduledAt)
        do { try HomeRecordRepository.save(todo: value, records: records, context: modelContext); completeSave() }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func saveDailyRule(draft: HomeDailyTodoEditorDraft) {
        guard case .dailyRule(let id) = editor else { return }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let prior = id.flatMap { key in dailyRules.first(where: { $0.id == key }) }
        var rule = HomeRecordRepository.makeDailyRule(title: title, type: draft.type, startAndTime: draft.startDate, id: id)
        rule.note = draft.ruleNote
        if let prior {
            rule.scheduledTime = prior.scheduledTime
            rule.createdAt = prior.createdAt
            rule.isPaused = prior.isPaused
            rule.sortOrder = prior.sortOrder
        } else {
            rule.scheduledTime = Calendar.current.startOfDay(for: draft.startDate)
        }
        do {
            let noteEdit = dailyTodoNoteTarget.map {
                HomeDailyTodoInstanceNoteEdit(
                    instanceID: $0.instanceID,
                    ruleID: $0.ruleID,
                    dailyDate: $0.dailyDate,
                    note: draft.todayNote
                )
            }
            try HomeRecordRepository.saveDailyRuleAndReconcileToday(
                rule: rule, instanceNoteEdit: noteEdit, context: modelContext
            )
            if dailyTodoNoteTarget != nil {
                completeSave()
            } else {
                withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .dailyRules }
                showSaveToast()
            }
        } catch { saveErrorMessage = error.localizedDescription }
    }

    private func saveSticky() {
        guard case .sticky(let id) = editor else { return }
        let content = stickyContentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        var value = id.flatMap { key in stickies.first(where: { $0.id == key }) }
            ?? HomeRecordRepository.makeSticky(content: content, tag: "", colorHex: stickyColorDraft, isPinned: stickyPinnedDraft)
        value.content = content
        value.tag = stickyTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        value.colorHex = stickyColorDraft
        value.isPinned = stickyPinnedDraft
        do { try HomeRecordRepository.save(sticky: value, records: records, context: modelContext); completeSave() }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func completeSave() {
        closeEditor()
        showSaveToast()
    }

    private func showSaveToast() {
        withAnimation(.spring(duration: 0.28, bounce: 0.12)) { showToast = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1_200))
            withAnimation(.easeOut(duration: 0.2)) { showToast = false }
        }
    }

    private func deleteCountdown(_ id: String) {
        guard editor == .countdown(id) else { return }
        do {
            guard try HomeRecordRepository.deleteCountdown(id: id, records: records, context: modelContext) else {
                saveErrorMessage = "这条倒数日已变更，请关闭后重新打开。"
                return
            }
            closeEditor()
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func deleteTodo(_ todo: HomeTodo) -> Bool {
        do {
            try HomeRecordRepository.deleteTodo(todo, context: modelContext)
            return true
        } catch {
            saveErrorMessage = error.localizedDescription
            return false
        }
    }

    private func deleteDailyTodoForToday(_ todo: HomeTodo) -> Bool {
        do {
            try HomeRecordRepository.deleteDailyTodoForToday(todo, context: modelContext)
            return true
        } catch {
            saveErrorMessage = error.localizedDescription
            return false
        }
    }

    private func setDailyTodoSkipped(_ todo: HomeTodo, skipped: Bool) -> Bool {
        guard todo.dailyRuleID != nil else { return false }
        var value = todo
        value.isSkipped = skipped
        if skipped { pauseTimer(&value) }
        do {
            try HomeRecordRepository.save(todo: value, records: records, context: modelContext)
            return true
        } catch {
            saveErrorMessage = error.localizedDescription
            return false
        }
    }

    private func setDailyRulePaused(_ rule: HomeDailyTodoRule, paused: Bool) {
        var value = rule
        value.isPaused = paused
        do {
            try HomeRecordRepository.save(rule: value, records: records, context: modelContext)
            try HomeRecordRepository.ensureDailyTodoInstances(context: modelContext)
        } catch { saveErrorMessage = error.localizedDescription }
    }

    private func deleteDailyRule(_ id: String) -> Bool {
        do {
            try HomeRecordRepository.deleteDailyRule(id: id, context: modelContext)
            if editor == .dailyRules {
                withAnimation(.spring(duration: 0.25, bounce: 0.08)) { editor = .dailyRules }
            }
            return true
        } catch {
            saveErrorMessage = error.localizedDescription
            return false
        }
    }

    private func stopLegacyTodoTimersIfNeeded() {
        guard !didStopLegacyTodoTimers else { return }
        do {
            _ = try HomeRecordRepository.stopRunningTodoTimers(context: modelContext)
            didStopLegacyTodoTimers = true
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func maintainDailyTodoInstancesWhileActive() async {
        guard scenePhase == .active else { return }
        refreshHomeDay()
        refreshDailyTodoInstances()
        while !Task.isCancelled {
            var calendar = Calendar.current
            calendar.timeZone = .current
            let now = Date.now
            let nextMidnight = calendar.nextDate(
                after: now,
                matching: DateComponents(hour: 0, minute: 0, second: 0),
                matchingPolicy: .nextTime
            ) ?? (calendar.startOfDay(for: now).addingTimeInterval(86_400))
            let delay = max(1, nextMidnight.timeIntervalSince(now) + 1)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, scenePhase == .active else { return }
            refreshHomeDay()
            refreshDailyTodoInstances()
        }
    }

    private func refreshHomeDay() {
        let today = Calendar.current.startOfDay(for: .now)
        guard homeDay != today else { return }
        homeDay = today
    }

    private func prepareWordReviewBadge(for key: WordReviewHomeBadgeKey) async {
        let inputs = wordReviewRecords.map { record in
            WordReviewHomeBadgeInput(
                collection: record.collection,
                recordID: record.recordID,
                // Legacy records may predate indexPayload; decode their raw
                // payload only inside the detached badge calculation below.
                metadata: record.indexPayload ?? record.payload,
                createdAt: record.createdAt
            )
        }
        let now = Date.now
        let calendar = Calendar.current
        let snapshot = await Task.detached(priority: .utility) {
            WordReviewHomeBadgeBuilder.build(key: key, inputs: inputs, now: now, calendar: calendar)
        }.value
        guard !Task.isCancelled, key == wordReviewBadgeKey else { return }
        wordReviewBadge = snapshot
    }

    private func refreshDailyTodoInstances() {
        do { try HomeRecordRepository.ensureDailyTodoInstances(context: modelContext) }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func deleteSticky(_ id: String) {
        if inlineStickyID == id { inlineStickyID = nil }
        do { try HomeRecordRepository.remove(collection: "stickies", id: id, records: records, context: modelContext) }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func toggleCompleted(_ todo: HomeTodo) {
        guard !todo.isSkipped else { return }
        var value = todo
        value.isCompleted.toggle()
        value.completedAt = value.isCompleted ? .now : nil
        if value.isCompleted { pauseTimer(&value) }
        do { try HomeRecordRepository.save(todo: value, records: records, context: modelContext) }
        catch { saveErrorMessage = error.localizedDescription }
    }

    private func saveDailyRuleOrder(_ ids: [String]) {
        do {
            try HomeRecordRepository.reorderDailyRules(ids, context: modelContext)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func pauseTimer(_ todo: inout HomeTodo) {
        guard let startedAt = todo.timerStartedAt else { return }
        let now = Date.now
        let end = todo.dailyDate.flatMap { dailyDate in
            HomeDailyTodoPolicy.elapsedThroughDailyMidnight(from: startedAt, dailyDate: dailyDate, now: now)
                .map { startedAt.addingTimeInterval($0) }
        } ?? now
        let milliseconds = max(0, end.timeIntervalSince(startedAt) * 1_000)
        todo.elapsedMilliseconds += milliseconds
        let day = todo.dailyDate.map(HomeRecordRepository.dayKey) ?? HomeRecordRepository.dayKey(startedAt)
        todo.dailyTimes[day, default: 0] += milliseconds
        todo.timerStartedAt = nil
    }

    private func finishInlineSticky(_ sticky: HomeSticky) {
        var value = sticky
        value.content = inlineStickyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.content.isEmpty { value.content = sticky.content }
        do {
            try HomeRecordRepository.save(sticky: value, records: records, context: modelContext)
            inlineStickyID = nil
        } catch { saveErrorMessage = error.localizedDescription }
    }

    private enum StickyFormat { case bold, outdent, indent, bullet, number }
    private func applyStickyFormat(_ format: StickyFormat) {
        switch format {
        case .bold:
            guard !stickyContentDraft.isEmpty else { return }
            stickyContentDraft = "**\(stickyContentDraft)**"
        case .indent:
            stickyContentDraft = stickyContentDraft.split(separator: "\n", omittingEmptySubsequences: false).map { "  " + String($0) }.joined(separator: "\n")
        case .outdent:
            stickyContentDraft = stickyContentDraft.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                var value = String(line)
                if value.hasPrefix("  ") { value.removeFirst(2) }
                return value
            }.joined(separator: "\n")
        case .bullet:
            stickyContentDraft = stickyContentDraft.split(separator: "\n", omittingEmptySubsequences: false).map { "• " + String($0) }.joined(separator: "\n")
        case .number:
            stickyContentDraft = stickyContentDraft.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        }
    }

    private func stickyFormatButton(_ id: String, image: String, action: @escaping () -> Void) -> some View {
        Button {
            stickyFormatSelection = id
            action()
        } label: {
            Image(systemName: image)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(stickyFormatSelection == id ? AppTheme.accent : .primary)
                .frame(width: 36, height: 32)
                .background(stickyFormatSelection == id ? AppTheme.accent.opacity(0.11) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private func countdownDateText(_ countdown: HomeCountdown) -> String {
        let remaining = HomeRecordRepository.daysRemaining(until: countdown.date)
        if remaining == 0 { return "今天" }
        if remaining == 1 { return "明天" }
        return HomeRecordRepository.chineseDate(countdown.date, includeYear: false)
    }

    private func countdownRemainingText(_ countdown: HomeCountdown) -> String {
        let remaining = HomeRecordRepository.daysRemaining(until: countdown.date)
        if remaining == 0 { return "今天" }
        if remaining < 0 { return "已过" }
        return "\(remaining) 天"
    }
}

private struct HomeTodoEditorForm: View {
    let id: String?
    let onClose: () -> Void
    let onSave: (HomeTodoEditorDraft) -> Void
    @State private var draft: HomeTodoEditorDraft

    init(
        id: String?,
        initialDraft: HomeTodoEditorDraft,
        onClose: @escaping () -> Void,
        onSave: @escaping (HomeTodoEditorDraft) -> Void
    ) {
        self.id = id
        self.onClose = onClose
        self.onSave = onSave
        _draft = State(initialValue: initialDraft)
    }

    var body: some View {
        NativeEditorDialog(
            title: id == nil ? "新增待办" : "编辑待办",
            canSave: !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: onClose,
            onSave: { onSave(draft) }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    NativeFieldLabel(title: "待办内容")
                    TextField("准备完成什么？", text: $draft.title)
                        .textFieldStyle(NativeTextFieldStyle())
                    if id == nil {
                        Toggle("每天重复", isOn: $draft.repeatsDaily)
                            .font(AppTheme.inputFont)
                            .tint(AppTheme.accent)
                    }
                    HomeTodoNoteField(title: draft.repeatsDaily ? "循环备注" : "备注", text: $draft.note)
                    DatePicker(
                        draft.repeatsDaily ? "开始日期" : "计划日期",
                        selection: $draft.scheduleDate,
                        displayedComponents: .date
                    )
                    NativeFieldLabel(title: "科目")
                    HomeTodoTypePicker(selection: $draft.type)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 320)
            .font(AppTheme.inputFont)
            .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }
}

private struct HomeDailyTodoEditorForm: View {
    let id: String?
    let showsTodayNote: Bool
    let onClose: () -> Void
    let onSave: (HomeDailyTodoEditorDraft) -> Void
    @State private var draft: HomeDailyTodoEditorDraft

    init(
        id: String?,
        initialDraft: HomeDailyTodoEditorDraft,
        showsTodayNote: Bool,
        onClose: @escaping () -> Void,
        onSave: @escaping (HomeDailyTodoEditorDraft) -> Void
    ) {
        self.id = id
        self.showsTodayNote = showsTodayNote
        self.onClose = onClose
        self.onSave = onSave
        _draft = State(initialValue: initialDraft)
    }

    var body: some View {
        NativeEditorDialog(
            title: id == nil ? "新增每日待办" : "编辑每日待办",
            canSave: !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onClose: onClose,
            onSave: { onSave(draft) }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    NativeFieldLabel(title: "待办内容")
                    TextField("准备每天完成什么？", text: $draft.title)
                        .textFieldStyle(NativeTextFieldStyle())
                    HomeTodoNoteField(title: "循环备注", text: $draft.ruleNote)
                    if showsTodayNote {
                        HomeTodoNoteField(title: "今日备注（选填）", text: $draft.todayNote)
                    }
                    DatePicker("开始日期", selection: $draft.startDate, displayedComponents: .date)
                    NativeFieldLabel(title: "科目")
                    HomeTodoTypePicker(selection: $draft.type)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: showsTodayNote ? 420 : 320)
            .font(AppTheme.inputFont)
            .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }
}

private struct HomeTodoNoteField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NativeFieldLabel(title: title)
            TextEditor(text: $text)
                .accessibilityLabel(title)
                .modifier(NativeDirectionalTextFieldNavigation())
                .font(AppTheme.inputFont)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 64, maxHeight: 88)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 0.6) }
        }
    }
}

private struct HomeTodoTypePicker: View {
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(HomeRecordRepository.todoTypes) { item in
                    Button(item.title) { selection = item.key }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selection == item.key ? .white : .primary)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(selection == item.key ? AppTheme.accent : Color.primary.opacity(0.055), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
        }
    }
}
