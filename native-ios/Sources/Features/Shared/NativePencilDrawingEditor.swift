import PencilKit
import SwiftUI
import UIKit

private enum PencilActionKind: Equatable { case undo, redo, clear, commit }
private struct PencilAction {
    let id = UUID()
    let kind: PencilActionKind
    let completion: (() -> Void)?

    init(kind: PencilActionKind, completion: (() -> Void)? = nil) {
        self.kind = kind
        self.completion = completion
    }
}

private struct PencilDrawingPublishSnapshot {
    let id: UUID
    let drawing: PKDrawing
    let drawingRevision: Int
    let loadGeneration: Int
    let controllerLoadRevision: Int
    var includesUserEdit: Bool
    var completions: [() -> Void]
}

private enum PencilToolMemory {
    static let color = "nativePencil.color"
    static let width = "nativePencil.width"
    static let eraserWidth = "nativePencil.eraserWidth"
    static let activeTool = "nativePencil.activeTool"

    static func colorName(_ color: UIColor) -> String {
        if color.isEqual(UIColor.systemRed) { return "red" }
        if color.isEqual(UIColor.systemBlue) { return "blue" }
        if color.isEqual(UIColor.systemGreen) { return "green" }
        return "black"
    }

    static func color(_ name: String?) -> UIColor {
        switch name {
        case "red": .systemRed
        case "blue": .systemBlue
        case "green": .systemGreen
        default: .black
        }
    }

    static func settings(in defaults: UserDefaults) -> (color: UIColor, width: CGFloat, eraserWidth: CGFloat) {
        (
            color(defaults.string(forKey: color)),
            CGFloat((defaults.object(forKey: width) as? NSNumber)?.doubleValue ?? 4),
            CGFloat((defaults.object(forKey: eraserWidth) as? NSNumber)?.doubleValue ?? 28)
        )
    }
}

struct PencilDrawingToolSettings: Equatable {
    var color: UIColor
    var width: CGFloat
    var eraserWidth: CGFloat
    var eraser: Bool
    var fingerDrawingEnabled = false
}

final class PencilDrawingController: ObservableObject {
    @Published private(set) var toolSettings: PencilDrawingToolSettings
    var color: UIColor { toolSettings.color }
    var width: CGFloat { toolSettings.width }
    var eraserWidth: CGFloat { toolSettings.eraserWidth }
    var eraser: Bool { toolSettings.eraser }
    var fingerDrawingEnabled: Bool {
        get { toolSettings.fingerDrawingEnabled }
        set {
            var settings = toolSettings
            settings.fingerDrawingEnabled = newValue
            applyToolSettings(settings)
        }
    }
    @Published var showSettings = false
    @Published var legacyPreviewCleared = false
    // This is a save barrier read by LibraryDoodleSession, not display state.
    // Publishing every PencilKit point caused SwiftUI to re-run updateUIView
    // for the active canvas throughout a stroke.
    fileprivate(set) var hasPendingDrawingPublish = false
    @Published var canvasReady = false
    @Published var canvasLoadError: String?
    @Published fileprivate(set) var drawingLoadRevision = 0
    @Published private(set) var userDrawingRevision = 0
    @Published fileprivate var action: PencilAction?
    private var closeCapture: (owner: UUID, capture: (@escaping () -> Void) -> Bool)?

    var needsCloseCapture: Bool { hasPendingDrawingPublish || action != nil }

    func installCloseCapture(owner: UUID, capture: @escaping (@escaping () -> Void) -> Bool) {
        guard closeCapture?.owner != owner else { return }
        closeCapture = (owner, capture)
    }

    fileprivate func removeCloseCapture(owner: UUID) {
        guard closeCapture?.owner == owner else { return }
        closeCapture = nil
    }

    func captureForClose(_ completion: @escaping () -> Void) -> Bool {
        closeCapture?.capture(completion) ?? false
    }

    private let defaults: UserDefaults
    private var restoreLegacyOnNextUndo = false
    private var pendingCommitCompletions: [() -> Void] = []
    private var decodedDrawingKey: String?
    private var decodedDrawing: PKDrawing?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = PencilToolMemory.settings(in: defaults)
        toolSettings = PencilDrawingToolSettings(
            color: saved.color, width: saved.width, eraserWidth: saved.eraserWidth,
            eraser: defaults.string(forKey: PencilToolMemory.activeTool) == "eraser"
        )
    }

    func applyToolSettings(_ settings: PencilDrawingToolSettings, persistSelection: Bool = false) {
        guard toolSettings != settings else { return }
        toolSettings = settings
        if persistSelection { persist() }
    }

    func selectPen(color value: UIColor) {
        var settings = toolSettings
        settings.color = value
        settings.eraser = false
        applyToolSettings(settings, persistSelection: true)
    }

    func selectWidth(_ value: CGFloat) {
        var settings = toolSettings
        settings.width = value
        settings.eraser = false
        applyToolSettings(settings, persistSelection: true)
    }

    func selectEraserWidth(_ value: CGFloat) {
        var settings = toolSettings
        settings.eraserWidth = value
        settings.eraser = true
        applyToolSettings(settings, persistSelection: true)
    }

    func toggleEraser() {
        if eraser {
            selectPenTool()
        } else {
            selectEraserTool()
        }
    }

    func selectPenTool() {
        var settings = toolSettings
        settings.eraser = false
        applyToolSettings(settings, persistSelection: true)
    }

    func selectEraserTool() {
        var settings = toolSettings
        settings.eraser = true
        applyToolSettings(settings, persistSelection: true)
    }

    func undo() {
        guard action == nil else { return }
        if restoreLegacyOnNextUndo {
            legacyPreviewCleared = false
            restoreLegacyOnNextUndo = false
        }
        action = PencilAction(kind: .undo)
    }

    func requestClear() {
        guard action == nil else { return }
        restoreLegacyOnNextUndo = !legacyPreviewCleared
        legacyPreviewCleared = true
        action = PencilAction(kind: .clear)
    }

    func commit(_ completion: @escaping () -> Void) {
        if action == nil {
            action = PencilAction(kind: .commit, completion: completion)
        } else {
            pendingCommitCompletions.append(completion)
        }
    }

    func finishAction(_ actionID: UUID) {
        guard action?.id == actionID else { return }
        if pendingCommitCompletions.isEmpty {
            action = nil
        } else {
            action = PencilAction(kind: .commit, completion: pendingCommitCompletions.removeFirst())
        }
    }

    private func cancelPendingActions() {
        var completions = pendingCommitCompletions
        if let completion = action?.completion { completions.append(completion) }
        pendingCommitCompletions.removeAll()
        action = nil
        guard !completions.isEmpty else { return }
        DispatchQueue.main.async {
            completions.forEach { $0() }
        }
    }

    func prepareForPresentation(preservingLoadedDrawing: Bool = false, persistToolSelection: Bool = true) {
        cancelPendingActions()
        if !preservingLoadedDrawing { drawingLoadRevision += 1 }
        showSettings = false
        let saved = PencilToolMemory.settings(in: defaults)
        applyToolSettings(PencilDrawingToolSettings(
            color: saved.color, width: saved.width, eraserWidth: saved.eraserWidth, eraser: false
        ))
        if persistToolSelection { persist() }
        legacyPreviewCleared = false
        restoreLegacyOnNextUndo = false
        if !preservingLoadedDrawing {
            hasPendingDrawingPublish = false
            canvasReady = false
            canvasLoadError = nil
        }
    }

    func beginDrawingReload() {
        cancelPendingActions()
        drawingLoadRevision += 1
        hasPendingDrawingPublish = false
        canvasReady = false
        canvasLoadError = nil
    }

    func cachedDrawing(for encoded: String) -> PKDrawing? {
        guard decodedDrawingKey == encoded else { return nil }
        return decodedDrawing
    }

    func remember(_ drawing: PKDrawing, encoded: String) {
        decodedDrawingKey = encoded
        decodedDrawing = drawing
    }

    func invalidateDecodedDrawing() {
        decodedDrawingKey = nil
        decodedDrawing = nil
    }

    func noteUserDrawingPublished() {
        userDrawingRevision &+= 1
    }

    private func persist() {
        let selectionStart = ProcessInfo.processInfo.systemUptime
        let colorName = PencilToolMemory.colorName(color)
        let activeTool = eraser ? "eraser" : "pen"
        if defaults.string(forKey: PencilToolMemory.color) != colorName {
            defaults.set(colorName, forKey: PencilToolMemory.color)
        }
        if defaults.double(forKey: PencilToolMemory.width) != Double(width) {
            defaults.set(Double(width), forKey: PencilToolMemory.width)
        }
        if defaults.double(forKey: PencilToolMemory.eraserWidth) != Double(eraserWidth) {
            defaults.set(Double(eraserWidth), forKey: PencilToolMemory.eraserWidth)
        }
        if defaults.string(forKey: PencilToolMemory.activeTool) != activeTool {
            defaults.set(activeTool, forKey: PencilToolMemory.activeTool)
        }
        LibraryPerformanceLog.mark("doodle.tool-selection", since: selectionStart)
    }
}

struct NativePencilDrawingEditor: View {
    @Binding var encodedData: String
    let legacyPreviewDataURL: String
    let transparentBackground: Bool
    let toolbarAtTop: Bool
    let isActive: Bool
    let minimumCanvasHeight: CGFloat
    let settingsPanelPresentedExternally: Bool
    let usesSharedDrawingToolbar: Bool
    let batchesStrokePublications: Bool
    let onBeginDrawing: (() -> Void)?
    let onClose: (() -> Void)?
    @StateObject private var controller: PencilDrawingController
    @State private var decodedLegacyImage: UIImage?

    init(
        encodedData: Binding<String>,
        legacyPreviewDataURL: String = "",
        transparentBackground: Bool = false,
        toolbarAtTop: Bool = false,
        isActive: Bool = true,
        minimumCanvasHeight: CGFloat = 260,
        settingsPanelPresentedExternally: Bool = false,
        controller: PencilDrawingController? = nil,
        usesSharedDrawingToolbar: Bool = false,
        batchesStrokePublications: Bool = false,
        onBeginDrawing: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        _encodedData = encodedData
        self.legacyPreviewDataURL = legacyPreviewDataURL
        self.transparentBackground = transparentBackground
        self.toolbarAtTop = toolbarAtTop
        self.isActive = isActive
        self.minimumCanvasHeight = minimumCanvasHeight
        self.settingsPanelPresentedExternally = settingsPanelPresentedExternally
        self.usesSharedDrawingToolbar = usesSharedDrawingToolbar
        self.batchesStrokePublications = batchesStrokePublications
        self.onBeginDrawing = onBeginDrawing
        self.onClose = onClose
        _controller = StateObject(wrappedValue: controller ?? PencilDrawingController())
    }

    var body: some View {
        Group {
            if #available(iOS 17.5, *) {
                editorContent
                    .onPencilSqueeze { phase in
                        if case .ended(_) = phase {
                            controller.toggleEraser()
                        }
                    }
            } else {
                editorContent
            }
        }
        .task(id: legacyPreviewDataURL) {
            guard let marker = legacyPreviewDataURL.range(of: "base64,") else {
                decodedLegacyImage = nil
                return
            }
            let encoded = String(legacyPreviewDataURL[marker.upperBound...])
            let imageData = await Task.detached(priority: .utility) {
                Data(base64Encoded: encoded)
            }.value
            guard !Task.isCancelled else { return }
            decodedLegacyImage = imageData.flatMap { UIImage(data: $0) }
        }
        .onChange(of: controller.action?.id) { _, _ in
            if case .clear? = controller.action?.kind {
                // Keep the SwiftUI source of truth empty even if the UIKit delegate
                // callback arrives after the drawing overlay has been dismissed.
                encodedData = ""
            }
        }
    }

    @ViewBuilder private var editorContent: some View {
        if transparentBackground {
            canvasWithSettings
        } else {
            classicEditor
        }
    }

    private var canvasWithSettings: some View {
        canvas
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    if controller.showSettings && !settingsPanelPresentedExternally {
                        NativePencilDrawingSettingsPanel(controller: controller)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.16), value: controller.showSettings)
            }
    }

    private var classicEditor: some View {
        VStack(spacing: 0) {
            if toolbarAtTop {
                toolStrip
                Divider()
            }
            canvasWithSettings
            if decodedLegacyImage != nil, !controller.legacyPreviewCleared {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("已载入 Web 旧涂鸦，可在底图上继续标注")
                    Spacer()
                }
                .font(AppTheme.auxiliaryFont)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.035))
            }
            if !toolbarAtTop {
                Divider()
                toolStrip
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.controlRadius)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
        }
    }

    private var canvas: some View {
        ZStack {
            (transparentBackground ? Color.clear : Color.white)
                .contentShape(Rectangle())
            if let decodedLegacyImage, !controller.legacyPreviewCleared {
                Image(uiImage: decodedLegacyImage)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .accessibilityLabel("Web 旧涂鸦底图")
            }
            PencilCanvasRepresentable(
                encodedData: $encodedData,
                controller: controller,
                drawingLoadRevision: controller.drawingLoadRevision,
                color: controller.color,
                width: controller.width,
                eraser: controller.eraser,
                eraserWidth: controller.eraserWidth,
                fingerDrawingEnabled: controller.fingerDrawingEnabled,
                scrollEnabled: !transparentBackground,
                isActive: isActive,
                usesSharedDrawingToolbar: usesSharedDrawingToolbar,
                batchesStrokePublications: batchesStrokePublications,
                onBeginDrawing: onBeginDrawing,
                action: $controller.action
            )
            .contentShape(Rectangle())
            .allowsHitTesting(true)
            .zIndex(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: minimumCanvasHeight)
    }

    private var toolStrip: some View {
        NativePencilDrawingToolbar(controller: controller, onClose: onClose) {
            EmptyView()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct NativePencilDrawingToolbar<ContextControls: View>: View {
    @ObservedObject var controller: PencilDrawingController
    let toolsEnabled: Bool
    let isClosing: Bool
    let closeIdentifier: String
    let closeLabel: String
    let waitsForCloseFeedback: Bool
    let onActivate: (() -> Void)?
    let onUndo: (() -> Void)?
    let onClear: (() -> Void)?
    let onClose: (() -> Void)?
    let contextControls: ContextControls

    @State private var showsCloseFeedback = false

    init(
        controller: PencilDrawingController,
        toolsEnabled: Bool = true,
        isClosing: Bool = false,
        closeIdentifier: String = "drawing-close",
        closeLabel: String = "退出涂鸦",
        waitsForCloseFeedback: Bool = true,
        onActivate: (() -> Void)? = nil,
        onUndo: (() -> Void)? = nil,
        onClear: (() -> Void)? = nil,
        onClose: (() -> Void)?,
        @ViewBuilder contextControls: () -> ContextControls
    ) {
        self.controller = controller
        self.toolsEnabled = toolsEnabled
        self.isClosing = isClosing
        self.closeIdentifier = closeIdentifier
        self.closeLabel = closeLabel
        self.waitsForCloseFeedback = waitsForCloseFeedback
        self.onActivate = onActivate
        self.onUndo = onUndo
        self.onClear = onClear
        self.onClose = onClose
        self.contextControls = contextControls()
    }

    var body: some View {
        NativeDoodleToolbarCapsule {
            if onClose != nil {
                tool("xmark", label: closeLabel, showsConfirmedPress: showsCloseFeedback) {
                    guard !showsCloseFeedback, !isClosing else { return }
                    if waitsForCloseFeedback { showsCloseFeedback = true }
                    else { onClose?() }
                }
                .disabled(showsCloseFeedback || isClosing)
                .accessibilityIdentifier(closeIdentifier)
            }

            ViewThatFits(in: .horizontal) {
                drawingTools.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal, showsIndicators: false) {
                    drawingTools
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .disabled(!toolsEnabled || showsCloseFeedback || isClosing)
        }
        .task(id: showsCloseFeedback) {
            guard showsCloseFeedback else { return }
            do {
                try await Task.sleep(for: .milliseconds(80))
            } catch {
                return
            }
            guard !Task.isCancelled, !isClosing else {
                showsCloseFeedback = false
                return
            }
            onClose?()
            showsCloseFeedback = false
        }
        .onDisappear { showsCloseFeedback = false }
    }

    private var drawingTools: some View {
        HStack(spacing: 2) {
            contextControls
            tool(penIsSelected ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle",
                 label: "画笔", active: penIsSelected) {
                onActivate?()
                controller.selectPenTool()
            }
            tool(eraserIsSelected ? "eraser.fill" : "eraser", label: "橡皮擦", active: eraserIsSelected) {
                onActivate?()
                controller.selectEraserTool()
            }
            .accessibilityHint("只擦除橡皮擦范围内的笔迹")
            tool("arrow.uturn.backward", label: "撤销", action: onUndo ?? controller.undo)
                .disabled(onActivate != nil)
            tool("trash", label: "清空涂鸦", action: onClear ?? controller.requestClear)
                .disabled(onActivate != nil)
            tool("paintpalette", label: settingsAreVisible ? "收起画笔调节" : "展开画笔调节",
                 active: settingsAreVisible) {
                onActivate?()
                controller.showSettings.toggle()
            }
            tool("hand.draw", label: fingerDrawingIsEnabled ? "关闭手指涂鸦" : "开启手指涂鸦",
                 active: fingerDrawingIsEnabled) {
                onActivate?()
                controller.fingerDrawingEnabled.toggle()
            }
        }
    }

    private var penIsSelected: Bool { onActivate == nil && !controller.eraser }
    private var eraserIsSelected: Bool { onActivate == nil && controller.eraser }
    private var settingsAreVisible: Bool { onActivate == nil && controller.showSettings }
    private var fingerDrawingIsEnabled: Bool { onActivate == nil && controller.fingerDrawingEnabled }

    private func tool(
        _ symbol: String,
        label: String,
        active: Bool = false,
        showsConfirmedPress: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            let tapStart = ProcessInfo.processInfo.systemUptime
            action()
            LibraryPerformanceLog.mark("doodle.tool.tap-feedback", since: tapStart)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? AppTheme.accent : Color.primary)
                .frame(width: 32, height: 44)
                .background {
                    if active {
                        Circle()
                            .fill(AppTheme.accent.opacity(0.12))
                            .overlay {
                                Circle().strokeBorder(AppTheme.accent.opacity(0.35), lineWidth: 0.8)
                            }
                            .frame(width: 28, height: 28)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(NativeToolbarPressStyle(highlightDiameter: 30, showsConfirmedPress: showsConfirmedPress))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct NativePencilDrawingSettingsPanel: View {
    @ObservedObject private var controller: PencilDrawingController
    private let includesSafeAreaBottomPadding: Bool

    init(controller: PencilDrawingController, includesSafeAreaBottomPadding: Bool = true) {
        _controller = ObservedObject(wrappedValue: controller)
        self.includesSafeAreaBottomPadding = includesSafeAreaBottomPadding
    }

    @ViewBuilder
    var body: some View {
        let fittedPanel = ViewThatFits(in: .vertical) {
            panelContent.fixedSize(horizontal: false, vertical: true)
            ScrollView(.vertical) {
                panelContent
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity)
        if includesSafeAreaBottomPadding {
            fittedPanel.safeAreaPadding(.bottom, 12)
        } else {
            fittedPanel
        }
    }

    private var panelContent: some View {
        VStack(spacing: 18) {
            HStack {
                Text("画笔调节")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("取消") {
                    controller.showSettings = false
                }
                .font(AppTheme.inputFont)
            }

            HStack(spacing: 18) {
                ForEach([UIColor.black, .systemRed, .systemBlue, .systemGreen], id: \.description) { value in
                    Button {
                        controller.selectPen(color: value)
                    } label: {
                        Circle()
                            .fill(Color(uiColor: value))
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle()
                                    .stroke(
                                        !controller.eraser && controller.color == value ? AppTheme.accent : Color.primary.opacity(0.10),
                                        lineWidth: !controller.eraser && controller.color == value ? 3 : 1
                                    )
                                    .padding(-3)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择画笔颜色")
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("画笔粗细").font(AppTheme.fieldLabelFont).foregroundStyle(.secondary)
                Picker("画笔粗细", selection: penWidthBinding) {
                    Text("细").tag(CGFloat(2))
                    Text("中").tag(CGFloat(4))
                    Text("粗").tag(CGFloat(8))
                }
                .pickerStyle(.segmented)

                Text("橡皮擦大小").font(AppTheme.fieldLabelFont).foregroundStyle(.secondary)
                Picker("橡皮擦大小", selection: eraserWidthBinding) {
                    Text("小").tag(CGFloat(14))
                    Text("中").tag(CGFloat(28))
                    Text("大").tag(CGFloat(44))
                }
                .pickerStyle(.segmented)
                Text("只擦除橡皮擦圆圈内的部分，笔画其他位置会保留。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 310)
        }
        .padding(.horizontal, 28)
        .padding(.top, 18)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
        .shadow(color: Color.black.opacity(0.10), radius: 18, y: -4)
    }

    private var penWidthBinding: Binding<CGFloat> {
        Binding(get: { controller.width }, set: { controller.selectWidth($0) })
    }

    private var eraserWidthBinding: Binding<CGFloat> {
        Binding(get: { controller.eraserWidth }, set: { controller.selectEraserWidth($0) })
    }
}

private struct PencilCanvasRepresentable: UIViewRepresentable {
    @Binding var encodedData: String
    let controller: PencilDrawingController
    let drawingLoadRevision: Int
    let color: UIColor
    let width: CGFloat
    let eraser: Bool
    let eraserWidth: CGFloat
    let fingerDrawingEnabled: Bool
    let scrollEnabled: Bool
    let isActive: Bool
    let usesSharedDrawingToolbar: Bool
    let batchesStrokePublications: Bool
    let onBeginDrawing: (() -> Void)?
    @Binding var action: PencilAction?

    func makeCoordinator() -> Coordinator { Coordinator(parent: self, controller: controller) }

    func makeUIView(context: Context) -> InteractivePencilCanvasView {
        let canvasStart = ProcessInfo.processInfo.systemUptime
        let canvas = InteractivePencilCanvasView()
        canvas.usesSharedDrawingToolbar = usesSharedDrawingToolbar
        canvas.shouldBecomeFirstResponder = isActive
        canvas.isDrawingReady = false
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        canvas.isUserInteractionEnabled = isActive && context.coordinator.canvasReady
        if #available(iOS 18.0, *) { canvas.isDrawingEnabled = true }
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.minimumZoomScale = scrollEnabled ? 0.5 : 1
        canvas.maximumZoomScale = scrollEnabled ? 3 : 1
        canvas.bouncesZoom = true
        // Library doodles are hosted inside the detail ScrollView. Keeping the
        // PKCanvasView itself stationary avoids a second, independent content
        // offset that would separate strokes from the question text.
        canvas.isScrollEnabled = scrollEnabled
        canvas.alwaysBounceHorizontal = scrollEnabled
        canvas.alwaysBounceVertical = scrollEnabled
        canvas.isMultipleTouchEnabled = true
        context.coordinator.loadDrawing(encodedData, revision: drawingLoadRevision, on: canvas)
        context.coordinator.updateTool(canvas)
        LibraryPerformanceLog.mark("doodle.canvas-create", since: canvasStart)
        return canvas
    }

    func updateUIView(_ canvas: InteractivePencilCanvasView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        canvas.shouldBecomeFirstResponder = isActive
        let interactionEnabled = isActive && context.coordinator.canvasReady
        if canvas.isUserInteractionEnabled != interactionEnabled { canvas.isUserInteractionEnabled = interactionEnabled }
        if !isActive {
            context.coordinator.removeCloseCapture()
            if canvas.isFirstResponder { canvas.resignFirstResponder() }
            return
        }
        context.coordinator.installCloseCapture(on: canvas)
        context.coordinator.updateTool(canvas)
        let drawingPolicy: PKCanvasViewDrawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != drawingPolicy { canvas.drawingPolicy = drawingPolicy }
        if canvas.isScrollEnabled != scrollEnabled {
            canvas.isScrollEnabled = scrollEnabled
            canvas.minimumZoomScale = scrollEnabled ? 0.5 : 1
            canvas.maximumZoomScale = scrollEnabled ? 3 : 1
            canvas.alwaysBounceHorizontal = scrollEnabled
            canvas.alwaysBounceVertical = scrollEnabled
        }
        if !usesSharedDrawingToolbar, !previous.isActive, canvas.window != nil, !canvas.isFirstResponder {
            DispatchQueue.main.async { canvas.becomeFirstResponder() }
        }
        if let action { context.coordinator.apply(action, to: canvas) }
        context.coordinator.loadDrawing(encodedData, revision: drawingLoadRevision, on: canvas)
    }

    static func dismantleUIView(_ uiView: InteractivePencilCanvasView, coordinator: Coordinator) {
        coordinator.removeCloseCapture()
        coordinator.flushForDismantle(uiView)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvasRepresentable
        let controller: PencilDrawingController
        var lastEncoded = ""
        var lastActionID: UUID?
        private let closeCaptureOwner = UUID()
        var drawingChanged = false
        private var drawingRevision = 0
        private var loadGeneration = 0
        private var requestedEncoded: String?
        private var requestedRevision: Int?
        private var decodeToken = UUID()
        var canvasReady = false
        private var activePublication: PencilDrawingPublishSnapshot?
        private var latestPendingPublication: PencilDrawingPublishSnapshot?
        private var scheduledStrokePublication: DispatchWorkItem?
        private var isUsingDrawingTool = false
        private let publishQueue = DispatchQueue(label: "QuestionBank.PencilDrawing.publish", qos: .userInitiated)
        private var configuredEraser: Bool?
        private var configuredColor: UIColor?
        private var configuredWidth: CGFloat?
        private var configuredEraserWidth: CGFloat?

        init(parent: PencilCanvasRepresentable, controller: PencilDrawingController) {
            self.parent = parent
            self.controller = controller
        }

        func installCloseCapture(on canvas: InteractivePencilCanvasView) {
            controller.installCloseCapture(owner: closeCaptureOwner) { [weak self, weak canvas] completion in
                guard let self, let canvas, canvas.isDrawingReady, self.canvasReady,
                      self.controller.canvasReady,
                      self.parent.drawingLoadRevision == self.controller.drawingLoadRevision else { return false }
                canvas.shouldBecomeFirstResponder = false
                canvas.isUserInteractionEnabled = false
                if let action = self.controller.action { self.apply(action, to: canvas) }
                self.publish(canvas, completion: completion)
                return true
            }
        }

        func removeCloseCapture() {
            controller.removeCloseCapture(owner: closeCaptureOwner)
        }

        func apply(_ action: PencilAction, to canvas: InteractivePencilCanvasView) {
            guard lastActionID != action.id else { return }
            lastActionID = action.id
            switch action.kind {
            case .undo:
                canvas.undoManager?.undo()
                publish(canvas, userInitiated: true)
            case .redo:
                canvas.undoManager?.redo()
                publish(canvas, userInitiated: true)
            case .clear:
                let previousDrawing = canvas.drawing
                canvas.undoManager?.registerUndo(withTarget: self) { coordinator in
                    coordinator.restore(previousDrawing, on: canvas)
                }
                canvas.undoManager?.setActionName("清空涂鸦")
                canvas.drawing = PKDrawing()
                publish(canvas, userInitiated: true)
            case .commit:
                publish(canvas) { [controller] in
                    controller.finishAction(action.id)
                    action.completion?()
                }
                return
            }
            DispatchQueue.main.async { [controller] in
                controller.finishAction(action.id)
                action.completion?()
            }
        }

        func updateTool(_ canvas: PKCanvasView) {
            let unchanged = configuredEraser == parent.eraser
                && configuredColor?.isEqual(parent.color) == true
                && configuredWidth == parent.width
                && configuredEraserWidth == parent.eraserWidth
            guard !unchanged else { return }
            canvas.tool = parent.eraser
                ? PKEraserTool(.bitmap, width: parent.eraserWidth)
                : PKInkingTool(.pen, color: parent.color, width: parent.width)
            configuredEraser = parent.eraser
            configuredColor = parent.color
            configuredWidth = parent.width
            configuredEraserWidth = parent.eraserWidth
        }

        func loadDrawing(_ encoded: String, revision: Int, on canvas: InteractivePencilCanvasView) {
            guard requestedEncoded != encoded || requestedRevision != revision else { return }
            cancelScheduledStrokePublication()
            isUsingDrawingTool = false
            requestedEncoded = encoded
            requestedRevision = revision
            loadGeneration &+= 1
            let cancelledCompletions = latestPendingPublication?.completions ?? []
            latestPendingPublication = nil
            canvasReady = false
            controller.canvasReady = false
            controller.canvasLoadError = nil
            canvas.isUserInteractionEnabled = false
            canvas.isDrawingReady = false
            drawingChanged = false
            controller.hasPendingDrawingPublish = false
            if !cancelledCompletions.isEmpty {
                DispatchQueue.main.async {
                    cancelledCompletions.forEach { $0() }
                }
            }
            let token = UUID()
            decodeToken = token
            let decodeStart = ProcessInfo.processInfo.systemUptime

            if encoded.isEmpty {
                DispatchQueue.main.async { [weak self, weak canvas] in
                    guard let self, let canvas, self.decodeToken == token,
                          self.controller.drawingLoadRevision == revision else { return }
                    let drawing = self.controller.cachedDrawing(for: encoded) ?? PKDrawing()
                    self.controller.remember(drawing, encoded: encoded)
                    if !canvas.drawing.strokes.isEmpty { canvas.drawing = drawing }
                    self.lastEncoded = ""
                    self.canvasReady = true
                    self.controller.canvasReady = true
                    self.controller.canvasLoadError = nil
                    canvas.isDrawingReady = true
                    canvas.isUserInteractionEnabled = self.parent.isActive
                    if self.parent.isActive, !self.parent.usesSharedDrawingToolbar {
                        canvas.becomeFirstResponder()
                    }
                    self.controller.hasPendingDrawingPublish = false
                    LibraryPerformanceLog.mark("doodle.canvas.decode.empty", since: decodeStart)
                }
                return
            }

            if let drawing = controller.cachedDrawing(for: encoded) {
                DispatchQueue.main.async { [weak self, weak canvas] in
                    guard let self, let canvas, self.decodeToken == token,
                          self.controller.drawingLoadRevision == revision else { return }
                    canvas.drawing = drawing
                    self.lastEncoded = encoded
                    self.canvasReady = true
                    self.controller.canvasReady = true
                    self.controller.canvasLoadError = nil
                    canvas.isDrawingReady = true
                    canvas.isUserInteractionEnabled = self.parent.isActive
                    if self.parent.isActive, !self.parent.usesSharedDrawingToolbar {
                        canvas.becomeFirstResponder()
                    }
                    self.controller.hasPendingDrawingPublish = false
                    LibraryPerformanceLog.mark("doodle.canvas.cache-attach", since: decodeStart)
                }
                return
            }

            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak canvas] in
                let drawing = Data(base64Encoded: encoded).flatMap { try? PKDrawing(data: $0) }
                LibraryPerformanceLog.mark("doodle.canvas.decode", since: decodeStart)
                DispatchQueue.main.async {
                    guard let self, let canvas, self.decodeToken == token,
                          self.controller.drawingLoadRevision == revision else { return }
                    guard let drawing else {
                        self.controller.canvasReady = false
                        self.controller.canvasLoadError = "已有涂鸦无法载入；关闭后会保留原记录。"
                        return
                    }
                    self.controller.remember(drawing, encoded: encoded)
                    canvas.drawing = drawing
                    self.lastEncoded = encoded
                    self.canvasReady = true
                    self.controller.canvasReady = true
                    self.controller.canvasLoadError = nil
                    canvas.isDrawingReady = true
                    canvas.isUserInteractionEnabled = self.parent.isActive
                    if self.parent.isActive, !self.parent.usesSharedDrawingToolbar {
                        canvas.becomeFirstResponder()
                    }
                    self.controller.hasPendingDrawingPublish = false
                    LibraryPerformanceLog.mark("doodle.canvas.attach", since: decodeStart)
                }
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard let canvas = canvasView as? InteractivePencilCanvasView,
                  canvas.isDrawingReady, canvasReady else { return }
            drawingChanged = true
            drawingRevision += 1
            if !controller.hasPendingDrawingPublish {
                controller.hasPendingDrawingPublish = true
            }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            isUsingDrawingTool = true
            cancelScheduledStrokePublication()
            if parent.usesSharedDrawingToolbar, !canvasView.isFirstResponder {
                canvasView.becomeFirstResponder()
            }
            parent.onBeginDrawing?()
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            isUsingDrawingTool = false
            guard drawingChanged else { return }
            guard parent.batchesStrokePublications else {
                publish(canvasView)
                return
            }
            cancelScheduledStrokePublication()
            let work = DispatchWorkItem { [weak self, weak canvasView] in
                guard let self, let canvasView, self.drawingChanged else { return }
                self.publish(canvasView)
            }
            scheduledStrokePublication = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
        }

        private func cancelScheduledStrokePublication() {
            scheduledStrokePublication?.cancel()
            scheduledStrokePublication = nil
        }

        func publish(
            _ canvas: PKCanvasView,
            userInitiated: Bool = false,
            completion: (() -> Void)? = nil
        ) {
            cancelScheduledStrokePublication()
            guard let interactiveCanvas = canvas as? InteractivePencilCanvasView,
                  interactiveCanvas.isDrawingReady,
                  canvasReady,
                  controller.canvasReady else {
                completion?()
                return
            }
            let revision = drawingRevision
            let targetRevision = controller.drawingLoadRevision
            let generation = loadGeneration
            let includesUserEdit = userInitiated || drawingChanged

            if var active = activePublication,
               active.drawingRevision == revision,
               active.loadGeneration == generation,
               active.controllerLoadRevision == targetRevision,
               latestPendingPublication == nil {
                active.includesUserEdit = active.includesUserEdit || includesUserEdit
                if let completion { active.completions.append(completion) }
                activePublication = active
                controller.hasPendingDrawingPublish = true
                return
            }
            if var pending = latestPendingPublication,
               pending.drawingRevision == revision,
               pending.loadGeneration == generation,
               pending.controllerLoadRevision == targetRevision {
                pending.includesUserEdit = pending.includesUserEdit || includesUserEdit
                if let completion { pending.completions.append(completion) }
                latestPendingPublication = pending
                return
            }

            var completions = latestPendingPublication?.completions ?? []
            latestPendingPublication = nil
            if var active = activePublication,
               active.loadGeneration == generation,
               active.controllerLoadRevision == targetRevision {
                completions.insert(contentsOf: active.completions, at: 0)
                active.completions = []
                activePublication = active
            }
            if let completion { completions.append(completion) }

            let snapshot = PencilDrawingPublishSnapshot(
                id: UUID(),
                drawing: canvas.drawing,
                drawingRevision: revision,
                loadGeneration: generation,
                controllerLoadRevision: targetRevision,
                includesUserEdit: includesUserEdit,
                completions: completions
            )
            controller.hasPendingDrawingPublish = true
            if activePublication == nil {
                startPublication(snapshot, canvas: canvas)
            } else {
                latestPendingPublication = snapshot
            }
        }

        func flushForDismantle(_ canvas: InteractivePencilCanvasView) {
            isUsingDrawingTool = false
            cancelScheduledStrokePublication()
            if let action = controller.action {
                if action.kind == .commit {
                    if lastActionID != action.id {
                        lastActionID = action.id
                        publish(canvas) {
                            self.controller.finishAction(action.id)
                            action.completion?()
                        }
                    }
                    return
                }
                controller.finishAction(action.id)
                if controller.action != nil {
                    flushForDismantle(canvas)
                    return
                }
            }
            if drawingChanged || controller.hasPendingDrawingPublish {
                publish(canvas)
            }
        }

        private func startPublication(
            _ snapshot: PencilDrawingPublishSnapshot,
            canvas: PKCanvasView?
        ) {
            activePublication = snapshot
            let serializeStart = ProcessInfo.processInfo.systemUptime
            let drawing = snapshot.drawing
            let snapshotID = snapshot.id
            publishQueue.async { [self, weak canvas] in
                let value = drawing.strokes.isEmpty ? "" : drawing.dataRepresentation().base64EncodedString()
                LibraryPerformanceLog.mark("doodle.canvas.serialize", since: serializeStart)
                DispatchQueue.main.async { [self, weak canvas] in
                    finishPublication(id: snapshotID, encoded: value, canvas: canvas)
                }
            }
        }

        private func finishPublication(
            id: UUID,
            encoded: String,
            canvas: PKCanvasView?
        ) {
            guard let completed = activePublication, completed.id == id else { return }
            activePublication = nil

            guard isCurrentPublicationTarget(completed) else {
                complete(completed.completions)
                startPendingPublicationIfCurrent(canvas: canvas)
                return
            }

            if var pending = latestPendingPublication {
                latestPendingPublication = nil
                guard isCurrentPublicationTarget(pending) else {
                    complete(completed.completions)
                    complete(pending.completions)
                    return
                }
                pending.completions.insert(contentsOf: completed.completions, at: 0)
                if pending.drawingRevision == drawingRevision {
                    startPublication(pending, canvas: canvas)
                } else if let canvas {
                    startLatestPublication(from: canvas, completions: pending.completions)
                } else {
                    complete(pending.completions)
                }
                return
            }

            guard completed.drawingRevision == drawingRevision else {
                if parent.batchesStrokePublications, completed.completions.isEmpty,
                   isUsingDrawingTool || scheduledStrokePublication != nil { return }
                if let canvas {
                    startLatestPublication(from: canvas, completions: completed.completions)
                } else {
                    complete(completed.completions)
                }
                return
            }

            controller.remember(completed.drawing, encoded: encoded)
            if completed.includesUserEdit, encoded != lastEncoded {
                controller.noteUserDrawingPublished()
            }
            lastEncoded = encoded
            requestedEncoded = encoded
            requestedRevision = completed.controllerLoadRevision
            parent.encodedData = encoded
            drawingChanged = false
            controller.hasPendingDrawingPublish = false
            complete(completed.completions)
        }

        private func startPendingPublicationIfCurrent(canvas: PKCanvasView?) {
            guard let pending = latestPendingPublication else { return }
            latestPendingPublication = nil
            guard isCurrentPublicationTarget(pending) else {
                complete(pending.completions)
                return
            }
            if pending.drawingRevision == drawingRevision {
                startPublication(pending, canvas: canvas)
            } else if let canvas {
                startLatestPublication(from: canvas, completions: pending.completions)
            } else {
                complete(pending.completions)
            }
        }

        private func startLatestPublication(from canvas: PKCanvasView, completions: [() -> Void]) {
            guard let interactiveCanvas = canvas as? InteractivePencilCanvasView,
                  interactiveCanvas.isDrawingReady,
                  canvasReady,
                  controller.canvasReady else {
                complete(completions)
                return
            }
            startPublication(
                PencilDrawingPublishSnapshot(
                    id: UUID(),
                    drawing: canvas.drawing,
                    drawingRevision: drawingRevision,
                    loadGeneration: loadGeneration,
                    controllerLoadRevision: controller.drawingLoadRevision,
                    includesUserEdit: drawingChanged,
                    completions: completions
                ),
                canvas: canvas
            )
        }

        private func isCurrentPublicationTarget(_ snapshot: PencilDrawingPublishSnapshot) -> Bool {
            snapshot.loadGeneration == loadGeneration
                && snapshot.controllerLoadRevision == controller.drawingLoadRevision
        }

        private func complete(_ completions: [() -> Void]) {
            completions.forEach { $0() }
        }

        func restore(_ drawing: PKDrawing, on canvas: PKCanvasView) {
            canvas.drawing = drawing
            publish(canvas)
        }
    }
}

private final class InteractivePencilCanvasView: PKCanvasView {
    var shouldBecomeFirstResponder = false
    var isDrawingReady = false
    var usesSharedDrawingToolbar = false
    private lazy var paneUndoManager = UndoManager()

    override var undoManager: UndoManager? {
        usesSharedDrawingToolbar ? paneUndoManager : super.undoManager
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        isUserInteractionEnabled = isDrawingReady && shouldBecomeFirstResponder
        if #available(iOS 18.0, *) { isDrawingEnabled = true }
        guard shouldBecomeFirstResponder, !usesSharedDrawingToolbar else { return }
        DispatchQueue.main.async { [weak self] in self?.becomeFirstResponder() }
    }
}

enum PencilDrawingCompatibility {
    static func previewDataURL(encodedData: String, maximumPixelDimension: CGFloat? = nil) -> String {
        guard let data = Data(base64Encoded: encodedData),
              let drawing = try? PKDrawing(data: data),
              !drawing.bounds.isEmpty else { return "" }
        let bounds = drawing.bounds.insetBy(dx: -18, dy: -18)
        let longestEdge = max(bounds.width, bounds.height)
        guard longestEdge.isFinite, longestEdge > 0 else { return "" }
        let scale = maximumPixelDimension.map { min(2, $0 / longestEdge) } ?? 2
        let image = drawing.image(from: bounds, scale: scale)
        guard let png = image.pngData() else { return "" }
        return "data:image/png;base64,\(png.base64EncodedString())"
    }
}

struct NativePencilDrawingPreview: UIViewRepresentable {
    let encodedData: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView(frame: .zero)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isUserInteractionEnabled = false
        canvas.isScrollEnabled = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.bounces = false
        canvas.bouncesZoom = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .never
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.load(encodedData, into: canvas)
    }

    final class Coordinator {
        private var requestedData: String?
        private var requestID = UUID()

        func load(_ encodedData: String, into canvas: PKCanvasView) {
            guard requestedData != encodedData else { return }
            requestedData = encodedData
            let requestID = UUID()
            self.requestID = requestID

            guard !encodedData.isEmpty else {
                canvas.drawing = PKDrawing()
                return
            }

            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak canvas] in
                let drawing = Data(base64Encoded: encodedData).flatMap { try? PKDrawing(data: $0) }
                DispatchQueue.main.async {
                    guard let self, let canvas, self.requestID == requestID else { return }
                    canvas.drawing = drawing ?? PKDrawing()
                }
            }
        }
    }
}
