import ImageIO
import SwiftUI
import UIKit

struct LibrarySidebar: View {
    let records: [StoredRecord]
    let analysisQuestionSets: [LibraryDataAnalysisSetSummary]
    @Binding var scope: LibraryScope
    @Binding var expandedSubject: String?
    @Binding var analysisCategory: LibraryDataAnalysisCategory
    let compact: Bool
    let onScopeChanged: () -> Void
    let onAnalysisCategorySelected: () -> Void
    @State private var reviewSourceCache = LibraryReviewSourceClassificationCache()

    var body: some View {
        let reviewSources = reviewSourceCache.classifications(for: records)
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if compact {
                    Color.clear.frame(height: 8)
                } else {
                    Text("学习库")
                        .font(AppTheme.pageTitleFont)
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                }

                Button {
                    scope = LibraryScope(reviewSource: scope.reviewSource)
                    expandedSubject = nil
                    onScopeChanged()
                } label: {
                    LibrarySidebarRowLabel(
                        compact: compact,
                        title: "全部",
                        systemImage: "tray.full.fill",
                        color: AppTheme.accent,
                        count: records.filter { ["errors", "notes", "stickies"].contains($0.collection) && reviewSources[$0.compoundID] == scope.reviewSource }.count,
                        selected: scope.isAll,
                        showsArrow: false,
                        expanded: false
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library-scope-all")

                ForEach(SubjectDefinition.all) { subject in
                    subjectSection(subject, reviewSources: reviewSources)
                }
            }
            .padding(.horizontal, 7)
            .padding(.bottom, 24)
        }
        .background(AppTheme.secondaryBackground.opacity(0.72))
    }

    @ViewBuilder
    private func subjectSection(
        _ subject: SubjectDefinition,
        reviewSources: [String: LibraryReviewSource]
    ) -> some View {
        let expanded = expandedSubject == subject.name
        let selected = scope.subject == subject.name && scope.module == nil
        let isAnalysis = subject.name == SubjectDefinition.dataAnalysisSubject
        let modules = isAnalysis ? LibraryDataAnalysisCategory.allCases.map(\.rawValue) : subject.libraryModules

        Button {
            if isAnalysis, scope.subject != subject.name {
                analysisCategory = .single
                onAnalysisCategorySelected()
            }
            scope.subject = subject.name
            scope.module = nil
            if modules.isEmpty {
                expandedSubject = nil
            } else {
                expandedSubject = expanded ? nil : subject.name
            }
            onScopeChanged()
        } label: {
            LibrarySidebarRowLabel(
                compact: compact,
                title: subject.name,
                systemImage: subject.systemImage,
                color: subject.color,
                count: count(subject: subject.name, reviewSources: reviewSources),
                selected: selected,
                showsArrow: !modules.isEmpty,
                expanded: expanded
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library-subject-\(subject.name)")

        if expanded && !modules.isEmpty {
            VStack(spacing: 1) {
                ForEach(modules, id: \.self) { module in
                    let category = isAnalysis ? LibraryDataAnalysisCategory(rawValue: module) : nil
                    let isSelected = scope.subject == subject.name
                        && (category.map { $0 == analysisCategory } ?? (scope.module == module))
                    let moduleCount = category.map { count(analysisCategory: $0, reviewSources: reviewSources) }
                        ?? count(subject: subject.name, module: module, reviewSources: reviewSources)
                    Button {
                        scope = LibraryScope(subject: subject.name, module: module, reviewSource: scope.reviewSource)
                        if let category {
                            analysisCategory = category
                            onAnalysisCategorySelected()
                        }
                        onScopeChanged()
                    } label: {
                        Group {
                            if compact {
                                VStack(spacing: 2) {
                                    Text(SubjectDefinition.moduleTitle(module, subject: subject.name))
                                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.72)
                                    if moduleCount > 0 {
                                        Text("\(moduleCount)").font(.system(size: 8)).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            } else {
                                HStack(spacing: 8) {
                                    Text(SubjectDefinition.moduleTitle(module, subject: subject.name))
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if moduleCount > 0 {
                                        Text("\(moduleCount)")
                                            .font(AppTheme.auxiliaryFont.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.leading, 42)
                                .padding(.trailing, 12)
                            }
                        }
                        .foregroundStyle(isSelected ? AppTheme.accent : Color.primary)
                        .frame(height: compact ? 36 : 34)
                        .background(
                            isSelected ? AppTheme.accent.opacity(0.09) : Color.white.opacity(0.82),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(isSelected ? AppTheme.accent.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.7)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-module-\(subject.name)-\(module)")
                }
            }
        }
    }

    private func count(
        analysisCategory: LibraryDataAnalysisCategory, reviewSources: [String: LibraryReviewSource]
    ) -> Int {
        if analysisCategory == .set {
            return analysisQuestionSets.lazy.filter { $0.source == scope.reviewSource }.count
        }
        let knownSetIDs = Set(analysisQuestionSets.map(\.id))
        let analysisScope = LibraryScope(subject: SubjectDefinition.dataAnalysisSubject, reviewSource: scope.reviewSource)
        return records.lazy.filter {
            $0.collection == "errors" && reviewSources[$0.compoundID] == scope.reviewSource
                && analysisScope.contains($0) && $0.dataAnalysisSetID.map(knownSetIDs.contains) != true
        }.count
    }

    private func count(
        subject: String,
        module: String? = nil,
        reviewSources: [String: LibraryReviewSource]
    ) -> Int {
        let countScope = LibraryScope(subject: subject, module: module, reviewSource: scope.reviewSource)
        return records.lazy.filter {
            ["errors", "notes", "stickies"].contains($0.collection)
                && reviewSources[$0.compoundID] == scope.reviewSource
                && countScope.contains($0)
        }.count
    }
}

struct LibrarySidebarRowLabel: View {
    let compact: Bool
    let title: String
    let systemImage: String
    let color: Color
    let count: Int
    let selected: Bool
    var showsArrow = false
    var expanded = false

    var body: some View {
        if compact {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(selected ? AppTheme.accent : color)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if count > 0 {
                    Text("\(count)").font(.system(size: 8)).foregroundStyle(.secondary)
                }
                if showsArrow {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 58)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? AppTheme.accent : Color.primary)
            .background(selected ? AppTheme.accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        } else {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .foregroundStyle(selected ? AppTheme.accent : color)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(AppTheme.auxiliaryFont.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if showsArrow {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .foregroundStyle(selected ? AppTheme.accent : Color.primary)
            .background(selected ? AppTheme.accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
    }
}

struct LibraryRecordCard: View {
    let snapshot: LibraryRecordSnapshot
    let kind: LibraryContentKind
    let size: LibraryCardSize
    var hiddenTags: Set<String> = []
    var noteNumber: Int?

    @ViewBuilder
    var body: some View {
        if kind == .stickies {
            let sticky = HomeSticky(
                id: snapshot.record.recordID,
                content: snapshot.stickyContent,
                tag: snapshot.stickyTag,
                colorHex: snapshot.colorHex ?? "#FFFFFF",
                isPinned: snapshot.isPinned,
                createdAt: snapshot.createdAt ?? .distantPast,
                updatedAt: snapshot.record.updatedAt ?? snapshot.createdAt ?? .distantPast
            )
            StickyCardSurface(sticky: sticky) {
                Text(StickyTextPresentation.preview(snapshot.stickyContent))
                    .font(AppTheme.bodyFont)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } headerAccessory: {
                EmptyView()
            }
        } else if kind == .notes {
            noteCard
        } else {
            standardCard
        }
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let noteNumber {
                    Text(verbatim: "\(noteNumber).")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .accessibilityLabel("第 \(noteNumber) 条笔记")
                }
                Text(verbatim: snapshot.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !snapshot.noteCardPreview.isEmpty {
                Text(verbatim: snapshot.noteCardPreview)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(0.78))
                    .lineLimit(2)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isQuantityRelations, !snapshot.quantityStructure.isEmpty {
                quantityPlainField(label: "结构", value: snapshot.quantityStructure)
            }
            if isQuantityRelations, !snapshot.knowledgePoints.isEmpty {
                quantityTagLine(label: "考点", values: snapshot.knowledgePoints)
            }
            let showsType = !snapshot.noteType.isEmpty && !hiddenTags.contains(snapshot.noteType)
            if snapshot.createdAt != nil || showsType {
                HStack(spacing: 6) {
                    if let date = snapshot.createdAt {
                        Text(Self.cardDateFormatter.string(from: date)).fixedSize()
                    }
                    if showsType {
                        Spacer(minLength: 0)
                        Text(verbatim: snapshot.noteType).lineLimit(1)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.secondaryBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7)
        }
    }

    private var standardCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if kind == .errors {
                HStack(spacing: 5) {
                    Label(snapshot.record.moduleDisplayTitle ?? snapshot.record.subject ?? "未分类", systemImage: "square.grid.2x2")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
            }
            if kind != .words {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let firstTag = visibleTags.first, !(kind == .words && isComparisonRecord) {
                    Text(firstTag)
                        .font(AppTheme.auxiliaryFont.weight(.semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.10), in: Capsule())
                } else if let status = snapshot.status, !status.isEmpty {
                    Text(status)
                        .font(AppTheme.auxiliaryFont.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Spacer()
                if let date = snapshot.createdAt, !(kind == .words && isComparisonRecord) {
                    Text(Self.cardDateFormatter.string(from: date))
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.tertiary)
                }
                }
            }

            Text(snapshot.title)
                .font(AppTheme.bodyFont)
                .foregroundStyle(.primary)
                .lineLimit(kind == .errors ? 5 : (kind == .words ? size.questionLineLimit : 3))

            if isQuantityRelations, !snapshot.quantityStructure.isEmpty {
                quantityPlainField(label: "结构", value: snapshot.quantityStructure)
            }
            if isQuantityRelations, !snapshot.knowledgePoints.isEmpty {
                quantityTagLine(label: "考点", values: snapshot.knowledgePoints)
            }

            if kind == .words {
                if !snapshot.wordCardPreview.isEmpty {
                    Text(verbatim: snapshot.wordCardPreview)
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(size.questionLineLimit)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if !snapshot.summary.isEmpty && snapshot.summary != snapshot.title {
                Text(snapshot.summary)
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }

            if kind != .words, visibleTags.count > 1 {
                Text(visibleTags.dropFirst().joined(separator: " · "))
                    .font(AppTheme.auxiliaryFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(Color.primary.opacity(0.055), lineWidth: 0.6)
        }
    }

    private var visibleTags: [String] {
        snapshot.tags.filter {
            !hiddenTags.contains($0) && (!isQuantityRelations || !snapshot.knowledgePoints.contains($0))
        }
    }

    private var isComparisonRecord: Bool {
        WordCategory(rawValue: snapshot.category)?.isComparison == true
    }

    private var isQuantityRelations: Bool { snapshot.record.subject == "数量关系" }

    private func quantityPlainField(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("\(label)：").font(.system(size: 11, weight: .medium))
            Text(value).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func quantityTagLine(label: String, values: [String]) -> some View {
        LibraryKnowledgePointTagCloud(points: values, label: label)
    }

    private static let cardDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    private var tint: Color {
        switch kind {
        case .errors: AppTheme.danger
        case .notes: AppTheme.accent
        case .stickies: .orange
        case .words: .purple
        }
    }

    private var cardBackground: Color {
        guard kind == .stickies, let value = snapshot.colorHex else { return AppTheme.secondaryBackground }
        return Color(homeHex: value).opacity(0.26)
    }
}

private struct LibraryErrorRecordCard: View {
    static let contentPadding: CGFloat = 14

    let snapshot: LibraryRecordSnapshot
    let size: LibraryCardSize
    let cardWidth: CGFloat
    let usesMemoryCardPresentation: Bool
    let linkedNoteTitles: [String]

    private var contentWidth: CGFloat { max(1, cardWidth - 2 * Self.contentPadding) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if usesMemoryCardPresentation {
                memoryCardContent
            } else {
                regularCardContent
                if let linkedNoteTitle = linkedNoteTitles.first {
                    linkedNotePreview(linkedNoteTitle)
                }
                if snapshot.errorEntryDate != nil || !snapshot.cardSourceTitle.isEmpty {
                    cardFooter
                }
            }
        }
        .padding(Self.contentPadding)
        .frame(
            minWidth: cardWidth,
            maxWidth: cardWidth,
            minHeight: usesMemoryCardPresentation || !isDataAnalysisComposite ? 110 : 0,
            alignment: .leading
        )
        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.065), lineWidth: 0.7)
        }
        .shadow(color: Color.black.opacity(0.04), radius: 6, y: 3)
    }

    private func linkedNotePreview(_ title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "doc.text")
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            if linkedNoteTitles.count > 1 {
                Text("+\(linkedNoteTitles.count - 1)")
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityLabel("另有 \(linkedNoteTitles.count - 1) 篇")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private var cardFooter: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !snapshot.cardSourceTitle.isEmpty {
                Text(snapshot.cardSourceTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let entryDate = snapshot.errorEntryDate {
                Text(Self.entryDateFormatter.string(from: entryDate))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private static let entryDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yy.MM.dd"
        return formatter
    }()

    @ViewBuilder
    private var memoryCardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = snapshot.cardQuestionType {
                LibraryCardTypeHeader(title: title, tags: [], width: contentWidth)
            }
            if !snapshot.imageValues.isEmpty {
                images(showsImageCountHint: false)
            }
            if !snapshot.questionPrompt.isEmpty {
                Text(snapshot.questionPrompt)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .lineSpacing(2.5)
                    .lineLimit(size.questionLineLimit)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if snapshot.imageValues.isEmpty {
                Text("未命名记录")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var regularCardContent: some View {
            questionKnowledgeHeader
            if isLogicFill, !displayedLogicComparisonGroups.isEmpty {
                logicComparisonLine
            }

            if isDataAnalysisComposite, !snapshot.dataAnalysisMaterialText.isEmpty {
                Text(snapshot.dataAnalysisMaterialText)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineSpacing(1.5)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            images(showsImageCountHint: true)

            Text(isLogicFill ? LibraryLogicComparisonLayout.preview(snapshot.title) : snapshot.title)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.primary)
                .lineSpacing(2.5)
                .lineLimit(isLogicFill ? 4 : (isDataAnalysisComposite ? 2 : size.questionLineLimit))
                .frame(maxWidth: .infinity, alignment: .leading)

            if !isDataAnalysisComposite, isAnalogyReasoning, !snapshot.options.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(snapshot.options.enumerated()), id: \.offset) { index, option in
                        Text("\(String(UnicodeScalar(65 + index)!)).  \(option)")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.primary)
                            .lineSpacing(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if isQuantityRelations, !snapshot.quantityStructure.isEmpty {
                    plainField(label: "结构", value: snapshot.quantityStructure)
                }

                if !snapshot.comparisonWords.isEmpty, !isLogicFill {
                    tagLine(
                        label: "辨析",
                        values: snapshot.comparisonWords,
                        foreground: AppTheme.accent.opacity(0.82),
                        background: AppTheme.accent.opacity(0.06)
                    )
                }

                let causes = isQuantityRelations
                    ? snapshot.quantityErrorCauses
                    : LibraryDataAnalysisCauseLayout.splitLines(snapshot.errorCause)
                if !causes.isEmpty {
                    sentenceTagLine(label: ManagedTagKind.errorCause.displayTitle, values: causes)
                }

                if !snapshot.reminder.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(isAnalogyReasoning ? "常识：" : "提醒：")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 48 / 255.0, green: 48 / 255.0, blue: 48 / 255.0))
                            .fixedSize(horizontal: true, vertical: false)
                        Text(snapshot.reminder)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color(red: 80 / 255.0, green: 80 / 255.0, blue: 80 / 255.0))
                            .fixedSize(horizontal: false, vertical: true)
                            .lineSpacing(1.5)
                    }
                }
            }
    }

    @ViewBuilder
    private func images(showsImageCountHint: Bool) -> some View {
        if !snapshot.imageValues.isEmpty {
            let usesSinglePreview = snapshot.usesSingleCardImagePreview
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(snapshot.imageValues.prefix(usesSinglePreview ? 1 : 3).enumerated()), id: \.offset) { index, source in
                    HStack(spacing: 0) {
                        LibraryCardThumbnail(
                            source: source,
                            cacheKey: snapshot.imageIdentities.indices.contains(index)
                                ? snapshot.imageIdentities[index] : "\(snapshot.id)-legacy-\(index)",
                            maximumHeight: isGraphReasoning ? nil : size.imageMaximumHeight,
                            availableWidth: usesSinglePreview ? max(1, cardWidth - 2 * Self.contentPadding) : nil,
                            widthFraction: usesSinglePreview && snapshot.imageWidthFractions.indices.contains(index)
                                ? snapshot.imageWidthFractions[index] : 1
                        )
                        Spacer(minLength: 0)
                    }
                }
                if showsImageCountHint, !usesSinglePreview, snapshot.imageValues.count > 3 {
                    Text("+\(snapshot.imageValues.count - 3) 张图片")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                }
            }
        }
    }

    private func tag(
        _ value: String,
        foreground: Color,
        background: Color,
        weight: Font.Weight = .regular
    ) -> some View {
        Text(value)
            .font(.system(size: 11, weight: weight))
            .foregroundStyle(foreground)
            .lineLimit(2)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func tagLine(
        label: String,
        values: [String],
        foreground: Color,
        background: Color,
        weight: Font.Weight = .regular,
        labelAlignment: VerticalAlignment = .top,
        labelTopPadding: CGFloat = 3
    ) -> some View {
        HStack(alignment: labelAlignment, spacing: 5) {
            Text("\(label)：")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.top, labelTopPadding)
            NativeTagFlow(spacing: 5) {
                ForEach(values, id: \.self) { value in
                    tag(value, foreground: foreground, background: background, weight: weight)
                }
            }
        }
    }

    private func sentenceTagLine(label: String, values: [String]) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("\(label)：")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.black)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    Text(value)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 143 / 255.0, green: 74 / 255.0, blue: 22 / 255.0))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(Color(red: 1, green: 242 / 255.0, blue: 229 / 255.0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func quantityCauseTagLine(label: String, values: [String]) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("\(label)：")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    Text(value)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func splitTags(_ value: String) -> [String] {
        value.split(whereSeparator: { "、,，".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func plainField(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Text("\(label)：")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
            Text(value)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(size == .small ? 2 : 3)
        }
    }

    private var isAnalogyReasoning: Bool {
        snapshot.record.subject == "判断推理" && snapshot.record.module == "类比推理"
    }

    private var isGraphReasoning: Bool {
        SubjectModuleTitle.normalized(snapshot.record.subject) == "判断推理"
            && SubjectModuleTitle.normalized(snapshot.record.module) == "图形推理"
    }

    private var isDataAnalysisComposite: Bool {
        snapshot.usesDataAnalysisMaterialLayout
    }

    private var isQuantityRelations: Bool { snapshot.record.subject == "数量关系" }

    @ViewBuilder
    private var questionKnowledgeHeader: some View {
        if let title = snapshot.cardQuestionType {
            LibraryCardTypeHeader(title: title, tags: snapshot.cardTopTags, width: contentWidth)
        } else if !snapshot.cardTopTags.isEmpty {
            LibraryKnowledgePointTagCloud(cardTags: snapshot.cardTopTags)
        }
    }

    private var isLogicFill: Bool {
        snapshot.record.subject == "言语理解" && snapshot.record.module == "逻辑填空"
    }

    private var displayedLogicComparisonGroups: [LogicComparisonDraft] {
        if !snapshot.comparisonWords.isEmpty {
            return snapshot.comparisonWords.map { LogicComparisonDraft(words: $0, relation: "") }
        }
        return snapshot.logicComparisonGroups
    }

    private var logicComparisonLine: some View {
        NativeTagFlow(spacing: 5) {
            ForEach(Array(displayedLogicComparisonGroups.enumerated()), id: \.offset) { _, group in
                comparisonWordGroup(group.words)
                if !group.relation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(group.relation)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func comparisonWordGroup(_ value: String) -> some View {
        let terms = LibraryLogicComparisonLayout.terms(in: value)
        return LibraryLogicComparisonPhraseFlow(spacing: 3) {
            ForEach(Array(terms.enumerated()), id: \.offset) { index, term in
                if index > 0 {
                    LibraryLogicComparisonSeparator()
                }
                Text(term)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(AppTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct LibraryCardTypeHeader: View {
    let title: String
    let tags: [LibraryCardTopTag]
    let width: CGFloat

    var body: some View {
        if let first = tags.first {
            let titleWidth = Self.titleWidth(title, beside: first, in: width)
            LibraryKnowledgePointTagCloud(
                cardTags: tags, questionType: LibraryCardQuestionTypeLabel(title: title, width: titleWidth)
            )
            .frame(width: width, alignment: .leading)
        } else {
            LibraryCardQuestionTypeLabel(title: title)
                .frame(width: width, alignment: .trailing)
        }
    }

    private static func titleWidth(_ title: String, beside first: LibraryCardTopTag, in width: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: LibraryCardQuestionTypeLabel.fontSize)
        // Round up so the SwiftUI text can still render its full last glyph.
        let titleWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 1
        let available = max(
            1, width - LibraryKnowledgePointTagCloud.cardLeadingAccessoryWidth - LibraryCardQuestionTypeLabel.columnSpacing
        )
        let tagWidth = LibraryKnowledgePointTagLayout.idealWidth(for: first.text, isStarred: first.isStarred)
        let wrappingWidth = LibraryKnowledgePointTagLayout.minimumWrappingWidth(isStarred: first.isStarred)
        let preferredTagWidth = min(tagWidth, wrappingWidth, floor(available / 2))
        return min(titleWidth, max(1, floor(available - preferredTagWidth)))
    }

    static func estimatedHeight(title: String, tags: [LibraryCardTopTag], width: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: LibraryCardQuestionTypeLabel.fontSize)
        let titleHeight = ceil(font.lineHeight)
        guard let first = tags.first else { return titleHeight }
        let trailingSpace = titleWidth(title, beside: first, in: width) + LibraryCardQuestionTypeLabel.columnSpacing
        let tagHeight = LibraryKnowledgePointTagLayout.estimatedHeight(
            for: tags.map(\.text), width: width - LibraryKnowledgePointTagCloud.cardLeadingAccessoryWidth,
            starredPoints: Set(tags.filter(\.isStarred).map(\.text)), firstTagTrailingSpace: trailingSpace
        )
        return max(tagHeight, titleHeight + LibraryKnowledgePointTagLayout.verticalPadding)
    }
}

struct LibraryOptionImageWidthLayout: Layout {
    let widthFraction: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let image = subviews.first else { return .zero }
        let availableWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? image.sizeThatFits(.unspecified).width
        return image.sizeThatFits(ProposedViewSize(
            width: max(1, availableWidth * CGFloat(widthFraction)), height: proposal.height
        ))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

private struct LibraryLogicComparisonSeparator: View {
    var body: some View {
        Rectangle().fill(AppTheme.accent.opacity(0.38))
    }
}

/// Wraps complete terms inside one comparison-group background. A divider is
/// placed only when the next term fits on the same row, so row edges stay clean.
private struct LibraryLogicComparisonPhraseFlow: Layout {
    var spacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let naturalWidth = naturalWidth(for: subviews)
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = max(1, min(naturalWidth, proposed))
        } else {
            width = naturalWidth
        }
        return arrange(width: width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let width = bounds.width.isFinite ? max(1, bounds.width) : naturalWidth(for: subviews)
        let result = arrange(width: width, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            let frame = result.frames[index]
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func naturalWidth(for subviews: Subviews) -> CGFloat {
        subviews.enumerated().reduce(CGFloat.zero) { partial, entry in
            let (index, subview) = entry
            let itemWidth: CGFloat
            if index.isMultiple(of: 2) {
                let width = subview.sizeThatFits(.unspecified).width
                itemWidth = width.isFinite ? max(0, width) : 0
            } else {
                itemWidth = Self.separatorWidth
            }
            return partial + itemWidth + (index == 0 ? 0 : finiteSpacing)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let safeWidth = max(1, width)

        for wordIndex in stride(from: 0, to: subviews.count, by: 2) {
            var wordSize = finite(subviews[wordIndex].sizeThatFits(.unspecified))
            if wordSize.width > safeWidth {
                wordSize = finite(subviews[wordIndex].sizeThatFits(ProposedViewSize(width: safeWidth, height: nil)))
                wordSize.width = min(safeWidth, wordSize.width)
            }

            if wordIndex > 0, x > 0 {
                let separatorIndex = wordIndex - 1
                let dividerWidth = Self.separatorWidth
                let requiredWidth = finiteSpacing + dividerWidth + finiteSpacing + wordSize.width
                if x + requiredWidth > safeWidth {
                    y += rowHeight + Self.rowSpacing
                    x = 0
                    rowHeight = 0
                } else {
                    frames[separatorIndex] = CGRect(
                        x: x + finiteSpacing,
                        y: y + max(0, (max(rowHeight, wordSize.height) - Self.separatorHeight) / 2),
                        width: dividerWidth,
                        height: Self.separatorHeight
                    )
                    x += finiteSpacing + dividerWidth + finiteSpacing
                }
            }

            frames[wordIndex] = CGRect(origin: CGPoint(x: x, y: y), size: wordSize)
            x += wordSize.width
            rowHeight = max(rowHeight, wordSize.height)
        }

        return (CGSize(width: safeWidth, height: y + rowHeight), frames)
    }

    private var finiteSpacing: CGFloat { spacing.isFinite ? max(0, spacing) : 0 }

    private func finite(_ size: CGSize) -> CGSize {
        CGSize(
            width: size.width.isFinite ? max(0, size.width) : 0,
            height: size.height.isFinite ? max(0, size.height) : 0
        )
    }

    private static let separatorWidth: CGFloat = 0.75
    private static let separatorHeight: CGFloat = 13
    private static let rowSpacing: CGFloat = 2
}

private struct LibraryCardThumbnail: View {
    let source: String
    let cacheKey: String
    let maximumHeight: CGFloat?
    let availableWidth: CGFloat?
    let widthFraction: Double
    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Color(uiColor: .tertiarySystemGroupedBackground)
                    .overlay {
                        if didFail {
                            Label("图片无法加载", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(height: min(110, maximumHeight ?? 110))
            }
        }
        .frame(width: availableWidth.map { max(1, $0 * CGFloat(widthFraction)) })
        .frame(
            maxWidth: availableWidth == nil ? .infinity : nil,
            maxHeight: maximumHeight,
            alignment: .leading
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
        }
        .task(id: cacheKey) {
            didFail = false
            if let cached = LibraryImageLoader.cachedImage(cacheKey: cacheKey, maximumPixelSize: 900) {
                image = cached
                LibraryPerformanceLog.event("image.cache-hit id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
                return
            }
            let requestID = UUID()
            LibraryPerformanceLog.event("image.request id=\(LibraryPerformanceLog.shortIdentifier(cacheKey)) pixel=900")
            let loadedImage = await LibraryImageLoader.image(
                from: source,
                cacheKey: cacheKey,
                maximumPixelSize: 900,
                requestID: requestID
            )
            guard !Task.isCancelled else { return }
            image = loadedImage
            didFail = loadedImage == nil
            if loadedImage == nil {
                LibraryPerformanceLog.event("image.decode-failed id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
            }
        }
        .onChange(of: cacheKey) { _, newValue in
            image = LibraryImageLoader.cachedImage(cacheKey: newValue, maximumPixelSize: 900)
            didFail = false
        }
        .onAppear {
            image = LibraryImageLoader.cachedImage(cacheKey: cacheKey, maximumPixelSize: 900)
            didFail = false
            LibraryPerformanceLog.event("image.view-appear id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
        }
        .onDisappear {
            image = nil
            LibraryPerformanceLog.event("image.view-disappear id=\(LibraryPerformanceLog.shortIdentifier(cacheKey))")
        }
    }
}

enum LibraryImageLoader {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 80 * 1_024 * 1_024
        return cache
    }()
    fileprivate static let decodeLimiter = LibraryImageDecodeLimiter.shared
    private static let coordinator = LibraryImageLoadCoordinator.shared

    static func cachedImage(cacheKey: String, maximumPixelSize: Int) -> UIImage? {
        cache.object(forKey: cacheEntryKey(cacheKey, maximumPixelSize) as NSString)
    }

    static func image(
        from source: String,
        cacheKey: String,
        maximumPixelSize: Int,
        requestID: UUID = UUID()
    ) async -> UIImage? {
        let entryKey = cacheEntryKey(cacheKey, maximumPixelSize)
        if let cached = cache.object(forKey: entryKey as NSString) { return cached }
        return await withTaskCancellationHandler {
            await coordinator.image(
                source: source,
                imageID: cacheKey,
                entryKey: entryKey,
                maximumPixelSize: maximumPixelSize,
                requestID: requestID
            )
        } onCancel: {
            Task { await coordinator.cancel(entryKey: entryKey, requestID: requestID) }
        }
    }

    fileprivate static func cacheDecodedImage(_ image: UIImage?, entryKey: String) {
        guard let image else { return }
        let cost = max(1, Int(image.size.width * image.scale * image.size.height * image.scale * 4))
        cache.setObject(image, forKey: entryKey as NSString, cost: cost)
    }

    private static func cacheEntryKey(_ imageID: String, _ maximumPixelSize: Int) -> String {
        "\(imageID)|pixels:\(maximumPixelSize)"
    }

    fileprivate static func decode(_ source: String, maximumPixelSize: Int) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let encoded: Substring
        if let marker = source.range(of: "base64,") {
            encoded = source[marker.upperBound...]
        } else {
            encoded = source[...]
        }
        guard let data = Data(base64Encoded: String(encoded), options: .ignoreUnknownCharacters),
              !Task.isCancelled,
              let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
              !Task.isCancelled else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private actor LibraryImageDecodeLimiter {
    static let shared = LibraryImageDecodeLimiter()
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if active < 2 {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        } else {
            active = max(0, active - 1)
        }
    }
}

private actor LibraryImageLoadCoordinator {
    private struct Flight {
        let id: UUID
        let task: Task<UIImage?, Never>
        var subscribers: Set<UUID>
    }

    static let shared = LibraryImageLoadCoordinator()
    private var flights: [String: Flight] = [:]

    func image(
        source: String,
        imageID: String,
        entryKey: String,
        maximumPixelSize: Int,
        requestID: UUID
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = LibraryImageLoader.cachedImage(cacheKey: imageID, maximumPixelSize: maximumPixelSize) {
            LibraryPerformanceLog.event("image.cache-hit id=\(LibraryPerformanceLog.shortIdentifier(imageID))")
            return cached
        }

        let flightID: UUID
        let task: Task<UIImage?, Never>
        if var flight = flights[entryKey] {
            flight.subscribers.insert(requestID)
            flights[entryKey] = flight
            flightID = flight.id
            task = flight.task
            LibraryPerformanceLog.event("image.join id=\(LibraryPerformanceLog.shortIdentifier(imageID))")
        } else {
            flightID = UUID()
            let limiter = LibraryImageLoader.decodeLimiter
            task = Task.detached(priority: .utility) {
                await limiter.acquire()
                guard !Task.isCancelled else {
                    await limiter.release()
                    return nil
                }
                let started = ProcessInfo.processInfo.systemUptime
                let decoded = LibraryImageLoader.decode(source, maximumPixelSize: maximumPixelSize)
                await limiter.release()
                LibraryImageLoader.cacheDecodedImage(decoded, entryKey: entryKey)
                LibraryPerformanceLog.markIfSlow(
                    "image.decode id=\(LibraryPerformanceLog.shortIdentifier(imageID)) pixels=\(maximumPixelSize)",
                    since: started,
                    thresholdMilliseconds: 24
                )
                return decoded
            }
            flights[entryKey] = Flight(id: flightID, task: task, subscribers: [requestID])
            Task { [weak self] in
                _ = await task.value
                await self?.finish(entryKey: entryKey, flightID: flightID)
            }
            LibraryPerformanceLog.event("image.decode-start id=\(LibraryPerformanceLog.shortIdentifier(imageID)) pixels=\(maximumPixelSize)")
        }
        guard !Task.isCancelled else {
            cancel(entryKey: entryKey, requestID: requestID)
            return nil
        }
        return await task.value
    }

    func cancel(entryKey: String, requestID: UUID) {
        guard var flight = flights[entryKey] else { return }
        guard flight.subscribers.remove(requestID) != nil else { return }
        if flight.subscribers.isEmpty {
            flight.task.cancel()
            flights[entryKey] = nil
            LibraryPerformanceLog.event("image.cancel id=\(LibraryPerformanceLog.shortIdentifier(entryKey))")
        } else {
            flights[entryKey] = flight
        }
    }

    private func finish(entryKey: String, flightID: UUID) {
        guard flights[entryKey]?.id == flightID else { return }
        flights[entryKey] = nil
    }
}

struct LibraryEditorImagePreview: View {
    let source: String
    let imageID: String
    var width: CGFloat? = 90
    var height: CGFloat? = 74
    var contentMode: ContentMode = .fill
    var maximumPixelSize = 600
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                    .frame(height: height ?? 120)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: height, alignment: .leading)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .task(id: imageID) {
            if let cached = LibraryImageLoader.cachedImage(cacheKey: imageID, maximumPixelSize: maximumPixelSize) {
                image = cached
                return
            }
            let loaded = await LibraryImageLoader.image(
                from: source,
                cacheKey: imageID,
                maximumPixelSize: maximumPixelSize
            )
            guard !Task.isCancelled else { return }
            image = loaded
        }
        .onChange(of: imageID) { _, newID in
            image = LibraryImageLoader.cachedImage(cacheKey: newID, maximumPixelSize: maximumPixelSize)
        }
        .onAppear {
            image = LibraryImageLoader.cachedImage(cacheKey: imageID, maximumPixelSize: maximumPixelSize)
        }
        .onDisappear { image = nil }
    }
}

struct LibraryMasonryGrid: View {
    private struct Card: Identifiable {
        let record: LibraryRecordSnapshot
        let noteNumber: Int?
        var id: String { record.id }
    }

    let records: [LibraryRecordSnapshot]
    let kind: LibraryContentKind
    let cardSize: LibraryCardSize
    let availableWidth: CGFloat
    let partitionKey: String
    let onOpen: (LibraryRecordSnapshot) -> Void
    let onDelete: (LibraryRecordSnapshot) -> Void
    var onWarmDetail: ((LibraryRecordSnapshot) async -> Void)?
    var hiddenTags: Set<String> = []
    var noteTitlesByID: [String: String] = [:]
    var usesMemoryCardPresentation = false
    @State private var columnAssignments: [String: Int] = [:]
    @State private var lastColumnCount: Int?
    @State private var lastPartitionKey: String?
    @State private var lastReconciledRecordIDs: [String]?
    @State private var lastAvailableWidth: CGFloat?

    private let spacing: CGFloat = 12
    private var columnCount: Int {
        guard kind == .notes else { return cardSize.columnCount }
        let minimumNoteCardWidth: CGFloat = 168
        return (1...cardSize.columnCount).reversed().first {
            CGFloat($0) * minimumNoteCardWidth + CGFloat($0 - 1) * spacing <= availableWidth
        } ?? 1
    }
    private var columnWidth: CGFloat {
        max(1, (availableWidth - CGFloat(columnCount - 1) * spacing) / CGFloat(columnCount))
    }

    var body: some View {
        let groupedCards = columns
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<columnCount, id: \.self) { columnIndex in
                LazyVStack(spacing: spacing) {
                    ForEach(groupedCards[columnIndex]) { card in
                        cardLink(card)
                    }
                }
                .frame(width: columnWidth, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .onAppear(perform: reconcileColumns)
        .onChange(of: availableWidth) { _, _ in reconcileColumns() }
        .onChange(of: recordIDs) { _, _ in reconcileColumns() }
        .onChange(of: cardSize.columnCount) { _, _ in reconcileColumns() }
        .onChange(of: partitionKey) { _, _ in reconcileColumns() }
    }

    private func cardLink(_ card: Card) -> some View {
        Group {
            if kind == .stickies {
                LibrarySwipeDeleteCard(onDelete: { onDelete(card.record) }) {
                    openButton(card)
                }
            } else {
                openButton(card)
            }
        }
    }

    private func openButton(_ card: Card) -> some View {
        let record = card.record
        return Button { onOpen(record) } label: {
            if kind == .errors {
                LibraryErrorRecordCard(
                    snapshot: record,
                    size: cardSize,
                    cardWidth: columnWidth,
                    usesMemoryCardPresentation: usesMemoryCardPresentation,
                    linkedNoteTitles: record.linkedNoteIDs.compactMap { noteTitlesByID[$0] }
                )
            } else {
                LibraryRecordCard(
                    snapshot: record, kind: kind, size: cardSize, hiddenTags: hiddenTags, noteNumber: card.noteNumber
                )
            }
        }
        .buttonStyle(LibraryCardPressStyle(animated: kind == .errors))
        .task(id: record.record.updatedAt) {
            guard kind == .errors, let onWarmDetail else { return }
            await onWarmDetail(record)
        }
    }

    private var columns: [[Card]] {
        let count = columnCount
        var result = Array(repeating: [Card](), count: count)
        for (offset, record) in records.enumerated() {
            let index = columnAssignments[record.id].flatMap { (0..<count).contains($0) ? $0 : nil } ?? 0
            result[index].append(Card(record: record, noteNumber: kind == .notes ? offset + 1 : nil))
        }
        return result
    }

    private var recordIDs: [String] { records.map(\.id) }

    private func reconcileColumns() {
        let count = columnCount
        let currentIDs = recordIDs
        let widthChanged: Bool
        if let lastAvailableWidth {
            widthChanged = abs(lastAvailableWidth - availableWidth) > 1
        } else {
            widthChanged = true
        }
        if kind == .errors,
           count > 1,
           availableWidth > 0,
           lastColumnCount == count,
           lastPartitionKey == partitionKey,
           !widthChanged,
           let lastReconciledRecordIDs,
           currentIDs.count > lastReconciledRecordIDs.count,
           currentIDs.starts(with: lastReconciledRecordIDs) {
            var heights = Array(repeating: CGFloat.zero, count: count)
            var columnCardCounts = Array(repeating: 0, count: count)
            for record in records.prefix(lastReconciledRecordIDs.count) {
                guard let column = columnAssignments[record.id], heights.indices.contains(column) else { continue }
                if columnCardCounts[column] > 0 { heights[column] += spacing }
                heights[column] += estimatedHeight(of: record, availableWidth: columnWidth)
                columnCardCounts[column] += 1
            }
            for record in records.dropFirst(lastReconciledRecordIDs.count) {
                let shortestColumn = heights.indices.min { heights[$0] < heights[$1] } ?? 0
                columnAssignments[record.id] = shortestColumn
                if columnCardCounts[shortestColumn] > 0 { heights[shortestColumn] += spacing }
                heights[shortestColumn] += estimatedHeight(of: record, availableWidth: columnWidth)
                columnCardCounts[shortestColumn] += 1
            }
            self.lastReconciledRecordIDs = currentIDs
            return
        }
        guard lastColumnCount != count
                || lastPartitionKey != partitionKey
                || lastReconciledRecordIDs != currentIDs
                || widthChanged else { return }

        columnAssignments.removeAll(keepingCapacity: true)
        if kind == .errors, count > 1, availableWidth > 0 {
            var heights = Array(repeating: CGFloat.zero, count: count)
            var columnCardCounts = Array(repeating: 0, count: count)
            for record in records {
                let shortestColumn = heights.indices.min { heights[$0] < heights[$1] } ?? 0
                columnAssignments[record.id] = shortestColumn
                if columnCardCounts[shortestColumn] > 0 { heights[shortestColumn] += spacing }
                heights[shortestColumn] += estimatedHeight(of: record, availableWidth: columnWidth)
                columnCardCounts[shortestColumn] += 1
            }
        } else {
            for (index, recordID) in currentIDs.enumerated() {
                columnAssignments[recordID] = index % count
            }
        }
        lastColumnCount = count
        lastPartitionKey = partitionKey
        lastReconciledRecordIDs = currentIDs
        lastAvailableWidth = availableWidth
    }

    private func estimatedHeight(of record: LibraryRecordSnapshot, availableWidth: CGFloat) -> CGFloat {
        guard kind == .errors else { return 145 }
        if usesMemoryCardPresentation {
            return estimatedMemoryCardHeight(of: record, availableWidth: availableWidth)
        }
        let isDataAnalysisComposite = record.usesDataAnalysisMaterialLayout
        let isLogicFill = SubjectModuleTitle.normalized(record.subject) == "言语理解"
            && SubjectModuleTitle.normalized(record.module) == "逻辑填空"
        let isAnalogyReasoning = record.record.subject == "判断推理" && record.record.module == "类比推理"
        let contentWidth = max(1, availableWidth - 2 * LibraryErrorRecordCard.contentPadding)
        let displayedTitle = isLogicFill ? LibraryLogicComparisonLayout.preview(record.title) : record.title
        let titleLineLimit = isLogicFill ? 4 : (isDataAnalysisComposite ? 2 : cardSize.questionLineLimit)
        let titleLines = estimatedLineCount(displayedTitle, width: contentWidth, fontSize: 14, limit: titleLineLimit)
        let tagTextWidth = max(1, contentWidth - LibraryKnowledgePointTagCloud.cardLeadingAccessoryWidth)
        var sections: [CGFloat] = []
        if let title = record.cardQuestionType {
            sections.append(LibraryCardTypeHeader.estimatedHeight(
                title: title, tags: record.cardTopTags, width: contentWidth
            ))
        } else if !record.cardTopTagLabels.isEmpty {
            sections.append(LibraryKnowledgePointTagLayout.estimatedHeight(
                for: record.cardTopTagLabels, width: tagTextWidth, starredPoints: record.cardStarredTagLabels
            ))
        }

        if isLogicFill {
            let groups = record.comparisonWords.isEmpty
                ? record.logicComparisonGroups
                : record.comparisonWords.map { LogicComparisonDraft(words: $0, relation: "") }
            let comparisonHeight = estimatedLogicComparisonHeight(groups, width: contentWidth)
            if comparisonHeight > 0 { sections.append(comparisonHeight) }
        }

        if isDataAnalysisComposite, !record.dataAnalysisMaterialText.isEmpty {
            sections.append(CGFloat(estimatedLineCount(record.dataAnalysisMaterialText, width: contentWidth, fontSize: 11.5, limit: 2)) * 15)
        }
        if !record.imageValues.isEmpty {
            let imageCount = min(record.usesSingleCardImagePreview ? 1 : 3, record.imageValues.count)
            sections.append(CGFloat(imageCount) * cardSize.imageMaximumHeight * 0.72 + CGFloat(max(0, imageCount - 1)) * 8)
        }
        sections.append(CGFloat(titleLines) * 19)

        if !isDataAnalysisComposite, isAnalogyReasoning, !record.options.isEmpty {
            var optionsHeight: CGFloat = CGFloat(max(0, record.options.count - 1)) * 4
            for option in record.options {
                optionsHeight += CGFloat(estimatedLineCount(option, width: contentWidth, fontSize: 13, limit: nil)) * 18
            }
            sections.append(optionsHeight)
        }

        var metadataRows: [CGFloat] = []
        if record.record.subject == "数量关系", !record.quantityStructure.isEmpty {
            metadataRows.append(estimatedFieldHeight("结构：" + record.quantityStructure, width: contentWidth, fontSize: 11))
        }
        if !record.comparisonWords.isEmpty {
            metadataRows.append(estimatedTagLineHeight(label: "辨析", values: record.comparisonWords, width: contentWidth))
        }
        if record.record.collection == "errors" {
            let causes = record.record.subject == "数量关系"
                ? record.quantityErrorCauses
                : LibraryDataAnalysisCauseLayout.splitLines(record.errorCause)
            if !causes.isEmpty {
                metadataRows.append(LibraryDataAnalysisCauseLayout.estimatedTagLineHeight(
                    label: ManagedTagKind.errorCause.displayTitle, values: causes, width: contentWidth
                ))
            }
        }
        if !record.reminder.isEmpty {
            metadataRows.append(estimatedFieldHeight("提醒：" + record.reminder, width: contentWidth, fontSize: 11))
        }
        if !metadataRows.isEmpty {
            sections.append(metadataRows.reduce(0, +) + CGFloat(metadataRows.count - 1) * 4)
        }
        if record.linkedNoteIDs.contains(where: { noteTitlesByID[$0] != nil }) {
            sections.append(14)
        }
        if record.errorEntryDate != nil || !record.cardSourceTitle.isEmpty {
            sections.append(14)
        }

        let contentHeight = sections.reduce(0, +) + CGFloat(max(0, sections.count - 1)) * 8
        return max(110, contentHeight + 2 * LibraryErrorRecordCard.contentPadding)
    }

    private func estimatedMemoryCardHeight(of record: LibraryRecordSnapshot, availableWidth: CGFloat) -> CGFloat {
        let contentWidth = max(1, availableWidth - 2 * LibraryErrorRecordCard.contentPadding)
        let imageCount = min(3, record.imageValues.count)
        var sections: [CGFloat] = []
        if let title = record.cardQuestionType {
            sections.append(LibraryCardTypeHeader.estimatedHeight(
                title: title, tags: [], width: contentWidth
            ))
        }
        if imageCount > 0 {
            sections.append(
                CGFloat(imageCount) * cardSize.imageMaximumHeight * 0.72
                    + CGFloat(max(0, imageCount - 1)) * 8
            )
        }
        if !record.questionPrompt.isEmpty {
            let lines = estimatedLineCount(
                record.questionPrompt,
                width: contentWidth,
                fontSize: 14,
                limit: cardSize.questionLineLimit
            )
            sections.append(CGFloat(lines) * 19)
        } else if imageCount == 0 {
            sections.append(19)
        }
        let contentHeight = sections.reduce(0, +) + CGFloat(max(0, sections.count - 1)) * 8
        return max(110, contentHeight + 2 * LibraryErrorRecordCard.contentPadding)
    }

    private func estimatedLogicComparisonHeight(_ groups: [LogicComparisonDraft], width: CGFloat) -> CGFloat {
        var items: [(width: CGFloat, height: CGFloat)] = []
        for group in groups {
            let words = LibraryLogicComparisonLayout.terms(in: group.words)
            if !words.isEmpty {
                items.append(estimatedLogicComparisonGroup(words, maximumWidth: width))
            }
            let relation = group.relation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !relation.isEmpty {
                let size = estimatedTextSize(relation, font: UIFont.systemFont(ofSize: 10.5), width: width)
                items.append((size.width, size.height))
            }
        }
        guard !items.isEmpty else { return 0 }

        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0
        var rowWidth: CGFloat = 0
        for item in items {
            if rowWidth > 0, rowWidth + 5 + item.width > width {
                totalHeight += rowHeight + 5
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += (rowWidth > 0 ? 5 : 0) + item.width
            rowHeight = max(rowHeight, item.height)
        }
        return totalHeight + rowHeight
    }

    private func estimatedLogicComparisonGroup(_ terms: [String], maximumWidth: CGFloat) -> (width: CGFloat, height: CGFloat) {
        let horizontalPadding: CGFloat = 12
        let verticalPadding: CGFloat = 6
        let itemSpacing: CGFloat = 3
        let font = UIFont.systemFont(ofSize: 11, weight: .medium)
        let naturalSizes = terms.map { estimatedTextSize($0, font: font, width: nil) }
        let naturalContentWidth = naturalSizes.reduce(0) { $0 + $1.width }
            + CGFloat(max(0, terms.count - 1)) * (0.75 + itemSpacing * 2)
        let groupWidth = min(maximumWidth, naturalContentWidth + horizontalPadding)
        let contentWidth = max(1, groupWidth - horizontalPadding)

        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0
        var rowWidth: CGFloat = 0
        for (index, size) in naturalSizes.enumerated() {
            let wordSize = size.width > contentWidth
                ? estimatedTextSize(terms[index], font: font, width: contentWidth)
                : size
            if rowWidth > 0, rowWidth + itemSpacing + 0.75 + itemSpacing + wordSize.width > contentWidth {
                totalHeight += rowHeight + 2
                rowWidth = 0
                rowHeight = 0
            } else if rowWidth > 0 {
                rowWidth += itemSpacing + 0.75 + itemSpacing
            }
            rowWidth += wordSize.width
            rowHeight = max(rowHeight, wordSize.height)
        }
        return (groupWidth, totalHeight + rowHeight + verticalPadding)
    }

    private func estimatedTextSize(_ text: String, font: UIFont, width: CGFloat?) -> CGSize {
        let natural = (text as NSString).size(withAttributes: [.font: font])
        guard let width, width.isFinite, width > 0, natural.width > width else {
            return CGSize(width: natural.width, height: max(font.lineHeight, natural.height))
        }
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return CGSize(width: width, height: max(font.lineHeight, ceil(rect.height)))
    }

    private func estimatedFieldHeight(_ text: String, width: CGFloat, fontSize: CGFloat) -> CGFloat {
        CGFloat(estimatedLineCount(text, width: width, fontSize: fontSize, limit: nil)) * 15
    }

    private func estimatedTagLineHeight(label: String, values: [String], width: CGFloat) -> CGFloat {
        let labelWidth = CGFloat(label.count + 1) * 12
        let contentWidth = max(1, width - labelWidth - 5)
        var rows = 1
        var rowWidth: CGFloat = 0
        for value in values {
            let itemWidth = CGFloat(value.count) * 11 + 14
            if rowWidth > 0, rowWidth + 5 + itemWidth > contentWidth {
                rows += 1
                rowWidth = itemWidth
            } else {
                rowWidth += (rowWidth > 0 ? 5 : 0) + itemWidth
            }
        }
        return CGFloat(rows) * 19
    }

    private func estimatedStackedTagLineHeight(
        label: String,
        values: [String],
        width: CGFloat,
        fontSize: CGFloat,
        verticalPadding: CGFloat
    ) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let labelWidth = CGFloat(label.count + 1) * 12
        let textWidth = max(1, width - labelWidth - 5 - 14)
        let rows = values.reduce(CGFloat(0)) { total, value in
            let lineCount = estimatedLineCount(value, width: textWidth, fontSize: fontSize, limit: nil)
            return total + CGFloat(lineCount) * fontSize * 1.35 + verticalPadding
        }
        return rows + CGFloat(max(0, values.count - 1)) * 5
    }

    private func estimatedLineCount(_ text: String, width: CGFloat, fontSize: CGFloat, limit: Int?) -> Int {
        let charactersPerLine = max(1, Int(floor(width / fontSize)))
        let lineCount = max(1, Int(ceil(Double(text.count) / Double(charactersPerLine))))
        return limit.map { min($0, lineCount) } ?? lineCount
    }

    private func splitTags(_ value: String) -> [String] {
        value.split(whereSeparator: { "、,，".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private struct LibraryCardPressStyle: ButtonStyle {
    let animated: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(animated && configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

private struct LibrarySwipeDeleteCard<Content: View>: View {
    private let revealWidth: CGFloat = 58
    let onDelete: () -> Void
    let content: Content
    @State private var offset: CGFloat = 0

    init(onDelete: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.onDelete = onDelete
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { offset = 0 }
                onDelete()
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: visibleRevealWidth)
                    .frame(maxHeight: .infinity)
                    .background(visibleRevealWidth > 0 ? AppTheme.danger : .clear, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(visibleRevealWidth > 0)

            content
                .offset(x: offset)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            offset = min(0, max(-revealWidth, value.translation.width))
                        }
                        .onEnded { value in
                            let shouldOpen = value.predictedEndTranslation.width < -34 || value.translation.width < -30
                            withAnimation(.spring(duration: 0.22, bounce: 0.05)) { offset = shouldOpen ? -revealWidth : 0 }
                        }
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    private var visibleRevealWidth: CGFloat { min(revealWidth, max(0, -offset)) }
}
