import SwiftData
import SwiftUI

struct RichTextWrongQuestionLinkPicker: View {
    private enum Mode: Hashable { case select, paste }
    private enum Field: Hashable { case search, paste }

    private struct Candidate: Identifiable {
        let link: RichTextWrongQuestionLink
        let detail: String
        let searchText: String
        var id: String { link.id }

        init(record: StoredRecord) {
            let index = record.indexPayload != nil || record.payload.count <= 192 * 1024
                ? record.indexObject ?? [:]
                : [:]
            let title = Self.plain((index["question"] as? String) ?? (index["title"] as? String) ?? "")
            let source = Self.plain((index["questionSource"] as? String) ?? (index["source"] as? String) ?? "")
            let number = (index["questionNumber"] as? String) ?? (index["questionNumber"] as? NSNumber)?.stringValue ?? ""
            let shortTitle = title.isEmpty ? "查看错题" : String(title.prefix(42))
            link = RichTextWrongQuestionLink(id: record.recordID, title: shortTitle)
            detail = [record.subject ?? "", source, number.isEmpty ? "" : "第 \(number) 题"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            searchText = [title, detail, number].joined(separator: " ")
        }

        private static func plain(_ value: String) -> String {
            String(value.prefix(4_096)).replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @FocusState private var focusedField: Field?
    @State private var mode: Mode = .select
    @State private var candidates: [Candidate] = []
    @State private var selectedLinks: [RichTextWrongQuestionLink] = []
    @State private var query = ""
    @State private var pastedLinks = ""
    @State private var pasteError: String?
    @State private var loaded = false
    @State private var loadFailed = false
    let onInsert: ([RichTextWrongQuestionLink]) -> Void

    private var filtered: [Candidate] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return candidates }
        return candidates.filter { candidate in
            terms.allSatisfy { candidate.searchText.localizedCaseInsensitiveContains(String($0)) }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("链接来源", selection: $mode) {
                    Text("选择错题").tag(Mode.select)
                    Text("粘贴链接").tag(Mode.paste)
                }
                .pickerStyle(.segmented)
                if mode == .paste {
                    pasteField
                } else if loadFailed {
                    ContentUnavailableView("暂时无法读取错题", systemImage: "exclamationmark.circle")
                } else if !loaded {
                    ProgressView("正在读取错题…").frame(maxHeight: .infinity)
                } else {
                    selectionList
                }
                Button(mode == .select && !selectedLinks.isEmpty ? "插入 \(selectedLinks.count) 条链接" : "插入链接", action: insert)
                .buttonStyle(NativePrimaryButtonStyle())
                .disabled(mode == .select ? selectedLinks.isEmpty : pastedLinks.isEmpty)
                .accessibilityIdentifier("native-wrong-question-links-confirm")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .navigationTitle("错题链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
            }
        }
        .onChange(of: mode) { _, _ in focusedField = nil }
        .task(id: mode) {
            if mode == .select && !loaded { await loadCandidates() }
        }
    }

    private var pasteField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("每行粘贴一条错题链接").font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
            TextEditor(text: $pastedLinks)
                .focused($focusedField, equals: .paste)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .frame(height: 105)
                .padding(7)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                .accessibilityLabel("错题链接")
                .accessibilityIdentifier("native-wrong-question-links-paste")
                .onChange(of: pastedLinks) { previous, text in
                    if text.utf8.prefix(NativeRichTextLinkInput.maximumPasteBytes + 1).count > NativeRichTextLinkInput.maximumPasteBytes {
                        pastedLinks = previous
                        pasteError = "链接内容过长，请分批粘贴。"
                    } else if previous.utf8.prefix(NativeRichTextLinkInput.maximumPasteBytes + 1).count
                        <= NativeRichTextLinkInput.maximumPasteBytes {
                        pasteError = nil
                    }
                }
            if let pasteError {
                Text(pasteError).font(AppTheme.auxiliaryFont).foregroundStyle(AppTheme.warning)
            }
            Spacer(minLength: 0)
        }
    }

    private func insert() {
        if mode == .select {
            guard !selectedLinks.isEmpty else { return }
            focusedField = nil
            onInsert(selectedLinks)
            return
        }
        guard let ids = NativeRichTextLinkInput.wrongQuestionIDs(pastedLinks) else {
            pasteError = "请每行粘贴一条 App 错题链接，每批最多 \(NativeRichTextLinkInput.maximumWrongQuestionLinks) 条。"
            return
        }
        let descriptor = FetchDescriptor<StoredRecord>(
            predicate: #Predicate { $0.collection == "errors" && ids.contains($0.recordID) },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse), SortDescriptor(\.compoundID)]
        )
        do {
            let links = try modelContext.fetch(descriptor).map { Candidate(record: $0).link }
            let byID = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let chosen = ids.compactMap { byID[$0] }
            guard chosen.count == ids.count else {
                pasteError = "有链接找不到对应错题，请核对后重试。"
                return
            }
            focusedField = nil
            onInsert(chosen)
        } catch {
            pasteError = "暂时无法核对错题链接，请重试。"
        }
    }

    private func loadCandidates() async {
        var descriptor = FetchDescriptor<StoredRecord>(
            predicate: #Predicate { $0.collection == "errors" },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse), SortDescriptor(\.compoundID)]
        )
        let pageSize = 48
        descriptor.fetchLimit = pageSize
        loadFailed = false
        var results: [Candidate] = []
        var seen: Set<String> = []
        var offset = 0
        do {
            while true {
                await Task.yield()
                guard !Task.isCancelled else { return }
                descriptor.fetchOffset = offset
                let page = try modelContext.fetch(descriptor)
                for record in page where seen.insert(record.recordID).inserted {
                    results.append(Candidate(record: record))
                }
                if page.count < pageSize { break }
                offset += page.count
            }
            candidates = results
            loaded = true
        } catch { loadFailed = true }
    }

    private var selectionList: some View {
        let results = filtered
        return VStack(spacing: 6) {
            TextField("搜索题干、来源或题号", text: $query)
                .modifier(NativeDirectionalTextFieldNavigation())
                .focused($focusedField, equals: .search)
                .padding(10)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                .accessibilityIdentifier("native-wrong-question-links-search")
            if results.isEmpty {
                ContentUnavailableView("没有匹配的错题", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { candidate in
                            let selected = selectedLinks.contains { $0.id == candidate.id }
                            Button {
                                if selected { selectedLinks.removeAll { $0.id == candidate.id } }
                                else { selectedLinks.append(candidate.link) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.link.title).lineLimit(2).foregroundStyle(.primary)
                                        if !candidate.detail.isEmpty {
                                            Text(candidate.detail).font(AppTheme.auxiliaryFont).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? AppTheme.accent : Color.secondary)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

struct RichTextWebLinkPicker: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isEditing: Bool
    @State private var address = ""
    @State private var hasInvalidAddress = false
    let onInsert: (URL) -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("https://example.com", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isEditing)
                    .onSubmit(insert)
                    .onChange(of: address) { _, _ in hasInvalidAddress = false }
                    .padding(12)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                    .accessibilityLabel("链接地址")
                    .accessibilityIdentifier("native-web-link-address")
                if hasInvalidAddress {
                    Text("请输入完整的链接地址。")
                        .font(AppTheme.auxiliaryFont)
                        .foregroundStyle(AppTheme.warning)
                }
                Spacer(minLength: 0)
                Button("添加", action: insert)
                    .buttonStyle(NativePrimaryButtonStyle())
                    .disabled(address.isEmpty)
                    .accessibilityIdentifier("native-web-link-confirm")
            }
            .padding(16)
            .navigationTitle("添加链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func insert() {
        guard let url = NativeRichTextLinkInput.url(address) else {
            hasInvalidAddress = true
            return
        }
        isEditing = false
        onInsert(url)
    }
}
