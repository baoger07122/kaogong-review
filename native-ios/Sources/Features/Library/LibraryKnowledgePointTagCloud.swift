import SwiftUI
import UIKit

struct LibraryKnowledgePointTagLayout: Layout {
    static let font = UIFont.systemFont(ofSize: 11, weight: .medium)
    static let horizontalPadding: CGFloat = 6
    static let verticalPadding: CGFloat = 3
    static let minimumTagHeight: CGFloat = 19
    static let rowSpacing: CGFloat = 4

    let points: [String]
    var starredPoints: Set<String> = []

    private var visiblePoints: [String] {
        points.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let values = visiblePoints
        let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let width = max(1, proposedWidth ?? max(240, values.map {
            Self.idealWidth(for: $0, isStarred: starredPoints.contains($0))
        }.max() ?? 0))
        let sizes = values.map { metrics(for: $0, availableWidth: width) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: Self.stackedHeight(sizes))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = visiblePoints.map { metrics(for: $0, availableWidth: max(1, bounds.width)) }
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() where sizes.indices.contains(index) {
            let size = sizes[index]
            subview.place(
                at: CGPoint(x: bounds.minX, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            y += size.height + Self.rowSpacing
        }
    }

    static func estimatedHeight(
        for points: [String], width: CGFloat, starredPoints: Set<String> = [], firstTagTrailingSpace: CGFloat = 0
    ) -> CGFloat {
        let layout = LibraryKnowledgePointTagLayout(points: points, starredPoints: starredPoints)
        let sizes = layout.visiblePoints.enumerated().map { index, point in
            let available = width - (index == 0 ? firstTagTrailingSpace : 0)
            return layout.metrics(for: point, availableWidth: max(1, available))
        }
        return stackedHeight(sizes)
    }

    static func idealWidth(for text: String, isStarred: Bool) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + horizontalInsets(isStarred: isStarred)
    }

    static func minimumWrappingWidth(isStarred: Bool) -> CGFloat {
        font.pointSize * 3 + horizontalInsets(isStarred: isStarred)
    }

    private static func horizontalInsets(isStarred: Bool) -> CGFloat {
        horizontalPadding * 2 + (isStarred ? LibraryTagStarIcon.size + LibraryTagStarIcon.spacing : 0)
    }

    private static func stackedHeight(_ sizes: [CGSize]) -> CGFloat {
        sizes.reduce(CGFloat(0)) { $0 + $1.height }
            + CGFloat(max(0, sizes.count - 1)) * rowSpacing
    }

    private func metrics(for text: String, availableWidth: CGFloat) -> CGSize {
        let isStarred = starredPoints.contains(text)
        let width = min(availableWidth, Self.idealWidth(for: text, isStarred: isStarred))
        let insets = Self.horizontalInsets(isStarred: isStarred)
        let textWidth = max(1, width - insets)
        let textBounds = (text as NSString).boundingRect(
            with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font],
            context: nil
        )
        let textHeight = max(Self.font.lineHeight, ceil(textBounds.height))
        return CGSize(width: width, height: max(Self.minimumTagHeight, textHeight + Self.verticalPadding * 2))
    }
}

struct LibraryCardQuestionTypeLabel: View {
    static let fontSize: CGFloat = 11
    static let columnSpacing: CGFloat = 8

    let title: String
    var width: CGFloat? = nil

    var body: some View {
        Text(title)
            .font(.system(size: Self.fontSize))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel("题型，\(title)")
    }
}

struct LibraryKnowledgePointTagCloud: View {
    private struct TagGroup {
        let points: [String]
        let kind: LibraryCardTopTag.Kind?
        var starredPoints: Set<String> = []

        func accessibilityText(for point: String) -> String {
            let label: String
            switch kind {
            case .knowledgePoint: label = "考点，\(point)"
            case .mistakeTag: label = "错因，\(point)"
            case nil: label = point
            }
            return starredPoints.contains(point) ? "\(label)，已加星标" : label
        }
    }

    private static let accessorySpacing: CGFloat = 6
    private static let iconWidth: CGFloat = 11

    static var cardLeadingAccessoryWidth: CGFloat { iconWidth + accessorySpacing }

    private let groups: [TagGroup]
    private let label: String?
    private let questionType: LibraryCardQuestionTypeLabel?

    init(points: [String], label: String? = nil) {
        let visiblePoints = points.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        groups = [TagGroup(points: visiblePoints, kind: nil)]
        self.label = label
        questionType = nil
    }

    init(cardTags: [LibraryCardTopTag], questionType: LibraryCardQuestionTypeLabel? = nil) {
        let kinds: [LibraryCardTopTag.Kind] = [.knowledgePoint, .mistakeTag]
        groups = kinds.compactMap { kind in
            let tags = cardTags.filter { $0.kind == kind }
            return tags.isEmpty ? nil : TagGroup(
                points: tags.map(\.text), kind: kind, starredPoints: Set(tags.filter(\.isStarred).map(\.text))
            )
        }
        label = nil
        self.questionType = questionType
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LibraryKnowledgePointTagLayout.rowSpacing) {
            ForEach(groups.indices, id: \.self) { index in
                tagGroup(groups[index], questionType: index == 0 ? questionType : nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        var labels = groups.flatMap { group in group.points.map { group.accessibilityText(for: $0) } }
        if let questionType { labels.append("题型，\(questionType.title)") }
        return labels.joined(separator: "、")
    }

    private func tagGroup(_ group: TagGroup, questionType: LibraryCardQuestionTypeLabel?) -> some View {
        HStack(alignment: .top, spacing: Self.accessorySpacing) {
            if let label {
                Text("\(label)：")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.top, 3)
            }
            if let kind = group.kind {
                cardIcon(for: kind)
                    .frame(width: Self.iconWidth, height: Self.iconWidth)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: LibraryKnowledgePointTagLayout.rowSpacing) {
                if let questionType, let first = group.points.first {
                    HStack(alignment: .top, spacing: LibraryCardQuestionTypeLabel.columnSpacing) {
                        tag(first, in: group)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        questionType.padding(.top, LibraryKnowledgePointTagLayout.verticalPadding)
                    }
                    tagStack(Array(group.points.dropFirst()), in: group)
                } else {
                    tagStack(group.points, in: group)
                }
            }
            .accessibilityElement(children: .contain)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func tagStack(_ points: [String], in group: TagGroup) -> some View {
        if !points.isEmpty {
            LibraryKnowledgePointTagLayout(points: points, starredPoints: group.starredPoints) {
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    tag(point, in: group)
                }
            }
        }
    }

    private func tag(_ point: String, in group: TagGroup) -> some View {
        let isKnowledgePoint = group.kind == .knowledgePoint
        return HStack(alignment: .firstTextBaseline, spacing: LibraryTagStarIcon.spacing) {
            if group.starredPoints.contains(point) { LibraryTagStarIcon() }
            Text(point)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isKnowledgePoint ? AppTheme.accent : Color(white: 34 / 255.0))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, LibraryKnowledgePointTagLayout.horizontalPadding)
        .padding(.vertical, LibraryKnowledgePointTagLayout.verticalPadding)
        .frame(minHeight: LibraryKnowledgePointTagLayout.minimumTagHeight)
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(isKnowledgePoint ? AppTheme.accent.opacity(0.72) : Color.primary.opacity(0.15), lineWidth: 0.75)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.accessibilityText(for: point))
    }

    @ViewBuilder
    private func cardIcon(for kind: LibraryCardTopTag.Kind) -> some View {
        switch kind {
        case .knowledgePoint:
            Image(systemName: "lightbulb.min")
                .font(.system(size: Self.iconWidth, weight: .regular))
                .foregroundStyle(AppTheme.accent)
        case .mistakeTag:
            MistakeAnnotationIcon()
                .stroke(Color.secondary, style: StrokeStyle(lineWidth: 0.85, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct MistakeAnnotationIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()

        path.move(to: CGPoint(x: 9.8, y: 21))
        path.addLine(to: CGPoint(x: 5.2, y: 21))
        path.addQuadCurve(to: CGPoint(x: 3.7, y: 19.5), control: CGPoint(x: 3.7, y: 21))
        path.addLine(to: CGPoint(x: 3.7, y: 4.2))
        path.addQuadCurve(to: CGPoint(x: 5.2, y: 2.7), control: CGPoint(x: 3.7, y: 2.7))
        path.addLine(to: CGPoint(x: 13.6, y: 2.7))
        path.addLine(to: CGPoint(x: 18.2, y: 7.3))
        path.addLine(to: CGPoint(x: 18.2, y: 10))

        path.move(to: CGPoint(x: 13.6, y: 2.7))
        path.addLine(to: CGPoint(x: 13.6, y: 7.3))
        path.addLine(to: CGPoint(x: 18.2, y: 7.3))

        path.move(to: CGPoint(x: 7, y: 8.9))
        path.addLine(to: CGPoint(x: 10.1, y: 8.9))
        path.move(to: CGPoint(x: 7, y: 12.2))
        path.addLine(to: CGPoint(x: 10.3, y: 12.2))

        path.addEllipse(in: CGRect(x: 11.3, y: 12.1, width: 10.2, height: 10.2))
        path.move(to: CGPoint(x: 14.8, y: 15.6))
        path.addLine(to: CGPoint(x: 18, y: 18.8))
        path.move(to: CGPoint(x: 18, y: 15.6))
        path.addLine(to: CGPoint(x: 14.8, y: 18.8))

        return path.applying(CGAffineTransform(
            a: rect.width / 24, b: 0,
            c: 0, d: rect.height / 24,
            tx: rect.minX, ty: rect.minY
        ))
    }
}
