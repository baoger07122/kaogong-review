import SwiftUI
import QuartzCore
import UIKit

private struct RootTabSelectionKey: EnvironmentKey {
    static let defaultValue: Binding<RootTab> = .constant(.home)
}
private struct RootWindowTopInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}
private struct RootTabBarVisibilityKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var rootTabSelection: Binding<RootTab> {
        get { self[RootTabSelectionKey.self] }
        set { self[RootTabSelectionKey.self] = newValue }
    }
    var rootWindowTopInset: CGFloat {
        get { self[RootWindowTopInsetKey.self] }
        set { self[RootWindowTopInsetKey.self] = newValue }
    }
    var rootTabBarIsVisible: Bool {
        get { self[RootTabBarVisibilityKey.self] }
        set { self[RootTabBarVisibilityKey.self] = newValue }
    }
}

enum RootTab: String, CaseIterable, Identifiable {
    case home
    case library
    case shenlun
    case review
    case questionBank
    case settings

    var id: String { rawValue }

    static var availableTabs: [RootTab] {
        let showsReview = UserDefaults.standard.bool(forKey: "native.showReviewTab")
        return allCases.filter { $0.isAvailable && ($0 != .review || showsReview) }
    }

    var isAvailable: Bool { self != .questionBank }

    var title: String {
        switch self {
        case .home: "首页"
        case .library: "行测"
        case .shenlun: "申论"
        case .review: "复习"
        case .questionBank: "真题"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .library: "square.stack.3d.up.fill"
        case .shenlun: "pencil.and.outline"
        case .review: "checkmark.seal.fill"
        case .questionBank: "books.vertical.fill"
        case .settings: "gearshape"
        }
    }
}

struct RootTabView: View {
    @State private var selection: RootTab = .home
    @State private var selectionGeneration = 0
    @State private var homePath: [AppRoute] = []
    @State private var libraryPath: [LibraryRoute] = []
    @State private var shenlunPath: [ShenlunWorkspaceRoute] = []
    @State private var settingsPath: [SettingsRoute] = []
    @State private var isReviewSessionActive = false
    // Store the shared reference without subscribing this entire tab shell to its
    // frequent canvas updates; LibraryDoodleRootOverlay owns that observation.
    @State private var libraryDoodleSession = LibraryDoodleSession()
    @AppStorage("native.showReviewTab") private var showsReviewTab = false

#if DEBUG && targetEnvironment(simulator)
    init() {
        if LibraryNoteUITestFixture.questionTitle != nil {
            _selection = State(initialValue: .library)
            _libraryPath = State(initialValue: [
                .detail(kind: .errors, recordID: LibraryNoteUITestFixture.questionID)
            ])
        }
    }
#endif

    var body: some View {
        GeometryReader { window in
            TabView(selection: tabSelectionBinding) {
                tabPages
            }
            .environment(\.rootWindowTopInset, window.safeAreaInsets.top)
            .environment(\.rootTabSelection, $selection)
            .environment(\.openURL, OpenURLAction { url in
                guard let recordID = NativeRichTextWrongQuestionURL.recordID(from: url) else { return .systemAction }
                selectTab(.library)
                if case .detail(kind: .errors, recordID: let currentID, cardEntry: _)? = libraryPath.last,
                   currentID == recordID { return .handled }
                libraryPath.append(.detail(kind: .errors, recordID: recordID))
                return .handled
            })
        }
        .tint(AppTheme.accent)
        .overlay { LibraryDoodleRootOverlay(session: libraryDoodleSession) }
        .onAppear {
            beginTabFrameMeasurement(for: selection)
        }
    }

    private var tabPages: some View {
        ForEach(RootTab.allCases.filter { $0.isAvailable && ($0 != .review || showsReviewTab) }) { tab in
            tabContent(tab)
                .modifier(RootTabFirstFrameMarker(
                    tab: tab,
                    isSelected: selection == tab,
                    generation: selectionGeneration
                ))
                .tabItem {
                    Label(tab.title, systemImage: tab.systemImage)
                        .accessibilityIdentifier("root-tab-\(tab.rawValue)")
                }
                .tag(tab)
        }
    }

    private var tabSelectionBinding: Binding<RootTab> {
        Binding(
            get: { selection },
            set: { selectTab($0) }
        )
    }

    private func selectTab(_ tab: RootTab) {
        guard RootTab.availableTabs.contains(tab) else { return }
        guard selection != tab else { return }
        if libraryDoodleSession.isPresented {
            libraryDoodleSession.dismiss(reopenOnSaveFailure: false) { error in
                if let error { NativePerformanceLog.event("doodle tab exit: \(error)") }
            }
        }
        NativePerformanceLog.beginTabSelection(tab)
        selectionGeneration &+= 1
        selection = tab
    }

    private func beginTabFrameMeasurement(for tab: RootTab) {
        NativePerformanceLog.beginTabSelection(tab)
        selectionGeneration &+= 1
    }

    @ViewBuilder
    private func tabContent(_ tab: RootTab) -> some View {
        switch tab {
        case .home:
            NavigationStack(path: $homePath) { HomeView() }
                .environmentObject(libraryDoodleSession)
                .environment(\.rootTabBarIsVisible, homePath.isEmpty)
                .toolbar(homePath.isEmpty ? .visible : .hidden, for: .tabBar)
        case .library:
            LibraryTabNavigationStack(path: $libraryPath)
                .environmentObject(libraryDoodleSession)
        case .shenlun:
            NavigationStack(path: $shenlunPath) {
                ShenlunWorkspaceView(navigationPath: $shenlunPath)
            }
                .environmentObject(libraryDoodleSession)
                .environment(\.rootTabBarIsVisible, shenlunPath.isEmpty)
                .toolbar(shenlunPath.isEmpty ? .visible : .hidden, for: .tabBar)
        case .review:
            NavigationStack { ReviewView(isSessionActive: $isReviewSessionActive) }
                .environment(\.rootTabBarIsVisible, !isReviewSessionActive)
                .toolbar(isReviewSessionActive ? .hidden : .visible, for: .tabBar)
        case .questionBank:
            EmptyView()
        case .settings:
            NavigationStack(path: $settingsPath) {
                SettingsView()
            }
                .environment(\.rootTabBarIsVisible, settingsPath.isEmpty)
                .toolbar(settingsPath.isEmpty ? .visible : .hidden, for: .tabBar)
        }
    }

}

private struct LibraryTabNavigationStack: View {
    @Binding var path: [LibraryRoute]

    var body: some View {
        NavigationStack(path: $path) { LibraryView(navigationPath: $path) }
            .environment(\.rootTabBarIsVisible, path.isEmpty)
            .toolbar(path.isEmpty ? .visible : .hidden, for: .tabBar)
    }
}

private struct LibraryDoodleRootOverlay: View {
    @ObservedObject var session: LibraryDoodleSession
    @State private var confirmsDiscard = false

    var body: some View {
        Group {
            if session.showsInteractionOverlay {
                // The PencilKit surface stays hosted by the detail page so strokes
                // share its coordinate space; this child owns the overlay updates.
                LibraryDoodleOverlay(session: session)
            } else if session.canRetryCloseSave, let error = session.saveError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error)
                        .font(.subheadline)
                    HStack {
                        Button("重试保存", action: session.retryCloseSave)
                        Button("放弃草稿", role: .destructive) { confirmsDiscard = true }
                    }
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .alert("放弃未保存的涂鸦？", isPresented: $confirmsDiscard) {
            Button("放弃草稿", role: .destructive, action: session.discardFailedCloseSave)
            Button("取消", role: .cancel) {}
        }
    }
}

private struct RootTabFirstFrameMarker: ViewModifier {
    let tab: RootTab
    let isSelected: Bool
    let generation: Int

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            RootTabFrameCommitProbe(tab: tab, isSelected: isSelected, generation: generation)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct RootTabFrameCommitProbe: UIViewRepresentable {
    let tab: RootTab
    let isSelected: Bool
    let generation: Int

    func makeUIView(context: Context) -> ProbeView {
        ProbeView(frame: .zero)
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.markCommittedFrame(tab: tab, isSelected: isSelected, generation: generation)
    }

    final class ProbeView: UIView {
        private var lastGeneration: Int?
        private var pendingTab: RootTab?
        private var pendingGeneration: Int?
        private var displayLink: CADisplayLink?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                displayLink?.invalidate()
                displayLink = nil
                pendingTab = nil
                pendingGeneration = nil
            }
        }

        func markCommittedFrame(tab: RootTab, isSelected: Bool, generation: Int) {
            guard isSelected else {
                if pendingGeneration != nil {
                    displayLink?.invalidate()
                    displayLink = nil
                    pendingTab = nil
                    pendingGeneration = nil
                }
                return
            }
            guard window != nil, !isHidden, alpha > 0.01 else { return }
            guard lastGeneration != generation else { return }
            lastGeneration = generation
            pendingTab = tab
            pendingGeneration = generation
            displayLink?.invalidate()
            let displayLink = CADisplayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
            displayLink.add(to: .main, forMode: .common)
            self.displayLink = displayLink
        }

        @objc private func displayLinkDidFire(_ link: CADisplayLink) {
            guard window != nil, !isHidden, alpha > 0.01,
                  let tab = pendingTab, pendingGeneration == lastGeneration else {
                displayLink?.invalidate()
                displayLink = nil
                pendingTab = nil
                pendingGeneration = nil
                return
            }
            pendingTab = nil
            pendingGeneration = nil
            displayLink?.invalidate()
            displayLink = nil
            NativePerformanceLog.markTabFirstFrame(tab)
        }
    }
}
