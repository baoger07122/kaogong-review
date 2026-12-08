import SwiftData
import SwiftUI

struct RichTextWrongQuestionLinkPicker: View {
    private enum Mode: Hashable { case select, paste }

    private struct Candidate: Identifiable {
        let link: RichTextWrongQuestionLink
        let detail: String
        let searchText: String
        var id: String { link.id }

        init(record: StoredRecord) {
            let index = record.indexObject ?? [:]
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
            value.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var mode: Mode = .select
    @State private var candidates: [Candidate] = []
    @State private var selectedIDs: [String] = []
    @State private var query = ""
    @State private var pastedLinks = ""
    @State private var loading = true
    @State private var loadFailed = false
    let onInsert: ([RichTextWrongQuestionLink]) -> Void

    private var filtered: [Candidate] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return candidates }
        return candidates.filter { candidate in
            terms.allSatisfy { candidate.searchText.localizedCaseInsensitiveContains(String($0)) }
        }
    }

    private var pastedIDs: [String] {
        pastedLinks.split(whereSeparator: \.isWhitespace).compactMap {
            URL(string: String($0)).flatMap(NativeRichTextWrongQuestionURL.recordID(from:))
        }
    }

    private var chosen: [RichTextWrongQuestionLink] {
        let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0.link) })
        if mode == .select { return selectedIDs.compactMap { byID[$0] } }
        let ids = pastedIDs
        guard ids.count == pastedLinks.split(whereSeparator: \.isWhitespace).count,
              ids.allSatisfy({ byID[$0] != nil }) else { return [] }
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }.compactMap { byID[$0] }
    }

    var body: some View {
        let chosen = chosen
        NavigationStack {
            VStack(spacing: 12) {
                Picker("链接来源", selection: $mode) {
                    Text("选择错题").tag(Mode.select)
                    Text("粘贴链接").tag(Mode.paste)
                }
                .pickerStyle(.segmented)
                if loading {
                    ProgressView("正在读取错题…").frame(maxHeight: .infinity)
                } else if loadFailed {
                    ContentUnavailableView("暂时无法读取错题", systemImage: "exclamationmark.circle")
                } else if mode == .select {
                    selectionList
                } else {
                    TextField("每行粘贴一条错题链接", text: $pastedLinks, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(3...5)
                        .padding(12)
                        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                    if !pastedLinks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, chosen.isEmpty {
                        Text("请粘贴此 App 中仍存在的错题链接。")
                            .font(AppTheme.auxiliaryFont)
                            .foregroundStyle(AppTheme.warning)
                    }
                    Spacer(minLength: 0)
                }
                Button(chosen.isEmpty ? "插入链接" : "插入 \(chosen.count) 条链接") {
                    onInsert(chosen)
                }
                .buttonStyle(NativePrimaryButtonStyle())
                .disabled(chosen.isEmpty)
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
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            let descriptor = FetchDescriptor<StoredRecord>(
                predicate: #Predicate { $0.collection == "errors" },
                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
            )
            do { candidates = try modelContext.fetch(descriptor).map { Candidate(record: $0) } }
            catch { loadFailed = true }
            loading = false
        }
    }

    private var selectionList: some View {
        let results = filtered
        return VStack(spacing: 6) {
            TextField("搜索题干、来源或题号", text: $query)
                .modifier(NativeDirectionalTextFieldNavigation())
                .padding(10)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                .accessibilityIdentifier("native-wrong-question-links-search")
            if results.isEmpty {
                ContentUnavailableView("没有匹配的错题", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { candidate in
                            let selected = selectedIDs.contains(candidate.id)
                            Button {
                                if selected { selectedIDs.removeAll { $0 == candidate.id } }
                                else { selectedIDs.append(candidate.id) }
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
