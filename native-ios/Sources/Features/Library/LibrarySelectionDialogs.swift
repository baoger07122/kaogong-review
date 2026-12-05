import SwiftData
import SwiftUI

private struct LibraryKnowledgePointOrderTarget: Identifiable {
    let subject: String
    let module: String
    let typeID: String?
    let groupID: String?
    var category: LibraryKnowledgePointGroupCategory = .knowledgePoint
    var id: String { "\(subject)|\(module)|\(typeID ?? "legacy")|\(groupID ?? "ungrouped")|\(category.rawValue)" }
}

private struct LibraryKnowledgePointAddTarget: Identifiable {
    let id = UUID()
    let name: String
    let subject: String
    let module: String
    let typeID: String?
    var kind: ManagedTagKind = .knowledgePoint
}

private struct LibraryKnowledgePointAddDestinationPopover: View {
    let target: LibraryKnowledgePointAddTarget
    let groups: [LibraryKnowledgePointGroup]
    let onCreate: (String?) -> String?
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedGroupID: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新增\(target.kind.displayTitle)")
                .font(.system(size: 14, weight: .semibold))
            Text("名称：\(target.name)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            ScrollView {
                VStack(spacing: 0) {
                    destinationRow(title: "通用（不分组）", groupID: nil)
                    ForEach(groups) { group in
                        destinationRow(title: group.name, groupID: group.id)
                    }
                }
            }
            .frame(maxHeight: 264)

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button("取消") {
                    onCancel()
                    dismiss()
                }
                .buttonStyle(NativeSecondaryButtonStyle())
                Button("确认") {
                    if let error = onCreate(selectedGroupID) {
                        errorMessage = error
                    } else {
                        onCancel()
                        dismiss()
                    }
                }
                .buttonStyle(NativePrimaryButtonStyle())
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { selectedGroupID = nil }
    }

    private func destinationRow(title: String, groupID: String?) -> some View {
        Button { selectedGroupID = groupID } label: {
            HStack(spacing: 8) {
                Image(systemName: selectedGroupID == groupID ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selectedGroupID == groupID ? AppTheme.accent : Color.secondary)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LibraryKnowledgePointSearchInput<Chips: View>: View {
    @Binding var text: String
    let onSubmit: () -> Void
    let chips: Chips

    init(
        text: Binding<String>,
        onSubmit: @escaping () -> Void,
        @ViewBuilder chips: () -> Chips
    ) {
        _text = text
        self.onSubmit = onSubmit
        self.chips = chips()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                chips
                searchField
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)

            VStack(alignment: .leading, spacing: 4) {
                chips
                    .frame(maxWidth: .infinity, alignment: .leading)
                searchField
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    private var searchField: some View {
        TextField("搜索或新增考点", text: $text)
            .modifier(NativeDirectionalTextFieldNavigation())
            .font(.system(size: 14))
            .textFieldStyle(.plain)
            .frame(minWidth: 88, minHeight: 28)
            .layoutPriority(1)
            .onSubmit(onSubmit)
    }
}

private struct LibrarySelectedTagSearchInput: View {
    @Binding var text: String
    let references: [LibraryKnowledgePointReference]
    let placeholder: String
    let onRemove: (LibraryKnowledgePointReference) -> Void
    let accessibilityTitle: (LibraryKnowledgePointReference) -> String
    let onSubmit: () -> Void
    let canManage: (LibraryKnowledgePointReference) -> Bool
    let onRename: (LibraryKnowledgePointReference) -> Void
    let onDelete: (LibraryKnowledgePointReference) -> Void
    var isStarred: (LibraryKnowledgePointReference) -> Bool = { _ in false }
    var onToggleStar: ((LibraryKnowledgePointReference) -> Void)? = nil

    var body: some View {
        SelectedTagSearchFlow(spacing: 6) {
            ForEach(references) { reference in
                let starred = isStarred(reference)
                Button { onRemove(reference) } label: {
                    HStack(spacing: LibraryTagStarIcon.spacing) {
                        if starred { LibraryTagStarIcon() }
                        Text(reference.name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.accent.opacity(0.82))
                            .frame(width: 14, height: 18)
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 28, alignment: .leading)
                    .background(AppTheme.accent.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移除已选标签：\(accessibilityTitle(reference))")
                .accessibilityValue(starred ? "已加星标" : "")
                .contextMenu {
                    if canManage(reference) {
                        if let onToggleStar {
                            Button { onToggleStar(reference) } label: {
                                Label(starred ? "取消星标" : "加星标", systemImage: starred ? "star.slash" : "star")
                            }
                        }
                        Button { onRename(reference) } label: { Label("重命名", systemImage: "pencil") }
                        Button(role: .destructive) { onDelete(reference) } label: { Label("删除", systemImage: "trash") }
                    }
                }
            }
            TextField(placeholder, text: $text)
                .modifier(NativeDirectionalTextFieldNavigation())
                .font(.system(size: 14, weight: .regular))
                .textFieldStyle(.plain)
                .frame(minWidth: 88, minHeight: 28)
                .layoutPriority(1)
                .onSubmit(onSubmit)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SelectedTagSearchFlow: Layout {
    let spacing: CGFloat

    private struct Placement {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        let result = layout(subviews, width: width)
        return CGSize(width: width, height: max(28, result.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(subviews, width: max(1, bounds.width))
        for placement in result.placements {
            subviews[placement.index].place(
                at: CGPoint(x: bounds.minX + placement.origin.x, y: bounds.minY + placement.origin.y),
                proposal: ProposedViewSize(placement.size)
            )
        }
    }

    private func layout(_ subviews: Subviews, width: CGFloat) -> (placements: [Placement], height: CGFloat) {
        var placements: [Placement] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let lastIndex = subviews.count - 1

        for index in subviews.indices {
            let view = subviews[index]
            let remaining = max(1, width - x)
            var size: CGSize
            if index == lastIndex {
                if x > 0, remaining < 88 {
                    y += rowHeight + spacing
                    x = 0
                    rowHeight = 0
                }
                let fieldWidth = max(88, width - x)
                size = view.sizeThatFits(ProposedViewSize(width: fieldWidth, height: nil))
                size.width = min(fieldWidth, max(88, size.width))
            } else {
                size = view.sizeThatFits(.unspecified)
                if size.width > width {
                    size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                }
                if x > 0, x + size.width > width {
                    y += rowHeight + spacing
                    x = 0
                    rowHeight = 0
                    if size.width > width {
                        size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                    }
                }
                size.width = min(width, size.width)
            }

            placements.append(Placement(index: index, origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (placements, y + rowHeight)
    }
}

private struct LibraryKnowledgePointGroupMoveTarget: Identifiable {
    let requestID = UUID()
    let reference: LibraryKnowledgePointReference
    let subject: String
    let module: String
    let typeID: String?
    let groups: [LibraryKnowledgePointGroup]
    var category: LibraryKnowledgePointGroupCategory = .knowledgePoint
    var id: UUID { requestID }
}

private struct LibraryKnowledgePointGroupMoveDialog: ViewModifier {
    @Binding var target: LibraryKnowledgePointGroupMoveTarget?
    let onMove: (LibraryKnowledgePointGroupMoveTarget, String?) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "修改分组",
            isPresented: Binding(
                get: { target != nil },
                set: { if !$0 { target = nil } }
            ),
            titleVisibility: .visible
        ) {
            let category = target?.category ?? .knowledgePoint
            Button(category == .knowledgePoint ? LibraryKnowledgePointGroupPolicy.generalGroupName : "通用（不分组）") {
                move(to: nil)
            }
            ForEach(target?.groups ?? []) { group in
                Button(LibraryKnowledgePointGroupPolicy.displayName(for: group, category: category)) {
                    move(to: group.id)
                }
            }
            Button("取消", role: .cancel) { target = nil }
        } message: {
            if let target { Text("将“\(target.reference.name)”移动到：") }
        }
    }

    private func move(to groupID: String?) {
        guard let target else { return }
        onMove(target, groupID)
        self.target = nil
    }
}

private enum LibraryKnowledgePointGroupMover {
    static func assign(
        _ target: LibraryKnowledgePointGroupMoveTarget,
        to groupID: String?,
        records: [StoredRecord],
        context: ModelContext
    ) -> String? {
        let name = target.reference.name
        let names: [String]
        if target.category == .mistakeTag {
            names = LibraryMistakeTagRepository.tags(
                subject: target.subject, module: target.module, typeID: target.typeID, records: records
            )
        } else if let typeID = target.typeID {
            names = VerbalReasoningKnowledgePointRepository.tags(
                module: target.module, typeID: typeID, records: records, subject: target.subject
            )
        } else {
            names = TagLibraryRepository.tags(kind: .knowledgePoint, module: target.module, records: records)
        }
        guard names.contains(name) else { return "考点目录已变化，分组未修改。请重新打开后再试。" }
        let groups = LibraryKnowledgePointGroupRepository.groups(
            subject: target.subject, module: target.module, typeID: target.typeID,
            category: target.category, records: records
        )
        guard groupID == nil || groups.contains(where: { $0.id == groupID }) else {
            return "目标分组已变化，考点未移动。请重新打开后再试。"
        }
        if LibraryKnowledgePointGroupRepository.groupID(
            for: name, subject: target.subject, module: target.module, typeID: target.typeID,
            category: target.category, records: records
        ) == groupID { return nil }
        do {
            try LibraryKnowledgePointGroupRepository.assign(
                name, to: groupID, subject: target.subject, module: target.module,
                typeID: target.typeID, category: target.category, records: records, context: context
            )
            return nil
        } catch {
            return "移动考点失败，请重试。"
        }
    }
}

/// Reuses the app's centered editor dialog, rather than embedding choices in the form.
private func knowledgePointEmptyState(query: String, names: [String]) -> some View {
    let text: String
    if query.isEmpty {
        text = "此分组暂无考点"
    } else if names.contains(query) {
        text = "同名考点已存在于其他分组"
    } else {
        text = "此分组没有匹配的考点"
    }
    return Text(text)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
}

struct LibraryTagSelectionDialog: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var records: [StoredRecord]
    let kind: ManagedTagKind
    let module: String
    var subject: String = ""
    @Binding var selection: String
    let onClose: () -> Void
    var selectionValues: Binding<[String]>? = nil
    var selectionReferences: Binding<[LibraryKnowledgePointReference]>? = nil
    var onTagMutation: ((LibraryTagMutationResult) -> Void)? = nil
    var titleOverride: String? = nil
    var maximumOverride: Int? = nil
    @State private var selected: [String] = []
    @State private var search = ""
    @State private var message: String?
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?
    @State private var selectedGroupID: String?
    @State private var showsOrder = false
    @State private var groupMoveTarget: LibraryKnowledgePointGroupMoveTarget?

    private var maximum: Int { maximumOverride ?? (kind == .knowledgePoint ? 3 : 1) }
    private var names: [String] {
        var values = TagLibraryRepository.tags(kind: kind, module: module, records: records)
        for value in selected where !values.contains(value) { values.append(value) }
        return values
    }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var knowledgePointGroups: [LibraryKnowledgePointGroup] {
        kind == .knowledgePoint
            ? LibraryKnowledgePointGroupRepository.groups(subject: subject, module: module, records: records)
            : []
    }

    var body: some View {
        NativeEditorDialog(title: "选择\(titleOverride ?? kind.displayTitle)", canSave: selected.count <= maximum,
            actionTitle: "确定", onClose: onClose, onSave: {
                selection = orderedSelected.joined(separator: "、")
                selectionValues?.wrappedValue = orderedSelected
                updateSelectionReferences(orderedSelected)
                onClose()
            }, preferredSize: kind == .knowledgePoint ? CGSize(width: 420, height: 468) : nil,
            spacing: kind == .knowledgePoint ? 8 : 16) {
            if kind == .knowledgePoint {
                VStack(alignment: .leading, spacing: 8) {
                    Text("当前范围 · \(SubjectDefinition.moduleTitle(module, subject: subject))")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(height: 20, alignment: .leading)
                    searchAndAdd
                    LibraryKnowledgePointGroupBar(
                        groups: knowledgePointGroups, selectedID: selectedGroupID, includesGeneral: true
                    ) {
                        selectedGroupID = $0
                        message = nil
                    }
                    ScrollView(.vertical, showsIndicators: false) { knowledgePointTagContents }
                        .frame(maxHeight: .infinity)
                        .scrollDismissesKeyboard(.interactively)
                    HStack {
                        Text("已选 \(selected.count) 项").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        if !selected.isEmpty {
                            Button("清空") { selected = [] }.font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent)
                        }
                    }.frame(height: 18)
                    if let message { Text(message).font(.system(size: 11)).foregroundStyle(AppTheme.danger) }
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    searchAndAdd
                    HStack {
                        Text("已选 \(selected.count)/\(maximum) · 长按标签可重命名或删除")
                        Spacer()
                        Button("清空选择") { selected = [] }
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                    ScrollView {
                        NativeTagFlow {
                            ForEach(names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { name in
                                Button { toggle(name) } label: {
                                    HStack(spacing: 4) {
                                        Text(name)
                                        if selected.contains(name) { Image(systemName: "checkmark") }
                                    }
                                    .font(.system(size: 12))
                                    .foregroundStyle(selected.contains(name) ? AppTheme.accent : Color.primary)
                                    .padding(.horizontal, 10).padding(.vertical, 9)
                                    .background(selected.contains(name) ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("重命名") { renaming = name; newName = name }
                                    Button("删除标签", role: .destructive) { deleting = name }
                                }
                            }
                        }
                    }.frame(maxHeight: 260)
                    if let message { Text(message).font(.system(size: 11)).foregroundStyle(AppTheme.danger) }
                }
            }
        }
        .onAppear {
            if let selectionReferences {
                selected = LibraryKnowledgePointReferencePolicy.displayNames(from: selectionReferences.wrappedValue.filter {
                    $0.module == module || $0.module == nil
                })
            } else {
                selected = selectionValues?.wrappedValue ?? split(selection)
            }
            selectedGroupID = nil
        }
        .alert("重命名标签", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("标签名称", text: $newName)
                .modifier(NativeDirectionalTextFieldNavigation())
            Button("保存") { renameTag() }
            Button("取消", role: .cancel) { renaming = nil }
        } message: { Text("同模块内已有记录的该标签会同步更新。") }
        .alert("删除标签？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("删除", role: .destructive) { deleteTag() }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { Text("将从标签库及同模块已有记录中移除此标签，不删除题目。") }
        .sheet(isPresented: $showsOrder) {
            KnowledgePointOrderView(subject: subject, module: module, groupID: selectedGroupID)
        }
        .modifier(LibraryKnowledgePointGroupMoveDialog(target: $groupMoveTarget) { target, groupID in
            if let error = LibraryKnowledgePointGroupMover.assign(target, to: groupID, records: records, context: modelContext) {
                message = error
            }
        })
    }

    private func split(_ value: String) -> [String] {
        guard !value.isEmpty else { return [] }
        guard maximum > 1 else { return [value] }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if names.contains(trimmed) { return [trimmed] }
        let pieces = value.split(whereSeparator: { "、,，".contains($0) }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return pieces.count > 1 && pieces.allSatisfy(names.contains) ? pieces : [trimmed]
    }

    @ViewBuilder private var selectedTagChips: some View {
        if kind == .knowledgePoint, !selected.isEmpty {
            let stars = LibraryTagStarRepository.stars(in: records)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(selected, id: \.self) { name in
                        let reference = LibraryKnowledgePointReference(module: module, name: name)
                        let starred = stars.contains(legacyKnowledgePointStar(reference))
                        Button {
                            selected.removeAll { $0 == name }
                        } label: {
                            HStack(spacing: 5) {
                                if starred { LibraryTagStarIcon() }
                                Text(name).lineLimit(1)
                                Image(systemName: "xmark.circle.fill").font(.system(size: 10, weight: .medium))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(AppTheme.accent.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除已选考点：\(name)")
                        .accessibilityValue(starred ? "已加星标" : "")
                        .contextMenu {
                            if names.contains(name) {
                                Button { toggleLegacyKnowledgePointStar(reference) } label: {
                                    Label(starred ? "取消星标" : "加星标", systemImage: starred ? "star.slash" : "star")
                                }
                                Button { renaming = name; newName = name } label: { Label("重命名", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = name } label: { Label("删除", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
            .frame(minWidth: 72, maxWidth: .infinity, minHeight: 28, maxHeight: 28)
        }
    }
    private var orderedSelected: [String] {
        guard kind == .knowledgePoint else { return selected }
        return names.filter { selected.contains($0) }
    }

    private func updateSelectionReferences(_ values: [String]) {
        guard kind == .knowledgePoint, let selectionReferences else { return }
        let existing = selectionReferences.wrappedValue
        let retained = existing.filter { reference in
            if reference.module == module { return false }
            if reference.module == nil { return !values.contains(reference.name) }
            return true
        }
        let selectedReferences = values.map { name in
            existing.first(where: {
                $0.name == name && ($0.module == module || $0.module == nil)
            }) ?? LibraryKnowledgePointReference(module: module, name: name)
        }
        selectionReferences.wrappedValue = LibraryKnowledgePointReferencePolicy.uniqueReferences(
            retained + selectedReferences
        )
    }

    private var searchAndAdd: some View {
        HStack(spacing: 8) {
            if kind == .knowledgePoint {
                LibraryKnowledgePointSearchInput(text: $search, onSubmit: beginAddTag) {
                    selectedTagChips
                }
            } else {
                TextField("搜索或输入新\(titleOverride ?? kind.displayTitle)", text: $search)
                    .textFieldStyle(NativeTextFieldStyle())
                    .onSubmit(addTag)
            }
            Button("新增", action: beginAddTag)
                .font(.system(size: 12, weight: .semibold))
                .disabled(query.isEmpty || names.contains(query))
        }
    }

    @ViewBuilder
    private var knowledgePointTagContents: some View {
        let visibleNames = LibraryKnowledgePointGroupRepository.names(
            in: selectedGroupID, allNames: names, subject: subject, module: module,
            records: records, matching: query
        )
        if visibleNames.isEmpty {
            knowledgePointEmptyState(query: query, names: names)
        } else {
            knowledgePointTagCollection(visibleNames, groupID: selectedGroupID)
        }
    }

    private func knowledgePointTagCollection(_ values: [String], groupID: String?) -> some View {
        let stars = LibraryTagStarRepository.stars(in: records)
        let items = values.map { name in
            let reference = LibraryKnowledgePointReference(module: module, name: name)
            return LibraryKnowledgePointTagItem(
                reference: reference,
                title: name,
                isSelected: selected.contains(name),
                isStarred: stars.contains(legacyKnowledgePointStar(reference))
            )
        }
        return LibraryKnowledgePointTagCollection(
            items: items,
            allowsReordering: query.isEmpty,
            onToggle: { toggle($0.name) },
            onReorder: { references in
                do {
                    try TagLibraryRepository.reorderKnowledgePoints(
                        references.map(\.name), module: module, groupID: groupID, subject: subject,
                        records: records, context: modelContext
                    )
                    return true
                } catch {
                    message = "排序未保存"
                    return false
                }
            },
            onRename: { renaming = $0.name; newName = $0.name },
            onMoveGroup: { reference in
                let targetModule = reference.module ?? module
                groupMoveTarget = LibraryKnowledgePointGroupMoveTarget(
                    reference: reference,
                    subject: subject,
                    module: targetModule,
                    typeID: nil,
                    groups: LibraryKnowledgePointGroupRepository.groups(
                        subject: subject, module: targetModule, records: records
                    )
                )
            },
            onDelete: { deleting = $0.name },
            onAdjustOrder: { _ in showsOrder = true },
            onToggleStar: toggleLegacyKnowledgePointStar
        )
        .id("tag-picker|\(module)|\(groupID ?? "ungrouped")|\(query.isEmpty ? "browse" : "search")")
    }

    private func legacyKnowledgePointStar(_ reference: LibraryKnowledgePointReference) -> LibraryTagStar {
        LibraryTagStar(kind: .knowledgePoint, subject: subject, currentModule: module, reference: reference)
    }

    private func toggleLegacyKnowledgePointStar(_ reference: LibraryKnowledgePointReference) {
        guard names.contains(reference.name) else { return }
        do { try LibraryTagStarRepository.toggle(legacyKnowledgePointStar(reference), in: modelContext) }
        catch { message = "星标未保存，请重试" }
    }

    private func toggle(_ name: String) {
        message = nil
        if selected.contains(name) { selected.removeAll { $0 == name } }
        else if maximum == 1 { selected = [name] }
        else if selected.count < maximum { selected.append(name) }
        else { message = "最多选择 \(maximum) 个\(titleOverride ?? kind.displayTitle)" }
    }

    private func beginAddTag() {
        guard kind == .knowledgePoint else { addTag(); return }
        let value = query
        guard !value.isEmpty, !names.contains(value) else { return }
        guard selectedGroupID == nil || knowledgePointGroups.contains(where: { $0.id == selectedGroupID }) else {
            message = "目标分组已变化，请重新选择。"
            return
        }
        do {
            try TagLibraryRepository.add(
                value, kind: .knowledgePoint, module: module, records: records,
                context: modelContext, knowledgePointGroupID: selectedGroupID, subject: subject
            )
            toggle(value)
            search = ""
        } catch {
            message = "考点保存失败，请重试。"
        }
    }

    private func addTag() {
        guard kind != .knowledgePoint else { beginAddTag(); return }
        let value = query
        guard !value.isEmpty, !names.contains(value) else { return }
        do {
            try TagLibraryRepository.add(
                value, kind: kind, module: module, records: records, context: modelContext, subject: subject
            )
            toggle(value)
            search = ""
        } catch { message = "标签保存失败，请重试" }
    }
    private func renameTag() {
        guard let old = renaming else { return }
        let value = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != old, !names.contains(value) else {
            message = "名称不能为空或与其他标签重复"; return
        }
        do {
            let result = try TagLibraryRepository.rename(old, to: value, kind: kind, module: module, subject: subject, records: records, context: modelContext)
            onTagMutation?(result)
            selected = selected.map { $0 == old ? value : $0 }
            selectionValues?.wrappedValue = selected
            selection = selected.joined(separator: "、")
            renaming = nil
        } catch { message = "重命名失败，请重试" }
    }
    private func deleteTag() {
        guard let name = deleting else { return }
        do {
            let result = try TagLibraryRepository.delete(name, kind: kind, module: module, subject: subject, records: records, context: modelContext)
            onTagMutation?(result)
            selected.removeAll { $0 == name }
            selectionValues?.wrappedValue = selected
            selection = selected.joined(separator: "、")
            deleting = nil
        } catch { message = "删除失败，请重试" }
    }
}

struct QuantityQuestionTypeSelectionDialog: View {
    @Query private var records: [StoredRecord]
    @Binding var selection: String
    let onClose: () -> Void

    private var questionTypes: [String] { QuantityQuestionTypeRepository.types(records: records) }

    var body: some View {
        NativeEditorDialog(
            title: "选择题型",
            canSave: true,
            actionTitle: "完成",
            onClose: onClose,
            onSave: onClose
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("题型")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                if questionTypes.isEmpty {
                    Text("暂无题型，请先前往设置 → 题型管理中新增。")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(.secondary)
                } else {
                    NativeTagFlow(spacing: 7) {
                        ForEach(questionTypes, id: \.self) { type in
                            Button {
                                selection = selection == type ? "" : type
                                onClose()
                            } label: {
                                HStack(spacing: 4) {
                                    Text(type)
                                    if selection == type { Image(systemName: "checkmark") }
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(selection == type ? AppTheme.accent : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(
                                    selection == type ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !selection.isEmpty {
                    Button("清除题型") { selection = ""; onClose() }
                        .font(AppTheme.auxiliaryFont.weight(.semibold))
                        .foregroundStyle(AppTheme.danger)
                }
            }
        }
    }
}

struct QuantityKnowledgePointSelectionDialog: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var records: [StoredRecord]
    let currentType: String
    @Binding var selection: String
    let onClose: () -> Void
    var selectionValues: Binding<[String]>? = nil
    var selectionReferences: Binding<[LibraryKnowledgePointReference]>? = nil
    var onTagMutation: ((LibraryTagMutationResult) -> Void)? = nil

    @State private var selected: [LibraryKnowledgePointReference] = []
    @State private var browsingType = ""
    @State private var showsCrossType = false
    @State private var search = ""
    @State private var message: String?
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?
    @State private var selectedGroupID: String?
    @State private var managingType: String?
    @State private var orderTarget: LibraryKnowledgePointOrderTarget?
    @State private var groupMoveTarget: LibraryKnowledgePointGroupMoveTarget?

    private var activeType: String { browsingType.isEmpty ? currentType : browsingType }
    private var questionTypes: [String] { QuantityQuestionTypeRepository.types(records: records) }
    private var names: [String] {
        TagLibraryRepository.tags(kind: .knowledgePoint, module: activeType, records: records)
    }
    private var allKnownNames: Set<String> {
        Set((questionTypes + [currentType]).flatMap {
            TagLibraryRepository.tags(kind: .knowledgePoint, module: $0, records: records)
        })
    }
    private var groups: [LibraryKnowledgePointGroup] {
        LibraryKnowledgePointGroupRepository.groups(subject: "数量关系", module: activeType, records: records)
    }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchableNames: [String] {
        selected.reduce(into: names) { values, reference in
            if (reference.module ?? currentType) == activeType, !values.contains(reference.name) {
                values.append(reference.name)
            }
        }
    }

    var body: some View {
        NativeEditorDialog(
            title: "选择考点",
            canSave: true,
            actionTitle: "确定",
            onClose: onClose,
            onSave: {
                selectionReferences?.wrappedValue = orderedSelected
                selectionValues?.wrappedValue = LibraryKnowledgePointReferencePolicy.displayNames(from: orderedSelected)
                selection = LibraryKnowledgePointReferencePolicy.displayNames(from: orderedSelected).joined(separator: "、")
                onClose()
            },
            preferredSize: CGSize(width: 420, height: 468),
            spacing: 8
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(showsCrossType ? "跨题型 · \(typeTitle(activeType))" : "当前题型 · \(typeTitle(currentType))")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button(showsCrossType ? "返回当前题型" : "＋ 跨题型选择") {
                        if showsCrossType {
                            showsCrossType = false
                            browsingType = currentType
                        } else {
                            showsCrossType = true
                            browsingType = questionTypes.first(where: { $0 != currentType }) ?? currentType
                        }
                        search = ""
                    }
                    .font(.system(size: 11, weight: .semibold))
                }

                if showsCrossType {
                    NativeTagFlow(spacing: 6) {
                        ForEach(questionTypes.filter { $0 != currentType }, id: \.self) { type in
                            Button { browsingType = type; search = "" } label: {
                                Text(type).font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(activeType == type ? AppTheme.accent : Color.primary)
                                    .padding(.horizontal, 9).frame(height: 28)
                                    .background(activeType == type ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 8) {
                    let stars = LibraryTagStarRepository.stars(in: records)
                    LibrarySelectedTagSearchInput(
                        text: $search,
                        references: selected,
                        placeholder: "搜索或新增考点",
                        onRemove: { reference in selected.removeAll { $0 == reference } },
                        accessibilityTitle: { reference in
                            "题型 \(typeTitle(reference.module ?? currentType)) · 考点 \(reference.name)"
                        },
                        onSubmit: submitSearch,
                        canManage: { reference in
                            TagLibraryRepository.tags(kind: .knowledgePoint, module: reference.module ?? currentType, records: records)
                                .contains(reference.name)
                        },
                        onRename: beginRename,
                        onDelete: beginDelete,
                        isStarred: { stars.contains(knowledgePointStar(for: $0)) },
                        onToggleStar: toggleKnowledgePointStar
                    )
                    let exactMatch = LibraryTagPickerSearch.exactMatch(query, in: searchableNames)
                    Button(exactMatch == nil ? "新增" : "选中") {
                        if let exactMatch { selectSearchResult(exactMatch) }
                        else { beginAddTag() }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .disabled(query.isEmpty)
                }

                LibraryKnowledgePointGroupBar(groups: groups, selectedID: selectedGroupID, includesGeneral: true) {
                    selectedGroupID = $0
                    message = nil
                }
                ScrollView(.vertical, showsIndicators: false) { groupedTagContents }
                    .frame(maxHeight: .infinity)
                    .scrollDismissesKeyboard(.interactively)
                HStack {
                    Text("已选 \(selected.count) 项").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    if !selected.isEmpty {
                        Button("清空") { selected = [] }.font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(height: 18)
                if let message { Text(message).font(.system(size: 11)).foregroundStyle(AppTheme.danger) }
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            selected = selectionReferences?.wrappedValue
                ?? (selectionValues?.wrappedValue ?? parseSelection(selection)).map {
                    LibraryKnowledgePointReference(module: currentType.isEmpty ? nil : currentType, name: $0)
                }
            browsingType = currentType
            selectedGroupID = nil
        }
        .onChange(of: browsingType) { _, _ in selectedGroupID = nil }
        .alert("重命名考点", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("考点名称", text: $newName)
                .modifier(NativeDirectionalTextFieldNavigation())
            Button("保存") { renameTag() }
            Button("取消", role: .cancel) { renaming = nil }
        } message: { Text("当前题型已有记录中的该考点会同步更新。") }
        .alert("删除考点？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("删除", role: .destructive) { deleteTag() }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { Text("将从考点库及当前题型已有记录中移除此考点，不删除题目。") }
        .sheet(item: $orderTarget) { target in
            KnowledgePointOrderView(subject: target.subject, module: target.module, groupID: target.groupID)
        }
        .modifier(LibraryKnowledgePointGroupMoveDialog(target: $groupMoveTarget) { target, groupID in
            if let error = LibraryKnowledgePointGroupMover.assign(target, to: groupID, records: records, context: modelContext) {
                message = error
            }
        })
    }

    private func parseSelection(_ value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if allKnownNames.contains(trimmed) { return [trimmed] }
        let pieces = value.split(whereSeparator: { "、,，".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard pieces.count > 1,
              pieces.allSatisfy({ !$0.isEmpty && allKnownNames.contains($0) }),
              Set(pieces).count == pieces.count else { return [trimmed] }
        return pieces
    }

    @ViewBuilder
    private var selectedTagChips: some View {
        if !selected.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(selected) { reference in
                        Button { selected.removeAll { $0 == reference } } label: {
                            HStack(spacing: 5) {
                                Text(reference.module == currentType ? reference.name : "\(reference.module ?? "旧题型") · \(reference.name)").lineLimit(1)
                                Image(systemName: "xmark.circle.fill").font(.system(size: 10, weight: .medium))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(AppTheme.accent.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除已选考点：\(reference.module ?? "旧题型") · \(reference.name)")
                    }
                }
            }
            .frame(minWidth: 72, maxWidth: .infinity, minHeight: 28, maxHeight: 28)
        }
    }

    private func toggle(_ reference: LibraryKnowledgePointReference) {
        if selected.contains(reference) { selected.removeAll { $0 == reference } }
        else { selected.append(reference) }
    }

    private func typeTitle(_ type: String) -> String {
        type.isEmpty ? LibraryQuantityTypeSelectionPolicy.unclassifiedTitle : type
    }

    private func knowledgePointStar(for reference: LibraryKnowledgePointReference) -> LibraryTagStar {
        LibraryTagStar(kind: .knowledgePoint, subject: "数量关系", currentModule: currentType, reference: reference)
    }

    private func toggleKnowledgePointStar(_ reference: LibraryKnowledgePointReference) {
        guard TagLibraryRepository.tags(
            kind: .knowledgePoint, module: reference.module ?? currentType, records: records
        ).contains(reference.name) else { return }
        do { try LibraryTagStarRepository.toggle(knowledgePointStar(for: reference), in: modelContext) }
        catch { message = "星标未保存，请重试" }
    }

    private func tagReference(for name: String) -> LibraryKnowledgePointReference {
        selected.first { ($0.module ?? currentType) == activeType && $0.name == name }
            ?? LibraryKnowledgePointReference(module: activeType.isEmpty ? nil : activeType, name: name)
    }

    @ViewBuilder
    private var groupedTagContents: some View {
        let visibleNames = query.isEmpty
            ? LibraryKnowledgePointGroupRepository.names(
                in: selectedGroupID, allNames: names, subject: "数量关系", module: activeType, records: records
            )
            : LibraryTagPickerSearch.matches(query, in: searchableNames)
        if visibleNames.isEmpty {
            knowledgePointEmptyState(query: query, names: names)
        } else {
            tagCollection(visibleNames, groupID: query.isEmpty ? selectedGroupID : nil)
        }
    }

    private func tagCollection(_ values: [String], groupID: String?) -> some View {
        let stars = LibraryTagStarRepository.stars(in: records)
        let items = values.map { name in
            let reference = tagReference(for: name)
            return LibraryKnowledgePointTagItem(
                reference: reference,
                title: name,
                isSelected: selected.contains(reference),
                allowsManagement: names.contains(name),
                isStarred: stars.contains(knowledgePointStar(for: reference))
            )
        }
        return LibraryKnowledgePointTagCollection(
            items: items,
            allowsReordering: query.isEmpty,
            onToggle: toggle,
            onReorder: { references in
                do {
                    try TagLibraryRepository.reorderKnowledgePoints(
                        references.map(\.name), module: activeType, groupID: groupID, subject: "数量关系",
                        records: records, context: modelContext
                    )
                    return true
                } catch {
                    message = "排序未保存"
                    return false
                }
            },
            onRename: beginRename,
            onMoveGroup: { reference in
                let targetModule = reference.module ?? activeType
                groupMoveTarget = LibraryKnowledgePointGroupMoveTarget(
                    reference: reference,
                    subject: "数量关系",
                    module: targetModule,
                    typeID: nil,
                    groups: LibraryKnowledgePointGroupRepository.groups(
                        subject: "数量关系", module: targetModule, records: records
                    )
                )
            },
            onDelete: beginDelete,
            onAdjustOrder: { _ in
                orderTarget = LibraryKnowledgePointOrderTarget(
                    subject: "数量关系", module: activeType, typeID: nil, groupID: groupID
                )
            },
            onToggleStar: toggleKnowledgePointStar
        )
        .id("quantity-picker|\(activeType)|\(groupID ?? "ungrouped")|\(query.isEmpty ? "browse" : "search")")
    }

    private func beginRename(_ reference: LibraryKnowledgePointReference) {
        managingType = reference.module ?? currentType
        renaming = reference.name
        newName = reference.name
    }

    private func beginDelete(_ reference: LibraryKnowledgePointReference) {
        managingType = reference.module ?? currentType
        deleting = reference.name
    }

    private var orderedSelected: [LibraryKnowledgePointReference] {
        let currentNames = TagLibraryRepository.tags(kind: .knowledgePoint, module: activeType, records: records)
        let current = currentNames.compactMap { name in
            selected.first(where: { $0.module == activeType && $0.name == name })
        }
        return current + selected.filter { $0.module != activeType || !currentNames.contains($0.name) }
    }

    private func submitSearch() {
        if let match = LibraryTagPickerSearch.matches(query, in: searchableNames).first {
            selectSearchResult(match)
        } else {
            beginAddTag()
        }
    }

    private func selectSearchResult(_ name: String) {
        let reference = tagReference(for: name)
        if !selected.contains(reference) { selected.append(reference) }
        search = ""
        message = nil
    }

    private func beginAddTag() {
        let value = query
        guard !value.isEmpty, LibraryTagPickerSearch.exactMatch(value, in: searchableNames) == nil else { return }
        guard selectedGroupID == nil || groups.contains(where: { $0.id == selectedGroupID }) else {
            message = "目标分组已变化，请重新选择。"
            return
        }
        do {
            try TagLibraryRepository.add(
                value, kind: .knowledgePoint, module: activeType, records: records,
                context: modelContext, knowledgePointGroupID: selectedGroupID, subject: "数量关系"
            )
            selectSearchResult(value)
        } catch {
            message = "考点保存失败，请重试。"
        }
    }

    private func renameTag() {
        guard let old = renaming else { return }
        let targetType = managingType ?? activeType
        let targetNames = TagLibraryRepository.tags(kind: .knowledgePoint, module: targetType, records: records)
        let value = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != old, !targetNames.contains(value) else {
            message = "名称不能为空或与其他考点重复"
            return
        }
        do {
            let result = try TagLibraryRepository.rename(old, to: value, kind: .knowledgePoint, module: targetType, subject: "数量关系", records: records, context: modelContext)
            onTagMutation?(result)
            updateReferences(module: targetType, oldName: old, newName: value)
            renaming = nil
            managingType = nil
        } catch { message = "重命名失败，请重试" }
    }

    private func deleteTag() {
        guard let name = deleting else { return }
        let targetType = managingType ?? activeType
        do {
            let result = try TagLibraryRepository.delete(name, kind: .knowledgePoint, module: targetType, subject: "数量关系", records: records, context: modelContext)
            onTagMutation?(result)
            updateReferences(module: targetType, oldName: name, newName: nil)
            deleting = nil
            managingType = nil
        } catch { message = "删除失败，请重试" }
    }

    private func updateReferences(module: String, oldName: String, newName: String?) {
        let bound = selectionReferences?.wrappedValue
            ?? (selectionValues?.wrappedValue ?? parseSelection(selection)).map {
                LibraryKnowledgePointReference(module: currentType.isEmpty ? nil : currentType, name: $0)
            }
        func updating(_ references: [LibraryKnowledgePointReference]) -> [LibraryKnowledgePointReference] {
            updateManagedTagReferences(
                references, currentModule: currentType, module: module, typeID: nil, oldName: oldName, newName: newName
            )
        }
        selected = updating(selected)
        let updated = updating(bound)
        guard updated != bound else { return }
        let names = LibraryKnowledgePointReferencePolicy.displayNames(from: updated)
        selectionReferences?.wrappedValue = updated
        selectionValues?.wrappedValue = names
        selection = names.joined(separator: "、")
    }

}

struct VerbalReasoningKnowledgePointSelectionDialog: View {
    private static let legacyTypeSelection = "__legacy_verbal_knowledge_points__"
    @Environment(\.modelContext) private var modelContext
    @Query private var records: [StoredRecord]
    var subject: String = "言语理解"
    let currentModule: String
    let currentTypeID: String?
    var tagKind: ManagedTagKind = .knowledgePoint
    @Binding var selection: [LibraryKnowledgePointReference]
    @Binding var legacyDisplaySelection: String
    let onClose: () -> Void
    var onTagMutation: ((LibraryTagMutationResult) -> Void)? = nil
    var onCommit: (([LibraryKnowledgePointReference]) -> String?)? = nil

    @State private var selected: [LibraryKnowledgePointReference] = []
    @State private var browsingTypeSelection = ""
    @State private var showsCrossType = false
    @State private var search = ""
    @State private var message: String?
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?
    @State private var selectedGroupID: String?
    @State private var managingReference: LibraryKnowledgePointReference?
    @State private var orderTarget: LibraryKnowledgePointOrderTarget?
    @State private var addDestinationTarget: LibraryKnowledgePointAddTarget?
    @State private var groupMoveTarget: LibraryKnowledgePointGroupMoveTarget?

    private var typeLabel: String { subject == "资料分析" ? "错误类型" : "题型" }
    private var groupCategory: LibraryKnowledgePointGroupCategory {
        tagKind.groupCategory ?? .knowledgePoint
    }
    private var isQuantityScope: Bool { subject == "数量关系" }
    private var isAnalysisScope: Bool { subject == SubjectDefinition.dataAnalysisSubject }
    private var currentCatalogModule: String {
        if isAnalysisScope { return LibraryTagScopeMigration.dataAnalysisModule }
        let module = currentModule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard module.isEmpty, !isQuantityScope else { return module }
        return SubjectDefinition.all.first(where: { $0.name == subject })?.modules.first ?? subject
    }

    private var activeModule: String {
        if isQuantityScope { return activeTypeID ?? currentCatalogModule }
        return currentCatalogModule
    }
    private var canAddInScope: Bool { isQuantityScope || !activeModule.isEmpty }
    private var activeCatalogTypeID: String? { isQuantityScope ? nil : activeTypeID }
    private var isLegacyScope: Bool { !isQuantityScope && activeTypeID == nil }
    private var deletedTypeLabel: String { "\(typeLabel)已删除" }
    private var types: [LibraryErrorType] {
        if isQuantityScope {
            var values = QuantityQuestionTypeRepository.types(records: records)
            if !currentModule.isEmpty, !values.contains(currentModule) { values.insert(currentModule, at: 0) }
            return values.map {
                LibraryErrorType(id: $0, name: $0, module: $0)
            }
        }
        guard let typeSubject = LibraryErrorTypeSubject(rawValue: subject) else { return [] }
        let entries = LibraryErrorTypeRepository.types(for: typeSubject, records: records)
        return typeSubject == .dataAnalysis ? entries : entries.filter { $0.isAvailable(in: currentCatalogModule) }
    }
    private var activeTypeID: String? {
        guard !browsingTypeSelection.isEmpty, browsingTypeSelection != Self.legacyTypeSelection else { return nil }
        if isAnalysisScope, !types.contains(where: { $0.id == browsingTypeSelection }) { return nil }
        return browsingTypeSelection
    }
    private var activeTypeName: String {
        guard let activeTypeID else { return "未分类" }
        return types.first(where: { $0.id == activeTypeID })?.name ?? deletedTypeLabel
    }
    private var currentTypeTitle: String {
        if isQuantityScope {
            let title = currentModule.isEmpty ? LibraryQuantityTypeSelectionPolicy.unclassifiedTitle : currentModule
            return "当前题型 · \(title)"
        }
        guard let currentScopeID else {
            if isAnalysisScope { return "当前\(typeLabel) · 未分类" }
            return tagKind == .mistakeTag ? "当前\(typeLabel) · 未分类" : "\(typeLabel)未设置"
        }
        let name = types.first(where: { $0.id == currentScopeID })?.name ?? deletedTypeLabel
        return "当前\(typeLabel) · \(name)"
    }
    private var names: [String] {
        catalogNames(module: activeModule, typeID: activeCatalogTypeID)
    }

    private func catalogNames(module: String, typeID: String?) -> [String] {
        if tagKind == .mistakeTag {
            return LibraryMistakeTagRepository.tags(
                subject: subject, module: module, typeID: typeID, records: records
            )
        }
        guard let typeID else {
            return TagLibraryRepository.tags(kind: .knowledgePoint, module: module, records: records)
        }
        return VerbalReasoningKnowledgePointRepository.tags(
            module: module,
            typeID: typeID,
            records: records,
            subject: subject
        )
    }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchableNames: [String] {
        selected.reduce(into: names) { values, reference in
            if (reference.module ?? currentCatalogModule) == activeModule,
               reference.typeID == activeCatalogTypeID, !values.contains(reference.name) {
                values.append(reference.name)
            }
        }
    }
    private var groups: [LibraryKnowledgePointGroup] {
        LibraryKnowledgePointGroupRepository.groups(
            subject: subject, module: activeModule, typeID: activeCatalogTypeID,
            category: tagKind.groupCategory ?? .knowledgePoint, records: records
        )
    }
    private var browsableTypes: [LibraryErrorType] {
        var options = types.filter { $0.id != currentScopeID }
        if isAnalysisScope, currentScopeID != nil,
           !catalogNames(module: currentCatalogModule, typeID: nil).isEmpty {
            options.append(LibraryErrorType(id: Self.legacyTypeSelection, name: "未分类"))
        }
        return options
    }
    private var currentScopeID: String? {
        if isQuantityScope { return currentModule }
        if isAnalysisScope, !types.contains(where: { $0.id == currentTypeID }) { return nil }
        return currentTypeID
    }

    var body: some View {
        NativeEditorDialog(
            title: "选择\(tagKind.displayTitle)",
            canSave: true,
            actionTitle: "确定",
            onClose: onClose,
            onSave: commitSelection,
            preferredSize: CGSize(width: 420, height: 468),
            spacing: 8
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(showsCrossType
                         ? "跨\(typeLabel) · \(activeTypeName)"
                         : currentTypeTitle)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if showsCrossType || !browsableTypes.isEmpty {
                        Button(showsCrossType
                               ? (currentScopeID == nil
                                  ? (isQuantityScope ? "返回当前题型" : "返回未分类")
                                  : "返回当前\(typeLabel)")
                               : (currentScopeID == nil
                                  ? (isQuantityScope ? "＋ 跨题型选择" : "选择\(typeLabel)")
                                  : "＋ 跨\(typeLabel)选择")) {
                        if showsCrossType {
                            showsCrossType = false
                            browsingTypeSelection = currentScopeID ?? Self.legacyTypeSelection
                        } else {
                            showsCrossType = true
                            browsingTypeSelection = browsableTypes.first?.id ?? Self.legacyTypeSelection
                        }
                        search = ""
                    }
                    .font(.system(size: 11, weight: .semibold))
                    }
                }

                if showsCrossType {
                    NativeTagFlow(spacing: 6) {
                        ForEach(browsableTypes) { type in
                            Button {
                                browsingTypeSelection = type.id
                                search = ""
                            } label: {
                                Text(type.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(browsingTypeSelection == type.id ? AppTheme.accent : Color.primary)
                                    .padding(.horizontal, 9).frame(height: 28)
                                    .background(
                                        browsingTypeSelection == type.id ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if browsableTypes.isEmpty {
                        Text("暂无可切换的\(typeLabel)。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }

                searchBar

                if tagKind == .knowledgePoint || !groups.isEmpty {
                    LibraryKnowledgePointGroupBar(
                        groups: groups, selectedID: selectedGroupID, includesGeneral: tagKind == .knowledgePoint
                    ) {
                        selectedGroupID = $0
                        message = nil
                    }
                }
                ScrollView {
                    if !query.isEmpty {
                        searchResults
                    } else if tagKind == .knowledgePoint {
                        knowledgePointTagContents
                    } else {
                        mistakeTagContents
                    }
                }
                .frame(maxHeight: .infinity)
                .scrollDismissesKeyboard(.interactively)
                HStack {
                    Text("已选 \(selected.count) 项").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    if !selected.isEmpty {
                        Button("清空") { selected = [] }.font(.system(size: 12, weight: .medium)).foregroundStyle(AppTheme.accent)
                    }
                }.frame(height: 18)
                if let message { Text(message).font(.system(size: 11)).foregroundStyle(AppTheme.danger) }
            }
            .frame(maxHeight: .infinity)
        }
        .onAppear {
            if isAnalysisScope {
                selected = LibraryTagScopeMigration.normalizeAnalysisReferences(selection, validTypeIDs: Set(types.map(\.id)))
            } else {
                selected = LibraryKnowledgePointReferencePolicy.uniqueReferences(selection)
            }
            browsingTypeSelection = currentScopeID ?? Self.legacyTypeSelection
            selectedGroupID = tagKind == .knowledgePoint ? nil : groups.first?.id
        }
        .onChange(of: browsingTypeSelection) { _, _ in selectedGroupID = tagKind == .knowledgePoint ? nil : groups.first?.id }
        .sheet(item: $orderTarget) { target in
            KnowledgePointOrderView(
                subject: target.subject, module: target.module, typeID: target.typeID,
                groupID: target.groupID, category: target.category
            )
        }
        .modifier(LibraryKnowledgePointGroupMoveDialog(target: $groupMoveTarget) { target, groupID in
            if let error = LibraryKnowledgePointGroupMover.assign(target, to: groupID, records: records, context: modelContext) {
                message = error
            }
        })
        .alert("重命名\(tagKind.displayTitle)", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("\(tagKind.displayTitle)名称", text: $newName).modifier(NativeDirectionalTextFieldNavigation())
            Button("保存") { renameTag() }
            Button("取消", role: .cancel) { renaming = nil }
        } message: { Text("引用该标签的错题会同步更新。") }
        .alert("删除\(tagKind.displayTitle)？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("删除", role: .destructive) { deleteTag() }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { Text("将从\(tagKind.displayTitle)库移除此标签，并解除错题上的关联。") }
    }

    private var searchBar: some View {
        let exactMatch = LibraryTagPickerSearch.exactMatch(query, in: searchableNames)
        let stars = LibraryTagStarRepository.stars(in: records)
        return HStack(spacing: 8) {
            LibrarySelectedTagSearchInput(
                text: $search,
                references: selected,
                placeholder: "搜索或新增\(tagKind.displayTitle)",
                onRemove: { reference in selected.removeAll { $0 == reference } },
                accessibilityTitle: selectedAccessibilityTitle,
                onSubmit: submitSearch,
                canManage: { reference in
                    catalogNames(module: reference.module ?? currentCatalogModule, typeID: reference.typeID).contains(reference.name)
                },
                onRename: beginRename,
                onDelete: beginDelete,
                isStarred: { stars.contains(tagStar(for: $0)) },
                onToggleStar: toggleTagStar
            )
            Button(exactMatch == nil ? "新增" : "选中") {
                if let exactMatch { selectSearchResult(exactMatch) }
                else { beginAddTag(asksForDestination: true) }
            }
            .font(.system(size: 12, weight: .semibold))
            .disabled(query.isEmpty || (exactMatch == nil && !canAddInScope))
            .popover(item: $addDestinationTarget, arrowEdge: .top) { target in
                LibraryKnowledgePointAddDestinationPopover(
                    target: target,
                    groups: LibraryKnowledgePointGroupRepository.groups(
                        subject: target.subject, module: target.module, typeID: target.typeID,
                        category: target.kind.groupCategory ?? .knowledgePoint, records: records
                    ),
                    onCreate: { groupID in createKnowledgePoint(target, groupID: groupID) },
                    onCancel: { addDestinationTarget = nil }
                )
                .presentationCompactAdaptation(.popover)
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        let matches = LibraryTagPickerSearch.matches(query, in: searchableNames)
        if matches.isEmpty {
            Text("没有匹配的\(tagKind.displayTitle)").font(.system(size: 12)).foregroundStyle(.secondary)
        } else {
            tagCollection(matches, groupID: nil, typeID: activeCatalogTypeID)
        }
    }

    private func selectedAccessibilityTitle(for reference: LibraryKnowledgePointReference) -> String {
        if isQuantityScope {
            let module = reference.module ?? currentModule
            let title = module.isEmpty ? LibraryQuantityTypeSelectionPolicy.unclassifiedTitle : module
            return "题型 \(title) · \(tagKind.displayTitle) \(reference.name)"
        }
        if subject != SubjectDefinition.dataAnalysisSubject,
           let sourceModule = reference.module, sourceModule != currentCatalogModule {
            let origin: String
            if let typeID = reference.typeID {
                let sourceTypes = LibraryErrorTypeSubject(rawValue: subject).map {
                    LibraryErrorTypeRepository.types(for: $0, records: records)
                } ?? []
                origin = sourceTypes.first(where: { $0.module == sourceModule && $0.id == typeID })?.name
                    ?? deletedTypeLabel
            } else {
                origin = "未分类"
            }
            return "\(sourceModule) · \(origin) · \(tagKind.displayTitle) \(reference.name)"
        }
        guard let typeID = reference.typeID else {
            return "未分类 · \(tagKind.displayTitle) \(reference.name)"
        }
        let typeName = types.first(where: { $0.id == typeID })?.name ?? deletedTypeLabel
        return "\(typeName) · \(tagKind.displayTitle) \(reference.name)"
    }

    private func tagCollection(_ values: [String], groupID: String?, typeID: String?) -> some View {
        let libraryNames = catalogNames(module: activeModule, typeID: typeID)
        let stars = LibraryTagStarRepository.stars(in: records)
        let items = values.map { name in
            let reference = tagReference(for: name, typeID: typeID)
            return LibraryKnowledgePointTagItem(
                reference: reference,
                title: name,
                isSelected: selected.contains(reference),
                allowsManagement: libraryNames.contains(name),
                isStarred: stars.contains(tagStar(for: reference))
            )
        }
        return LibraryKnowledgePointTagCollection(
            items: items,
            allowsReordering: query.isEmpty && values.allSatisfy(libraryNames.contains),
            onToggle: toggle,
            onReorder: { references in
                do {
                    if tagKind == .mistakeTag {
                        try LibraryMistakeTagRepository.reorder(
                            references.map(\.name), subject: subject, module: activeModule,
                            typeID: typeID, groupID: groupID, records: records, context: modelContext
                        )
                    } else if let typeID {
                        try VerbalReasoningKnowledgePointRepository.reorder(
                            references.map(\.name), module: activeModule, typeID: typeID,
                            records: records, context: modelContext, groupID: groupID, subject: subject
                        )
                    } else {
                        try TagLibraryRepository.reorderKnowledgePoints(
                            references.map(\.name), module: activeModule, groupID: groupID, subject: subject,
                            records: records, context: modelContext
                        )
                    }
                    return true
                } catch {
                    message = "排序未保存"
                    return false
                }
            },
            onRename: beginRename,
            onMoveGroup: { reference in
                beginGroupMove(reference, module: reference.module ?? activeModule, typeID: reference.typeID)
            },
            onDelete: beginDelete,
            onAdjustOrder: { reference in
                orderTarget = LibraryKnowledgePointOrderTarget(
                    subject: subject,
                    module: reference.module ?? activeModule,
                    typeID: reference.typeID,
                    groupID: groupID,
                    category: groupCategory
                )
            },
            onToggleStar: toggleTagStar
        )
        .id("typed-picker|\(subject)|\(activeModule)|\(typeID ?? "legacy")|\(groupID ?? "ungrouped")|\(query.isEmpty ? "browse" : "search")")
    }

    private func tagStar(for reference: LibraryKnowledgePointReference) -> LibraryTagStar {
        LibraryTagStar(kind: tagKind, subject: subject, currentModule: currentCatalogModule, reference: reference)
    }

    private func toggleTagStar(_ reference: LibraryKnowledgePointReference) {
        guard catalogNames(
            module: reference.module ?? currentCatalogModule, typeID: reference.typeID
        ).contains(reference.name) else { return }
        do { try LibraryTagStarRepository.toggle(tagStar(for: reference), in: modelContext) }
        catch { message = "星标未保存，请重试" }
    }

    private func beginRename(_ reference: LibraryKnowledgePointReference) {
        managingReference = reference
        renaming = reference.name
        newName = reference.name
    }

    private func beginDelete(_ reference: LibraryKnowledgePointReference) {
        managingReference = reference
        deleting = reference.name
    }

    @ViewBuilder
    private var knowledgePointTagContents: some View {
        let scopeNames = names
        let visibleNames = LibraryKnowledgePointGroupRepository.names(
            in: selectedGroupID, allNames: scopeNames, subject: subject,
            module: activeModule, typeID: activeCatalogTypeID, records: records
        )
        if visibleNames.isEmpty {
            knowledgePointEmptyState(query: query, names: scopeNames)
        } else {
            tagCollection(visibleNames, groupID: selectedGroupID, typeID: activeCatalogTypeID)
        }
    }

    @ViewBuilder private var mistakeTagContents: some View {
        let filteredNames = isLegacyScope ? [] : searchableNames
        let legacyNames = isLegacyScope ? searchableNames : []
        VStack(alignment: .leading, spacing: 10) {
            if !filteredNames.isEmpty {
                if groups.isEmpty {
                    tagCollection(filteredNames, groupID: selectedGroupID, typeID: activeCatalogTypeID)
                } else {
                    let groupNames = LibraryKnowledgePointGroupRepository.names(
                        in: selectedGroupID, allNames: names, subject: subject, module: activeModule,
                        typeID: activeCatalogTypeID, category: tagKind.groupCategory ?? .knowledgePoint,
                        records: records
                    )
                    if groupNames.isEmpty {
                        Text("暂无考点").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        tagCollection(groupNames, groupID: selectedGroupID, typeID: activeCatalogTypeID)
                    }
                    let ungrouped = LibraryKnowledgePointGroupRepository.names(
                        in: nil, allNames: names, subject: subject, module: activeModule,
                        typeID: activeCatalogTypeID, category: tagKind.groupCategory ?? .knowledgePoint,
                        records: records
                    )
                    let selectedOnly = filteredNames.filter { !names.contains($0) }
                    let ungroupedAndExisting = Array(Set(ungrouped + selectedOnly)).sorted {
                        let left = names.firstIndex(of: $0) ?? .max
                        let right = names.firstIndex(of: $1) ?? .max
                        return left == right ? $0 < $1 : left < right
                    }
                    if !ungroupedAndExisting.isEmpty {
                        Text("未分组").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        tagCollection(ungroupedAndExisting, groupID: nil, typeID: activeCatalogTypeID)
                    }
                }
            }
            if !legacyNames.isEmpty {
                Text(tagKind == .mistakeTag ? "未分类" : "旧考点")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                legacyTagContents(legacyNames)
            }
        }
    }

    @ViewBuilder
    private func legacyTagContents(_ legacyNames: [String]) -> some View {
        if activeTypeID == nil, !groups.isEmpty {
            let groupedNames = LibraryKnowledgePointGroupRepository.names(
                in: selectedGroupID, allNames: legacyNames, subject: subject, module: activeModule,
                category: groupCategory, records: records
            )
            if groupedNames.isEmpty {
                Text("暂无考点").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                tagCollection(groupedNames, groupID: selectedGroupID, typeID: nil)
            }
            let ungrouped = LibraryKnowledgePointGroupRepository.names(
                in: nil, allNames: legacyNames, subject: subject, module: activeModule,
                category: groupCategory, records: records
            )
            if !ungrouped.isEmpty {
                Text("未分组").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                tagCollection(ungrouped, groupID: nil, typeID: nil)
            }
        } else {
            tagCollection(legacyNames, groupID: nil, typeID: nil)
                .id("verbal-legacy-picker|\(activeModule)")
        }
    }

    private func toggle(_ reference: LibraryKnowledgePointReference) {
        if selected.contains(reference) { selected.removeAll { $0 == reference } }
        else { selected.append(reference) }
    }

    private func beginGroupMove(
        _ reference: LibraryKnowledgePointReference,
        module: String,
        typeID: String?
    ) {
        groupMoveTarget = LibraryKnowledgePointGroupMoveTarget(
            reference: reference,
            subject: subject,
            module: module,
            typeID: typeID,
            groups: LibraryKnowledgePointGroupRepository.groups(
                subject: subject, module: module, typeID: typeID, category: groupCategory, records: records
            ),
            category: groupCategory
        )
    }

    private func commitSelection() {
        let values = LibraryKnowledgePointReferencePolicy.uniqueReferences(selected)
        if let error = onCommit?(values) {
            message = error
            return
        }
        selection = values
        legacyDisplaySelection = LibraryKnowledgePointReferencePolicy.displayNames(from: values).joined(separator: "、")
        onClose()
    }

    private func tagReference(for name: String, typeID: String?) -> LibraryKnowledgePointReference {
        selected.first {
            $0.name == name && $0.typeID == typeID && ($0.module ?? currentCatalogModule) == activeModule
        } ?? LibraryKnowledgePointReference(module: activeModule.isEmpty ? nil : activeModule, typeID: typeID, name: name)
    }

    private func submitSearch() {
        if let match = LibraryTagPickerSearch.matches(query, in: searchableNames).first {
            selectSearchResult(match)
        } else {
            beginAddTag(asksForDestination: false)
        }
    }

    private func selectSearchResult(_ name: String) {
        let reference = tagReference(for: name, typeID: activeCatalogTypeID)
        if !selected.contains(reference) { selected.append(reference) }
        search = ""
        message = nil
    }

    private func beginAddTag(asksForDestination: Bool) {
        guard !query.isEmpty, LibraryTagPickerSearch.exactMatch(query, in: searchableNames) == nil else { return }
        guard canAddInScope else {
            message = "请先选择科目。"
            return
        }
        let target = LibraryKnowledgePointAddTarget(
            name: query, subject: subject, module: activeModule, typeID: activeCatalogTypeID, kind: tagKind
        )
        if tagKind == .mistakeTag, asksForDestination, !groups.isEmpty {
            addDestinationTarget = target
        } else {
            message = createKnowledgePoint(target, groupID: selectedGroupID)
        }
    }

    private func createKnowledgePoint(_ target: LibraryKnowledgePointAddTarget, groupID: String?) -> String? {
        let currentGroups = LibraryKnowledgePointGroupRepository.groups(
            subject: target.subject, module: target.module, typeID: target.typeID,
            category: groupCategory, records: records
        )
        guard groupID == nil || currentGroups.contains(where: { $0.id == groupID }) else {
            return "目标分组已变化，请重新选择。"
        }
        let targetNames: [String]
        if target.kind == .mistakeTag {
            targetNames = LibraryMistakeTagRepository.tags(
                subject: target.subject, module: target.module, typeID: target.typeID, records: records
            )
        } else if let typeID = target.typeID {
            targetNames = VerbalReasoningKnowledgePointRepository.tags(
                module: target.module, typeID: typeID, records: records, subject: target.subject
            )
        } else {
            targetNames = TagLibraryRepository.tags(kind: .knowledgePoint, module: target.module, records: records)
        }
        guard !target.name.isEmpty, LibraryTagPickerSearch.exactMatch(target.name, in: targetNames) == nil else {
            return "该来源中已有同名\(target.kind.displayTitle)。"
        }
        do {
            if target.kind == .mistakeTag {
                try LibraryMistakeTagRepository.add(
                    target.name, subject: target.subject, module: target.module, typeID: target.typeID,
                    groupID: groupID, records: records, context: modelContext
                )
            } else if let typeID = target.typeID {
                try VerbalReasoningKnowledgePointRepository.add(
                    target.name, module: target.module, typeID: typeID, records: records,
                    context: modelContext, groupID: groupID, subject: target.subject
                )
            } else {
                try TagLibraryRepository.add(
                    target.name, kind: .knowledgePoint, module: target.module, records: records,
                    context: modelContext, knowledgePointGroupID: groupID, subject: target.subject
                )
            }
            let reference = LibraryKnowledgePointReference(
                module: target.module.isEmpty ? nil : target.module, typeID: target.typeID, name: target.name
            )
            if !selected.contains(reference) { selected.append(reference) }
            search = ""
            message = nil
            return nil
        } catch {
            return "\(target.kind.displayTitle)保存失败，请重试。"
        }
    }

    private func renameTag() {
        guard let old = renaming else { return }
        let target = managingReference ?? LibraryKnowledgePointReference(module: activeModule, typeID: activeCatalogTypeID, name: old)
        let value = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetModule = target.module ?? currentCatalogModule
        let targetNames = catalogNames(module: targetModule, typeID: target.typeID)
        guard !value.isEmpty, value != old, !targetNames.contains(value) else {
            message = "名称不能为空或与同来源的\(tagKind.displayTitle)重复"
            return
        }
        do {
            let result: LibraryTagMutationResult
            if tagKind == .mistakeTag {
                result = try LibraryMistakeTagRepository.rename(
                    old, to: value, subject: subject, module: targetModule,
                    typeID: target.typeID, records: records, context: modelContext
                )
            } else if let typeID = target.typeID {
                result = try VerbalReasoningKnowledgePointRepository.rename(
                    old, to: value, module: targetModule, typeID: typeID, records: records, context: modelContext,
                    subject: subject
                )
            } else {
                result = try TagLibraryRepository.rename(
                    old, to: value, kind: .knowledgePoint, module: targetModule, subject: subject, records: records, context: modelContext
                )
            }
            onTagMutation?(result)
            updateReferences(for: target, newName: value)
            renaming = nil
            managingReference = nil
        } catch { message = "重命名失败，请重试" }
    }

    private func deleteTag() {
        guard let name = deleting else { return }
        let target = managingReference ?? LibraryKnowledgePointReference(module: activeModule, typeID: activeCatalogTypeID, name: name)
        let targetModule = target.module ?? currentCatalogModule
        do {
            let result: LibraryTagMutationResult
            if tagKind == .mistakeTag {
                result = try LibraryMistakeTagRepository.delete(
                    name, subject: subject, module: targetModule,
                    typeID: target.typeID, records: records, context: modelContext
                )
            } else if let typeID = target.typeID {
                result = try VerbalReasoningKnowledgePointRepository.delete(
                    name, module: targetModule, typeID: typeID, records: records, context: modelContext,
                    subject: subject
                )
            } else {
                result = try TagLibraryRepository.delete(
                    name, kind: .knowledgePoint, module: targetModule, subject: subject, records: records, context: modelContext
                )
            }
            onTagMutation?(result)
            updateReferences(for: target, newName: nil)
            deleting = nil
            managingReference = nil
        } catch { message = "删除失败，请重试" }
    }

    private func updateReferences(for target: LibraryKnowledgePointReference, newName: String?) {
        func updating(_ references: [LibraryKnowledgePointReference]) -> [LibraryKnowledgePointReference] {
            updateManagedTagReferences(
                references, currentModule: currentCatalogModule, module: target.module ?? currentCatalogModule,
                typeID: target.typeID, oldName: target.name, newName: newName
            )
        }
        selected = updating(selected)
        let updated = updating(selection)
        guard updated != selection else { return }
        selection = updated
        legacyDisplaySelection = LibraryKnowledgePointReferencePolicy.displayNames(from: updated).joined(separator: "、")
    }
}

private func updateManagedTagReferences(
    _ references: [LibraryKnowledgePointReference],
    currentModule: String,
    module: String,
    typeID: String?,
    oldName: String,
    newName: String?
) -> [LibraryKnowledgePointReference] {
    LibraryKnowledgePointReferencePolicy.uniqueReferences(references.compactMap { reference in
        guard (reference.module ?? currentModule) == module,
              reference.typeID == typeID, reference.name == oldName else { return reference }
        return newName.map { LibraryKnowledgePointReference(module: module.isEmpty ? nil : module, typeID: typeID, name: $0) }
    })
}

struct LibraryRelationSelectionDialog: View {
    private struct CandidateRevision: Equatable {
        let id: String
        let updatedAt: Date?
    }

    let collection: String
    let candidates: [StoredRecord]
    @Binding var selection: [String]
    let onClose: () -> Void
    var onCreateWord: (() -> Void)? = nil
    var noteScopeTitle: String? = nil
    var outsideNoteScopeIDs: Set<String> = []
    @State private var selected: [String] = []
    @State private var candidateIndex: LibraryRelationCandidateIndex?

    var body: some View {
        NativeEditorDialog(title: dialogTitle,
            canSave: true, actionTitle: "确定", onClose: onClose, onSave: { selection = selected; onClose() },
            preferredSize: collection == "notes" ? CGSize(width: 420, height: 468) : nil) {
            LibraryRelationSelectionContent(
                collection: collection,
                candidateIndex: candidateIndex,
                selected: $selected,
                onCreateWord: onCreateWord,
                noteScopeTitle: noteScopeTitle
            )
        }
        .onAppear { selected = selection }
        .task(id: candidates.map { CandidateRevision(id: $0.compoundID, updatedAt: $0.updatedAt) }) {
            await prepareCandidates()
        }
    }

    @MainActor
    private func prepareCandidates() async {
        let clock = ContinuousClock()
        var deadline = clock.now + .milliseconds(4)
        var rows: [LibraryRelationCandidate] = []
        rows.reserveCapacity(candidates.count)
        for record in candidates {
            guard !Task.isCancelled else { return }
            guard LibraryRelationCandidateScope.includes(
                candidateCollection: record.collection,
                targetCollection: collection
            ) else { continue }

            let snapshot = LibraryRecordSnapshot(record: record)
            rows.append(LibraryRelationCandidate(
                id: record.compoundID,
                recordID: record.recordID,
                title: snapshot.title,
                tags: snapshot.tags.joined(separator: " · "),
                category: snapshot.category,
                questionSource: snapshot.questionSource,
                questionNumber: snapshot.questionNumber,
                searchableText: snapshot.searchableText,
                isOutsideNoteScope: outsideNoteScopeIDs.contains(record.recordID)
            ))
            if clock.now >= deadline {
                // Let the keyboard respond while a large library is indexed.
                do { try await Task.sleep(for: .milliseconds(1)) } catch { return }
                deadline = clock.now + .milliseconds(4)
            }
        }
        guard !Task.isCancelled else { return }
        candidateIndex = LibraryRelationCandidateIndex(rows: rows)
    }

    private var dialogTitle: String {
        switch collection {
        case "exams": "来源套卷"
        case "notes": "关联笔记"
        case "errors": "关联错题"
        default: "关联词语"
        }
    }
}

private struct LibraryRelationCandidateIndex {
    let id = UUID()
    let rows: [LibraryRelationCandidate]
}

private struct LibraryRelationSelectionContent: View {
    private struct SearchRequest: Equatable {
        let indexID: UUID?
        let text: String
        let category: String?
    }

    let collection: String
    let candidateIndex: LibraryRelationCandidateIndex?
    @Binding var selected: [String]
    let onCreateWord: (() -> Void)?
    let noteScopeTitle: String?

    @State private var search = ""
    @State private var wordCategoryFilter: WordCategory?
    @State private var filteredCandidates: [LibraryRelationCandidate]?

    private let wordCategoryFilterOrder: [WordCategory] = [
        .idiomDefinition, .idiomComparison, .wordDefinition, .wordComparison
    ]

    var body: some View {
        let request = SearchRequest(indexID: candidateIndex?.id, text: search, category: wordCategoryFilter?.rawValue)
        VStack(spacing: 8) {
            if let noteScopeTitle {
                Text(noteScopeTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                TextField(collection == "notes" ? "搜索笔记" : "搜索", text: $search)
                    .textFieldStyle(NativeTextFieldStyle())
                if collection == "words", let onCreateWord {
                    Button(action: onCreateWord) {
                        Label("新建", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .background(AppTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            if collection != "notes" { selectionBar }
            if collection == "words" {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(wordCategoryFilterOrder) { category in
                            let isSelected = wordCategoryFilter == category
                            Button {
                                wordCategoryFilter = isSelected ? nil : category
                            } label: {
                                Text(category.shortTitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(isSelected ? AppTheme.accent : Color.primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 31)
                                    .background(
                                        isSelected ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let filteredCandidates {
                        resultRows(filteredCandidates)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
            }
            .contentMargins(.trailing, 8, for: .scrollContent)
            .frame(maxHeight: 320)
            if collection == "notes" { selectionBar }
        }
        .task(id: request) {
            await updateResults(for: request)
        }
    }

    @ViewBuilder
    private func resultRows(_ candidates: [LibraryRelationCandidate]) -> some View {
        let scoped = collection == "notes" ? candidates.filter { !$0.isOutsideNoteScope } : candidates
        ForEach(scoped) { candidate in
            candidateRow(candidate)
        }
        if scoped.isEmpty {
            VStack(spacing: 7) {
                Text(collection == "notes" ? "当前范围没有匹配的笔记" : "暂无符合条件的关联内容")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if collection == "words", let onCreateWord {
                    Button(action: onCreateWord) {
                        Label("直接新建词语", systemImage: "plus.circle")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
            }
            .padding(.vertical, 10)
        }
        if collection == "notes" {
            let previouslyLinked = candidates.filter { $0.isOutsideNoteScope && selected.contains($0.recordID) }
            if !previouslyLinked.isEmpty {
                Text("已关联 · 其他范围")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                ForEach(previouslyLinked) { candidate in
                    candidateRow(candidate)
                }
            }
        }
    }

    private func candidateRow(_ candidate: LibraryRelationCandidate) -> some View {
        let isSelected = selected.contains(candidate.recordID)
        return Button {
            if isSelected { selected.removeAll { $0 == candidate.recordID } }
            else if collection == "exams" { selected = [candidate.recordID] }
            else { selected.append(candidate.recordID) }
        } label: {
            HStack {
                if collection == "notes" {
                    Image(systemName: "doc.text")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if collection == "errors" {
                        Text(errorReferenceLine(candidate))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(candidate.title)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        Text(candidate.title).font(.system(size: 13)).foregroundStyle(.primary).lineLimit(2)
                    }
                    if collection == "words" {
                        Text(candidate.tags)
                            .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(collection == "notes" && !isSelected ? Color.secondary.opacity(0.45) : AppTheme.accent)
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: collection == "notes" ? 40 : 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if collection == "notes" { Divider().allowsHitTesting(false) }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectionBar: some View {
        HStack {
            Text("已选 \(selected.count) \(collection == "notes" ? "篇" : "项")")
                .foregroundStyle(.secondary)
            Spacer()
            Button(collection == "notes" ? "清空" : "清空关联") { selected = [] }
        }
        .font(.system(size: 11))
    }

    @MainActor
    private func updateResults(for request: SearchRequest) async {
        guard let candidateIndex, !Task.isCancelled else { return }
        if request.text.isEmpty, request.category == nil {
            filteredCandidates = candidateIndex.rows
            return
        }

        if !request.text.isEmpty {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        }
        let candidates = candidateIndex.rows
        let search = request.text
        let category = request.category
        let task = Task.detached(priority: .userInitiated) {
            try LibraryRelationCandidate.matching(candidates, search: search, category: category)
        }
        let matches = await withTaskCancellationHandler {
            try? await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, let matches,
              search == self.search, category == wordCategoryFilter?.rawValue else { return }
        filteredCandidates = matches
    }

    private func errorReferenceLine(_ candidate: LibraryRelationCandidate) -> String {
        let source = candidate.questionSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = candidate.questionNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceText = source.isEmpty ? "来源未填写" : source
        let numberText = number.isEmpty
            ? "题号未填写"
            : (number.hasPrefix("第") || number.hasSuffix("题") ? number : "第\(number)题")
        return "\(sourceText) · \(numberText)"
    }

}
