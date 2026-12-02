import SwiftUI

struct LibraryNoteDetailView: View {
    let record: StoredRecord
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    @State private var showDelete = false

    private var object: [String: Any] { record.jsonObject ?? [:] }
    private var title: String {
        ["title", "name", "text"].compactMap { object[$0] as? String }.first(where: { !$0.isEmpty }) ?? "未命名笔记"
    }
    private var content: String {
        ["content", "note", "analysis"].compactMap { object[$0] as? String }.first ?? ""
    }
    private var subject: String { record.subject ?? (object["subject"] as? String ?? "") }
    private var module: String { record.module ?? (object["module"] as? String ?? "") }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title)
                        .font(.system(size: 24, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    detailLine("科目", subject)
                    detailLine("模块", module)
                    if content.isEmpty {
                        Text("暂无正文")
                            .font(AppTheme.noteBodyFont)
                            .foregroundStyle(.tertiary)
                    } else {
                        NativeRichTextDisplay(html: content, minHeight: 80, tableAppearance: .libraryContent)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.white)

            if showDelete {
                NativeDeleteDialog(
                    title: "删除笔记",
                    message: "删除后无法在 App 内恢复。",
                    onDelete: { showDelete = false; onDelete?() },
                    onCancel: { showDelete = false }
                )
            }
        }
        .navigationTitle("笔记详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onEdit != nil || onDelete != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let onEdit { Button(action: onEdit) { Label("编辑笔记", systemImage: "pencil") } }
                        if onDelete != nil {
                            Button(role: .destructive) { showDelete = true } label: { Label("删除笔记", systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis") }
                }
                .documentToolbarBackground()
            }
        }
    }

    private func detailChip(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(AppTheme.accent.opacity(0.08), in: Capsule())
    }

    @ViewBuilder private func detailLine(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                Text("\(label)：").font(.system(size: 13, weight: .medium))
                Text(value).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func detailTags(_ label: String, _ values: [String]) -> some View {
        if !values.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                Text("\(label)：").font(.system(size: 13, weight: .medium)).padding(.top, 4)
                NativeTagFlow(spacing: 5) {
                    ForEach(values, id: \.self) { detailChip($0) }
                }
            }
        }
    }

    private func splitTags(_ value: String) -> [String] {
        value.split(whereSeparator: { "、,，".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
