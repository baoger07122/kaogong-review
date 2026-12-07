import SwiftUI
import UIKit

struct LibraryKnowledgePointTagItem: Identifiable, Hashable {
    let reference: LibraryKnowledgePointReference
    let title: String
    var isSelected: Bool
    var allowsManagement = true
    var isStarred = false
    var id: String { reference.id }
}

struct LibraryTagStarIcon: View {
    static let size: CGFloat = 10
    static let spacing: CGFloat = 4
    static let color = Color(red: 240 / 255.0, green: 178 / 255.0, blue: 27 / 255.0)

    var body: some View {
        Image(systemName: "star.fill")
            .symbolRenderingMode(.monochrome)
            .font(.system(size: Self.size))
            .frame(width: Self.size, height: Self.size)
            .foregroundStyle(Self.color)
            .accessibilityLabel("已加星标")
    }
}

struct LibraryKnowledgePointGroupBar: View {
    let groups: [LibraryKnowledgePointGroup]
    let selectedID: String?
    var includesGeneral = false
    let action: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if includesGeneral {
                    tab(LibraryKnowledgePointGroupPolicy.generalGroupName, id: nil)
                }
                ForEach(groups) { group in
                    let title = includesGeneral
                        ? LibraryKnowledgePointGroupPolicy.displayName(for: group, category: .knowledgePoint)
                        : group.name
                    tab(title, id: group.id)
                }
            }
        }
        .frame(height: 28)
    }

    private func tab(_ title: String, id: String?) -> some View {
        let isSelected = selectedID == id
        return Button { action(id) } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isSelected ? AppTheme.accent : Color.primary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(isSelected ? AppTheme.accent.opacity(0.10) : Color.primary.opacity(0.045), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct LibraryKnowledgePointTagCollection: UIViewRepresentable {
    let items: [LibraryKnowledgePointTagItem]
    var allowsReordering = false
    var allowsManagementActions = true
    var onToggle: (LibraryKnowledgePointReference) -> Void
    var onReorder: ([LibraryKnowledgePointReference]) -> Bool
    var onRename: (LibraryKnowledgePointReference) -> Void = { _ in }
    var onMoveGroup: ((LibraryKnowledgePointReference) -> Void)? = nil
    var onDelete: (LibraryKnowledgePointReference) -> Void = { _ in }
    var onAdjustOrder: (LibraryKnowledgePointReference) -> Void = { _ in }
    var onToggleStar: ((LibraryKnowledgePointReference) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> KnowledgePointCollectionView {
        let layout = KnowledgePointTagCollectionLayout(items: items)
        let view = KnowledgePointCollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.allowsSelection = false
        view.delaysContentTouches = false
        view.canCancelContentTouches = true
        view.contentInset = .zero
        view.contentInsetAdjustmentBehavior = .never
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        view.register(KnowledgePointTagCell.self, forCellWithReuseIdentifier: KnowledgePointTagCell.reuseID)
        context.coordinator.collectionView = view
        view.reloadData()
        return view
    }

    func updateUIView(_ view: KnowledgePointCollectionView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        if context.coordinator.items != items
            || previous.allowsManagementActions != allowsManagementActions
            || previous.allowsReordering != allowsReordering
            || (previous.onToggleStar == nil) != (onToggleStar == nil)
            || (previous.onMoveGroup == nil) != (onMoveGroup == nil) {
            context.coordinator.items = items
            (view.collectionViewLayout as? KnowledgePointTagCollectionLayout)?.update(items: items)
            view.reloadData()
            view.collectionViewLayout.invalidateLayout()
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KnowledgePointCollectionView, context: Context) -> CGSize? {
        guard let width = proposal.width ?? (uiView.bounds.width > 0 ? uiView.bounds.width : nil), width > 0 else {
            return nil
        }
        return Self.layoutSnapshot(for: items, width: width).contentSize
    }

    fileprivate static let spacing: CGFloat = 6
    fileprivate static let font = UIFont.systemFont(ofSize: 12, weight: .regular)

    fileprivate static func displayedTitle(_ item: LibraryKnowledgePointTagItem) -> String { item.title }

    fileprivate static func itemSize(title: String, isStarred: Bool, width: CGFloat) -> CGSize {
        guard width > 0 else { return .zero }
        let accessoryWidth: CGFloat = 14
        let accessoryGap: CGFloat = 4
        let horizontalInsets: CGFloat = 20 + (isStarred ? LibraryTagStarIcon.size + LibraryTagStarIcon.spacing : 0)
        let availableTextWidth = max(1, width - horizontalInsets - accessoryWidth - accessoryGap)
        let naturalTextWidth = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        let itemWidth = min(width, max(20, naturalTextWidth + horizontalInsets + accessoryWidth + accessoryGap))
        let textWidth = max(1, itemWidth - horizontalInsets - accessoryWidth - accessoryGap)
        let textBounds = (title as NSString).boundingRect(
            with: CGSize(width: min(availableTextWidth, textWidth), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return CGSize(width: itemWidth, height: max(font.lineHeight, ceil(textBounds.height)) + 16)
    }

    fileprivate static func layoutSnapshot(for items: [LibraryKnowledgePointTagItem], width: CGFloat) -> LibraryKnowledgePointTagLayoutSnapshot {
        let sizes = items.map { itemSize(title: displayedTitle($0), isStarred: $0.isStarred, width: width) }
        return LibraryKnowledgePointTagLayoutPolicy.layout(itemSizes: sizes, width: width, spacing: spacing)
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var parent: LibraryKnowledgePointTagCollection
        var items: [LibraryKnowledgePointTagItem]
        weak var collectionView: UICollectionView?

        init(_ parent: LibraryKnowledgePointTagCollection) {
            self.parent = parent
            items = parent.items
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KnowledgePointTagCell.reuseID, for: indexPath)
            guard items.indices.contains(indexPath.item), let tagCell = cell as? KnowledgePointTagCell else { return cell }
            let item = items[indexPath.item]
            tagCell.configure(item, menu: managementMenu(for: item), fixedMenuOrder: parent.onToggleStar != nil) { [weak self] reference in
                guard let self,
                      let current = self.items.first(where: { $0.reference == reference }) else { return }
                self.parent.onToggle(current.reference)
            }
            return tagCell
        }

        func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
            false
        }

        func collectionView(_ collectionView: UICollectionView, moveItemAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
            return
        }

        private func managementMenu(for item: LibraryKnowledgePointTagItem) -> UIMenu? {
            guard parent.allowsManagementActions, item.allowsManagement else { return nil }
            var actions = [
                UIAction(title: "重命名", image: UIImage(systemName: "pencil")) { [weak self] _ in
                    self?.parent.onRename(item.reference)
                }
            ]
            if parent.onToggleStar != nil {
                actions.insert(UIAction(
                    title: item.isStarred ? "取消星标" : "加星标",
                    image: UIImage(systemName: item.isStarred ? "star.slash" : "star")
                ) { [weak self] _ in
                    self?.parent.onToggleStar?(item.reference)
                }, at: 0)
            }
            if parent.onMoveGroup != nil {
                actions.append(UIAction(title: "修改分组", image: UIImage(systemName: "folder")) { [weak self] _ in
                    self?.parent.onMoveGroup?(item.reference)
                })
            }
            if parent.allowsReordering {
                actions.append(UIAction(title: "调整顺序", image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in
                    self?.parent.onAdjustOrder(item.reference)
                })
            }
            actions.append(UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.parent.onDelete(item.reference)
            })
            return UIMenu(children: actions)
        }

    }
}

private final class KnowledgePointTagCollectionLayout: UICollectionViewLayout {
    private var items: [LibraryKnowledgePointTagItem]
    private var frames: [CGRect] = []
    private var contentSize: CGSize = .zero
    private var measuredWidth: CGFloat = -1

    init(items: [LibraryKnowledgePointTagItem]) {
        self.items = items
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(items: [LibraryKnowledgePointTagItem]) {
        self.items = items
        measuredWidth = -1
        invalidateLayout()
        collectionView?.invalidateIntrinsicContentSize()
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let width = max(0, collectionView.bounds.width - collectionView.adjustedContentInset.left - collectionView.adjustedContentInset.right)
        guard width > 0 else {
            frames = []
            contentSize = .zero
            measuredWidth = width
            return
        }
        if abs(width - measuredWidth) < 0.5, frames.count == items.count { return }
        let snapshot = LibraryKnowledgePointTagCollection.layoutSnapshot(for: items, width: width)
        frames = snapshot.frames
        contentSize = snapshot.contentSize
        measuredWidth = width
    }

    override var collectionViewContentSize: CGSize { contentSize }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        frames.enumerated().compactMap { index, frame in
            guard frame.intersects(rect) else { return nil }
            return attributes(for: index, frame: frame)
        }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard frames.indices.contains(indexPath.item) else { return nil }
        return attributes(for: indexPath.item, frame: frames[indexPath.item])
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - measuredWidth) >= 0.5
    }

    private func attributes(for index: Int, frame: CGRect) -> UICollectionViewLayoutAttributes {
        let attributes = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
        attributes.frame = frame
        return attributes
    }
}

final class KnowledgePointCollectionView: UICollectionView {
    private var lastMeasuredWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        guard width > 0, abs(width - lastMeasuredWidth) > 0.5 else { return }
        lastMeasuredWidth = width
        collectionViewLayout.invalidateLayout()
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: collectionViewLayout.collectionViewContentSize.height)
    }
}

private final class KnowledgePointTagCell: UICollectionViewCell {
    static let reuseID = "knowledge-point-tag"
    private let button = UIButton(type: .custom)
    private let titleLabel = UILabel()
    private let checkmarkView = UIImageView(image: UIImage(systemName: "checkmark"))
    private let starView = UIImageView(image: UIImage(systemName: "star.fill"))
    private var titleLeading: NSLayoutConstraint?
    private var onActivate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.adjustsImageWhenHighlighted = false
        button.showsMenuAsPrimaryAction = false
        button.clipsToBounds = true
        button.layer.cornerRadius = 6
        button.addTarget(self, action: #selector(activate), for: .touchUpInside)
        contentView.addSubview(button)

        titleLabel.font = LibraryKnowledgePointTagCollection.font
        titleLabel.numberOfLines = 0
        titleLabel.lineBreakMode = .byWordWrapping
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.addSubview(titleLabel)

        checkmarkView.translatesAutoresizingMaskIntoConstraints = false
        checkmarkView.contentMode = .scaleAspectFit
        checkmarkView.isAccessibilityElement = false
        button.addSubview(checkmarkView)

        starView.translatesAutoresizingMaskIntoConstraints = false
        starView.contentMode = .scaleAspectFit
        starView.tintColor = UIColor(LibraryTagStarIcon.color)
        starView.isAccessibilityElement = false
        button.addSubview(starView)
        let leading = titleLabel.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 10)
        titleLeading = leading

        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            leading,
            titleLabel.topAnchor.constraint(equalTo: button.topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: checkmarkView.leadingAnchor, constant: -4),
            checkmarkView.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -10),
            checkmarkView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            checkmarkView.widthAnchor.constraint(equalToConstant: 14),
            checkmarkView.heightAnchor.constraint(equalToConstant: 14),
            starView.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 10),
            starView.topAnchor.constraint(equalTo: titleLabel.topAnchor, constant: 2),
            starView.widthAnchor.constraint(equalToConstant: LibraryTagStarIcon.size),
            starView.heightAnchor.constraint(equalToConstant: LibraryTagStarIcon.size)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        onActivate = nil
        button.menu = nil
    }

    func configure(
        _ item: LibraryKnowledgePointTagItem, menu: UIMenu?, fixedMenuOrder: Bool,
        onActivate: @escaping (LibraryKnowledgePointReference) -> Void
    ) {
        titleLabel.text = item.title
        starView.isHidden = !item.isStarred
        titleLeading?.constant = 10 + (item.isStarred ? LibraryTagStarIcon.size + LibraryTagStarIcon.spacing : 0)
        button.backgroundColor = item.isSelected
            ? UIColor(AppTheme.accent.opacity(0.10))
            : UIColor(Color.primary.opacity(0.04))
        titleLabel.textColor = item.isSelected ? UIColor(AppTheme.accent) : UIColor.label
        checkmarkView.tintColor = UIColor(AppTheme.accent)
        checkmarkView.alpha = item.isSelected ? 1 : 0
        button.isSelected = item.isSelected
        button.menu = menu
        button.preferredMenuElementOrder = fixedMenuOrder ? .fixed : .automatic
        button.accessibilityLabel = item.title
        button.accessibilityValue = (item.isSelected ? "已选" : "未选") + (item.isStarred ? "，已加星标" : "")
        button.accessibilityIdentifier = "knowledge-point-tag-\(item.reference.id)"
        button.accessibilityTraits = item.isSelected ? [.button, .selected] : [.button]
        self.onActivate = { onActivate(item.reference) }
    }

    @objc private func activate() { onActivate?() }
}
