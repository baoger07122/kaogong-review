import SwiftUI
import UIKit

enum LibraryDoodlePane: String, CaseIterable, Hashable {
    case material
    case question
}

enum LibraryDoodleLayoutDirection: String, CaseIterable, Hashable {
    case horizontal
    case vertical
}

@MainActor
final class LibraryDoodleRecoveryBackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "LibraryDoodleRecovery") { [weak self] in
            Task { @MainActor in self?.finish() }
        }
    }

    func finish() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

struct LibraryDoodleCanvasFrameOwner: Hashable {
    let targetRecordID: String
    let canvasHostID: String
    let presentationGeneration: Int
    let drawingLoadRevision: Int
    let pane: LibraryDoodlePane?
    let layoutDirection: LibraryDoodleLayoutDirection?
}

struct LibraryDoodleCanvasFrameReport: Equatable {
    let owner: LibraryDoodleCanvasFrameOwner
    let frame: CGRect
}

@MainActor
private final class LibraryOneShotDisplayLink: NSObject {
    private var displayLink: CADisplayLink?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    func schedule() {
        let link = CADisplayLink(target: self, selector: #selector(didDisplayFrame(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    func cancel() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func didDisplayFrame(_ link: CADisplayLink) {
        link.invalidate()
        displayLink = nil
        action()
    }
}

@MainActor
final class LibraryDoodleSession: ObservableObject {
    private typealias SaveHandler = (String, Bool, Int, Int) async -> String?

    private struct DismissedDrawingSave {
        let data: String
        let legacyPreviewCleared: Bool
        let generation: Int
        let drawingRevision: Int
        let recordID: String?
        let handler: SaveHandler?
        let reopenOnFailure: Bool
        let completion: ((String?) -> Void)?
    }

    @Published var isPresented = false
    @Published private(set) var isCanvasActivationReady = false
    @Published var saveError: String?
    @Published private(set) var isLoadingDrawing = false
    @Published private(set) var targetRecordID: String?
    @Published private(set) var presentationSource = "unknown"
    @Published private(set) var isSplitDrawingSession = false
    @Published private(set) var splitCanvasFrames: [LibraryDoodlePane: LibraryDoodleCanvasFrameReport] = [:]
    @Published private(set) var splitDrawingValues: [String: String] = [:]
    @Published private(set) var splitDrawingRecordID: String?
    @Published private(set) var splitDrawingLayoutDirection: LibraryDoodleLayoutDirection = .vertical
    @Published private(set) var hasPendingSplitDrawingChanges = false
    let canvas = LibraryDoodleCanvasState()
    let splitQuestionController = PencilDrawingController()
    private var lastUsedSplitPane: LibraryDoodlePane = .material
    private var saveHandler: SaveHandler?
    @Published private(set) var isDismissing = false
    private var exitsBeforeEncoding = false
    private var failedCloseSave: DismissedDrawingSave?
    private var splitDrawingBaseline: [String: String] = [:]
    private var drawingLoadFailed = false
    private var drawingLoadDataReceived = false
    private(set) var presentationGeneration = 0
    private(set) var activeCanvasHostID: String?
    private var splitCanvasHostNamespace: String?
    private var drawingLoadTask: Task<Void, Never>?
    private var drawingRevisionAtPresentation = 0
    private var presentationStartedAt: TimeInterval?
    private var didLogCanvasFrame = false
    private var didLogCanvasInteractive = false
    private var pendingFirstFrameCallback: LibraryOneShotDisplayLink?
    private var pendingToolbarFrameCallback: LibraryOneShotDisplayLink?
    private var onFirstCanvasFrame: (() -> Void)?
    private var pendingCanvasActivation: (recordID: String, generation: Int, drawingData: String, legacyPreviewDataURL: String, hostID: String?, reuseLoadedCanvas: Bool)?
    private(set) var mountedCanvasHostID: String?
    private var mountedSplitCanvasHostIDs: Set<String> = []

    var userDrawingRevision: Int {
        canvas.controller.userDrawingRevision + (isSplitDrawingSession ? splitQuestionController.userDrawingRevision : 0)
    }

    private var drawingControllers: [PencilDrawingController] {
        isSplitDrawingSession ? [canvas.controller, splitQuestionController] : [canvas.controller]
    }

    var hasPendingDrawingPublish: Bool { drawingControllers.contains { $0.needsCloseCapture } }

    var hasUnsavedDrawingChanges: Bool {
        canvas.controller.userDrawingRevision > drawingRevisionAtPresentation
            || canvas.controller.legacyPreviewCleared
            || hasPendingSplitDrawingChanges
    }

    var canRetryCloseSave: Bool { failedCloseSave != nil }
    var waitsForCloseFeedback: Bool { !exitsBeforeEncoding }
    var showsInteractionOverlay: Bool { isPresented && !(isDismissing && exitsBeforeEncoding) }

    func present(
        targetRecordID: String,
        drawingData: String,
        legacyPreviewDataURL: String,
        isLoadingDrawing: Bool = false,
        source: String,
        isSplitDrawing: Bool = false,
        splitDrawingValues: [String: String] = [:],
        splitDrawingBaseline: [String: String] = [:],
        splitDrawingLayoutDirection: LibraryDoodleLayoutDirection = .vertical,
        interactionStartedAt: TimeInterval? = nil,
        onFirstCanvasFrame: (() -> Void)? = nil,
        deferCanvasActivation: Bool = false,
        canvasHostID: String? = nil,
        splitCanvasHostNamespace: String? = nil,
        exitsBeforeEncoding: Bool = false,
        onSave: @escaping (String, Bool, Int, Int) async -> String?
    ) {
        guard !isPresented, !isDismissing, !canRetryCloseSave else { return }
        let preparationStart = ProcessInfo.processInfo.systemUptime
        let interactionStart = interactionStartedAt ?? preparationStart
        let canReuseOrdinaryCanvas = deferCanvasActivation
            && !isSplitDrawing
            && self.targetRecordID == targetRecordID
            && mountedCanvasHostID == canvasHostID
            && canvas.controller.canvasReady
            && !canvas.controller.hasPendingDrawingPublish
            && canvas.drawingData == drawingData
            && canvas.legacyPreviewDataURL == legacyPreviewDataURL
        let canReuseSplitCanvas = deferCanvasActivation && isSplitDrawing
            && splitDrawingRecordID == targetRecordID
            && self.splitDrawingLayoutDirection == splitDrawingLayoutDirection
            && self.splitDrawingValues == splitDrawingValues
            && hasLoadedSplitCanvases(
                recordID: targetRecordID, layout: splitDrawingLayoutDirection, namespace: splitCanvasHostNamespace
            )
        let canReuseLoadedCanvas = canReuseOrdinaryCanvas || canReuseSplitCanvas
        drawingLoadTask?.cancel()
        drawingLoadTask = nil
        presentationGeneration &+= 1
        saveError = nil
        self.exitsBeforeEncoding = exitsBeforeEncoding
        isDismissing = false
        drawingLoadFailed = false
        drawingLoadDataReceived = false
        self.isLoadingDrawing = isLoadingDrawing
        presentationSource = source
        isSplitDrawingSession = isSplitDrawing
        lastUsedSplitPane = .material
        activeCanvasHostID = canvasHostID ?? targetRecordID
        self.splitCanvasHostNamespace = isSplitDrawing ? splitCanvasHostNamespace : nil
        if isSplitDrawing {
            let keepPendingValues = hasPendingSplitDrawingChanges && splitDrawingRecordID == targetRecordID
            if !keepPendingValues {
                self.splitDrawingValues = splitDrawingValues
                self.splitDrawingBaseline = splitDrawingBaseline.isEmpty ? splitDrawingValues : splitDrawingBaseline
            }
            self.splitDrawingRecordID = targetRecordID
            self.splitDrawingLayoutDirection = splitDrawingLayoutDirection
            hasPendingSplitDrawingChanges = !pendingSplitDrawingValues().isEmpty
        } else if !(hasPendingSplitDrawingChanges && splitDrawingRecordID == targetRecordID) {
            clearSplitDrawingSession()
        }
        presentationStartedAt = interactionStart
        didLogCanvasFrame = false
        didLogCanvasInteractive = false
        pendingFirstFrameCallback = nil
        self.onFirstCanvasFrame = onFirstCanvasFrame
        self.targetRecordID = targetRecordID
        invalidateCanvasFrame()
        if !canReuseLoadedCanvas {
            canvas.controller.canvasReady = false
            canvas.controller.canvasLoadError = nil
        }
        saveHandler = onSave
        if deferCanvasActivation {
            isCanvasActivationReady = false
            pendingCanvasActivation = (
                targetRecordID,
                presentationGeneration,
                drawingData,
                legacyPreviewDataURL,
                canvasHostID,
                canReuseLoadedCanvas
            )
        } else {
            canvas.drawingData = drawingData
            canvas.legacyPreviewDataURL = legacyPreviewDataURL
            canvas.controller.prepareForPresentation()
            prepareSplitQuestionCanvas()
            drawingRevisionAtPresentation = canvas.controller.userDrawingRevision
            isCanvasActivationReady = true
            LibraryPerformanceLog.mark("doodle.present.prepare", since: preparationStart)
        }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isPresented = true }
        LibraryPerformanceLog.mark("doodle.overlay-state", since: interactionStart)
    }

    func noteToolbarMounted() {
        guard isPresented, let presentationStartedAt else { return }
        guard let pendingCanvasActivation else { return }
        let recordID = pendingCanvasActivation.recordID
        let generation = pendingCanvasActivation.generation
        LibraryPerformanceLog.mark("doodle.toolbar-mounted", since: presentationStartedAt)
        pendingToolbarFrameCallback?.cancel()
        let callback = LibraryOneShotDisplayLink { [weak self] in
            guard let self,
                  self.isPresented,
                  self.presentationGeneration == generation,
                  self.targetRecordID == recordID,
                  let startedAt = self.presentationStartedAt else { return }
            LibraryPerformanceLog.mark("doodle.tap-to-toolbar-first-frame", since: startedAt)
            self.pendingToolbarFrameCallback = nil
            self.activateDeferredCanvas(recordID: recordID, generation: generation)
        }
        pendingToolbarFrameCallback = callback
        callback.schedule()
    }

    func noteCanvasHostMounted(_ hostID: String) {
        mountedCanvasHostID = hostID
        LibraryPerformanceLog.event("doodle.canvas-host-mounted id=\(LibraryPerformanceLog.shortIdentifier(hostID))")
        if isPresented, isCanvasActivationReady, let presentationStartedAt {
            LibraryPerformanceLog.mark("doodle.tap-to-canvas-mounted", since: presentationStartedAt)
        }
    }

    func noteCanvasHostUnmounted(_ hostID: String) {
        guard mountedCanvasHostID == hostID else { return }
        mountedCanvasHostID = nil
    }

    func shouldMountCanvas(for recordID: String, hostID: String) -> Bool {
        targetRecordID == recordID && (isCanvasActivationReady || mountedCanvasHostID == hostID)
    }

    static func splitHostID(namespace: String, recordID: String, layout: LibraryDoodleLayoutDirection, pane: LibraryDoodlePane) -> String {
        "\(namespace)|\(recordID)|split|\(layout.rawValue)|\(pane.rawValue)"
    }

    func noteSplitCanvasMounted(_ hostID: String) {
        mountedSplitCanvasHostIDs.insert(hostID)
    }

    func noteSplitCanvasUnmounted(_ hostID: String) {
        mountedSplitCanvasHostIDs.remove(hostID)
    }

    func retainsSplitCanvas(for recordID: String, layout: LibraryDoodleLayoutDirection, hostID: String) -> Bool {
        targetRecordID == recordID && splitDrawingRecordID == recordID
            && splitDrawingLayoutDirection == layout && mountedSplitCanvasHostIDs.contains(hostID)
    }

    private func hasLoadedSplitCanvases(recordID: String, layout: LibraryDoodleLayoutDirection, namespace: String?) -> Bool {
        guard let namespace else { return false }
        return LibraryDoodlePane.allCases.allSatisfy { pane in
            let host = Self.splitHostID(namespace: namespace, recordID: recordID, layout: layout, pane: pane)
            let controller = drawingController(for: pane)
            return mountedSplitCanvasHostIDs.contains(host) && controller.canvasReady && !controller.needsCloseCapture
        }
    }

    func isCurrentCanvasFrameOwner(_ owner: LibraryDoodleCanvasFrameOwner) -> Bool {
        guard isPresented,
              targetRecordID == owner.targetRecordID,
              presentationGeneration == owner.presentationGeneration else { return false }

        if let pane = owner.pane {
            guard isSplitDrawingSession, let namespace = splitCanvasHostNamespace,
                  splitDrawingRecordID == owner.targetRecordID,
                  splitDrawingLayoutDirection == owner.layoutDirection else { return false }
            let hostID = Self.splitHostID(
                namespace: namespace, recordID: owner.targetRecordID, layout: splitDrawingLayoutDirection, pane: pane
            )
            return owner.canvasHostID == hostID
                && drawingController(for: pane).drawingLoadRevision == owner.drawingLoadRevision
        }

        return owner.layoutDirection == nil && !isSplitDrawingSession && activeCanvasHostID == owner.canvasHostID
            && canvas.controller.drawingLoadRevision == owner.drawingLoadRevision
    }

    func readyCanvasFrames() -> [CGRect] {
        guard isCanvasActivationReady, !isLoadingDrawing else { return [] }
        return readyFrameReports().map(\.frame)
    }

    private func readyFrameReports() -> [LibraryDoodleCanvasFrameReport] {
        let reports = isSplitDrawingSession
            ? Array(splitCanvasFrames.values)
            : [canvas.canvasFrameReport].compactMap { $0 }
        return reports.filter { report in
            let controller = report.owner.pane.map { drawingController(for: $0) } ?? canvas.controller
            return controller.canvasReady && isCurrentCanvasFrameOwner(report.owner)
        }
    }

    @discardableResult
    func updateCanvasFrame(_ frame: CGRect, ownedBy owner: LibraryDoodleCanvasFrameOwner) -> Bool {
        guard isCurrentCanvasFrameOwner(owner), !frame.isNull, !frame.isEmpty else { return false }
        let report = LibraryDoodleCanvasFrameReport(owner: owner, frame: frame)
        if let pane = owner.pane {
            if splitCanvasFrames[pane] != report { splitCanvasFrames[pane] = report }
        } else {
            canvas.canvasFrameReport = report
        }
        return true
    }

    func invalidateCanvasFrame(ownedBy owner: LibraryDoodleCanvasFrameOwner? = nil) {
        if let pane = owner?.pane {
            if splitCanvasFrames[pane]?.owner == owner { splitCanvasFrames[pane] = nil }
            return
        }
        if owner == nil, !splitCanvasFrames.isEmpty { splitCanvasFrames = [:] }
        guard owner == nil || canvas.canvasFrameReport?.owner == owner else { return }
        canvas.canvasFrameReport = nil
    }

    private func activateDeferredCanvas(recordID: String, generation: Int) {
        guard let pending = pendingCanvasActivation,
              pending.recordID == recordID,
              pending.generation == generation,
              isPresented,
              targetRecordID == recordID,
              presentationGeneration == generation else { return }
        let activationStart = ProcessInfo.processInfo.systemUptime
        let hostsReady = isSplitDrawingSession
            ? hasLoadedSplitCanvases(recordID: recordID, layout: splitDrawingLayoutDirection, namespace: splitCanvasHostNamespace)
            : (mountedCanvasHostID == pending.hostID && canvas.controller.canvasReady && !canvas.controller.needsCloseCapture)
        let canReuse = pending.reuseLoadedCanvas && hostsReady
        canvas.controller.prepareForPresentation(
            preservingLoadedDrawing: canReuse,
            persistToolSelection: false
        )
        if !canReuse {
            canvas.drawingData = pending.drawingData
            canvas.legacyPreviewDataURL = pending.legacyPreviewDataURL
        }
        prepareSplitQuestionCanvas(preservingLoadedDrawing: canReuse)
        drawingRevisionAtPresentation = canvas.controller.userDrawingRevision
        pendingCanvasActivation = nil
        isCanvasActivationReady = true
        if let presentationStartedAt {
            LibraryPerformanceLog.mark("doodle.tap-to-canvas-activation", since: presentationStartedAt)
        }
        LibraryPerformanceLog.mark("doodle.canvas-prepare", since: activationStart)
        LibraryPerformanceLog.mark(canReuse ? "doodle.canvas-reuse-activation" : "doodle.canvas-activation", since: activationStart)
    }

    func drawingController(for pane: LibraryDoodlePane) -> PencilDrawingController {
        pane == .material ? canvas.controller : splitQuestionController
    }

    private func prepareSplitQuestionCanvas(preservingLoadedDrawing: Bool = false) {
        guard isSplitDrawingSession else { return }
        splitQuestionController.prepareForPresentation(
            preservingLoadedDrawing: preservingLoadedDrawing, persistToolSelection: false
        )
        synchronizeSplitTools()
    }

    func synchronizeSplitTools() {
        guard isSplitDrawingSession else { return }
        splitQuestionController.applyToolSettings(canvas.controller.toolSettings)
    }

    func noteSplitPaneUsed(_ pane: LibraryDoodlePane) {
        guard isPresented, isSplitDrawingSession else { return }
        lastUsedSplitPane = pane
    }

    func undoDrawing() {
        let controller = isSplitDrawingSession ? drawingController(for: lastUsedSplitPane) : canvas.controller
        guard controller.canvasReady else { return }
        controller.undo()
    }

    func clearDrawing() {
        let controller = isSplitDrawingSession ? drawingController(for: lastUsedSplitPane) : canvas.controller
        guard controller.canvasReady else { return }
        controller.requestClear()
    }

    func splitDrawingData(for pane: LibraryDoodlePane, layout: LibraryDoodleLayoutDirection) -> String {
        splitDrawingValues[Self.splitDrawingStorageKey(pane: pane, layout: layout)] ?? ""
    }

    func updateSplitDrawingData(
        _ drawingData: String,
        for pane: LibraryDoodlePane,
        layout: LibraryDoodleLayoutDirection,
        recordID: String
    ) {
        guard splitDrawingRecordID == recordID, targetRecordID == recordID,
              splitDrawingLayoutDirection == layout else { return }
        let key = Self.splitDrawingStorageKey(pane: pane, layout: layout)
        guard splitDrawingValues[key] != drawingData else { return }
        var values = splitDrawingValues
        values[key] = drawingData
        splitDrawingValues = values
        hasPendingSplitDrawingChanges = !pendingSplitDrawingValues().isEmpty
    }

    func pendingSplitDrawingValues() -> [String: String] {
        Dictionary(uniqueKeysWithValues: splitDrawingValues.compactMap { key, value in
            splitDrawingBaseline[key] == value ? nil : (key, value)
        })
    }

    func splitDrawingBaselineValues() -> [String: String] {
        splitDrawingBaseline
    }

    func markSplitDrawingValuesSaved(_ values: [String: String]) {
        splitDrawingBaseline.merge(values) { _, savedValue in savedValue }
        hasPendingSplitDrawingChanges = !pendingSplitDrawingValues().isEmpty
    }

    static func splitDrawingStorageKey(
        pane: LibraryDoodlePane,
        layout: LibraryDoodleLayoutDirection
    ) -> String {
        "\(layout.rawValue).\(pane.rawValue)"
    }

    func commitCurrentDrawing(_ completion: @escaping () -> Void) {
        guard isPresented else { completion(); return }
        _ = publishDrawings(fastClose: false, completion)
    }

    private func publishDrawings(fastClose: Bool, _ completion: @escaping () -> Void) -> Bool {
        let pending = drawingControllers.filter { $0.needsCloseCapture }
        guard !pending.isEmpty else { completion(); return false }
        var remaining = pending.count
        var capturedAll = fastClose
        let finish = {
            remaining -= 1
            if remaining == 0 { completion() }
        }
        for controller in pending {
            if fastClose, controller.captureForClose(finish) { continue }
            capturedAll = false
            controller.commit(finish)
        }
        return capturedAll
    }

    func completeDrawingLoad(_ drawingData: String) {
        guard isPresented, isLoadingDrawing else { return }
        drawingLoadTask = nil
        drawingLoadDataReceived = true
        canvas.controller.beginDrawingReload()
        canvas.drawingData = drawingData
        noteCanvasInteractive()
    }

    func failDrawingLoad(_ message: String) {
        guard isPresented, isLoadingDrawing else { return }
        drawingLoadTask = nil
        isLoadingDrawing = false
        drawingLoadFailed = true
        canvas.controller.canvasLoadError = message
    }

    func beginDrawingLoad(
        recordID: String,
        startedAt: TimeInterval,
        loader: @escaping () async throws -> String,
        onLoaded: @escaping (String) -> Void = { _ in }
    ) {
        guard isPresented, isLoadingDrawing, targetRecordID == recordID else { return }
        drawingLoadTask?.cancel()
        let generation = presentationGeneration
        drawingLoadTask = Task { @MainActor [weak self] in
            do {
                let drawing = try await loader()
                guard let self, !Task.isCancelled,
                      self.presentationGeneration == generation,
                      self.isPresented,
                      self.targetRecordID == recordID,
                      self.isLoadingDrawing else { return }
                LibraryPerformanceLog.mark("doodle.read.background-result", since: startedAt)
                onLoaded(drawing)
                self.completeDrawingLoad(drawing)
            } catch {
                guard let self, !Task.isCancelled,
                      self.presentationGeneration == generation,
                      self.isPresented,
                      self.targetRecordID == recordID,
                      self.isLoadingDrawing else { return }
                self.failDrawingLoad("涂鸦读取失败：\(error.localizedDescription)")
            }
        }
    }

    func dismiss() {
        dismiss(reopenOnSaveFailure: true, completion: nil)
    }

    func dismiss(
        reopenOnSaveFailure: Bool,
        completion: ((String?) -> Void)?
    ) {
        guard isPresented, !isDismissing else { completion?(nil); return }
        invalidateCanvasFrame()
        if pendingCanvasActivation != nil {
            pendingCanvasActivation = nil
            pendingToolbarFrameCallback?.cancel()
            pendingToolbarFrameCallback = nil
            saveHandler = nil
            finishDismissal()
            clearSplitDrawingSession()
            completion?(nil)
            return
        }
        if isLoadingDrawing {
            let closeStart = ProcessInfo.processInfo.systemUptime
            drawingLoadTask?.cancel()
            drawingLoadTask = nil
            saveHandler = nil
            finishDismissal()
            clearSplitDrawingSession()
            isDismissing = false
            LibraryPerformanceLog.mark("doodle.close-while-loading", since: closeStart)
            completion?(nil)
            return
        }
        if drawingLoadFailed {
            saveHandler = nil
            finishDismissal()
            clearSplitDrawingSession()
            completion?(nil)
            return
        }
        let closeStart = ProcessInfo.processInfo.systemUptime
        LibraryPerformanceLog.mark("doodle.close-tap", since: closeStart)
        // Keep the last stroke and its save alive if the app backgrounds during close.
        let needsCapture = hasPendingDrawingPublish
        let backgroundTask = exitsBeforeEncoding && (hasUnsavedDrawingChanges || needsCapture)
            ? LibraryDoodleRecoveryBackgroundTask() : nil
        isDismissing = true
        if !showsInteractionOverlay {
            LibraryPerformanceLog.mark("doodle.close-to-touch-release", since: closeStart)
        }
        saveError = nil
        let handler = saveHandler
        let dismissalGeneration = presentationGeneration
        let dismissalTargetRecordID = targetRecordID
        let dismissalLoadRevisions = drawingControllers.map(\.drawingLoadRevision)
        let completeSnapshot: () -> Void = { [weak self] in
            guard let self,
                  self.isDismissing,
                  self.presentationGeneration == dismissalGeneration,
                  self.targetRecordID == dismissalTargetRecordID else {
                backgroundTask?.finish()
                return
            }
            guard self.drawingControllers.map(\.drawingLoadRevision) == dismissalLoadRevisions else {
                backgroundTask?.finish()
                let error = "涂鸦画布已切换，未能安全结束当前涂鸦。"
                self.saveError = error
                self.isDismissing = false
                completion?(error)
                return
            }
            let drawingData = self.canvas.drawingData
            let legacyPreviewCleared = self.canvas.controller.legacyPreviewCleared
            let drawingRevision = self.userDrawingRevision
            let hasChanges = self.hasUnsavedDrawingChanges
            LibraryPerformanceLog.mark("doodle.drawing-snapshot", since: closeStart)

            if self.isPresented {
                self.finishDismissal()
                LibraryPerformanceLog.mark("doodle.overlay-hidden", since: closeStart)
            }

            guard hasChanges else {
                backgroundTask?.finish()
                self.saveHandler = nil
                self.clearSplitDrawingSession(keepingLoadedCanvasValues: true)
                self.isDismissing = false
                LibraryPerformanceLog.mark("doodle.close-no-change", since: closeStart)
                completion?(nil)
                return
            }

            let save = DismissedDrawingSave(
                data: drawingData, legacyPreviewCleared: legacyPreviewCleared,
                generation: dismissalGeneration, drawingRevision: drawingRevision,
                recordID: dismissalTargetRecordID, handler: handler,
                reopenOnFailure: reopenOnSaveFailure, completion: completion
            )
            self.saveDismissedDrawing(save, backgroundTask: backgroundTask)
        }

        if !needsCapture {
            completeSnapshot()
        } else if publishDrawings(fastClose: exitsBeforeEncoding, completeSnapshot) {
            // The native coordinator owns the captured PKDrawing across view teardown.
            if isPresented {
                finishDismissal()
                LibraryPerformanceLog.mark("doodle.overlay-hidden", since: closeStart)
            }
        }
    }

    func retryCloseSave() {
        guard let failedCloseSave, !isDismissing else { return }
        isDismissing = true
        saveError = nil
        saveDismissedDrawing(failedCloseSave, backgroundTask: LibraryDoodleRecoveryBackgroundTask())
    }

    func discardFailedCloseSave() {
        guard canRetryCloseSave, !isDismissing else { return }
        failedCloseSave = nil
        saveHandler = nil
        clearSplitDrawingSession()
        saveError = nil
    }

    private func saveDismissedDrawing(
        _ save: DismissedDrawingSave,
        backgroundTask: LibraryDoodleRecoveryBackgroundTask?
    ) {
        Task { @MainActor [weak self] in
            defer { backgroundTask?.finish() }
            guard let self, self.presentationGeneration == save.generation,
                  self.targetRecordID == save.recordID else { return }
            let saveStart = ProcessInfo.processInfo.systemUptime
            if let error = await save.handler?(save.data, save.legacyPreviewCleared, save.generation, save.drawingRevision) {
                if self.exitsBeforeEncoding {
                    self.failedCloseSave = save
                } else if save.reopenOnFailure {
                    self.saveHandler = save.handler
                    self.presentationGeneration &+= 1
                    self.isCanvasActivationReady = true
                    self.isPresented = true
                } else {
                    self.saveHandler = nil
                    self.clearSplitDrawingSession(keepingPendingValues: true)
                }
                self.saveError = error
                self.isDismissing = false
                save.completion?(error)
                return
            }
            LibraryPerformanceLog.mark("doodle.save-handler", since: saveStart)
            self.failedCloseSave = nil
            self.saveHandler = nil
            self.clearSplitDrawingSession(keepingLoadedCanvasValues: true)
            self.isDismissing = false
            save.completion?(nil)
        }
    }

    private func clearSplitDrawingSession(
        keepingPendingValues: Bool = false,
        keepingLoadedCanvasValues: Bool = false
    ) {
        isSplitDrawingSession = false
        guard !keepingPendingValues || !hasPendingSplitDrawingChanges else { return }
        if keepingLoadedCanvasValues, splitDrawingRecordID == targetRecordID {
            hasPendingSplitDrawingChanges = false
            return
        }
        splitDrawingValues = [:]
        splitDrawingBaseline = [:]
        splitDrawingRecordID = nil
        splitDrawingLayoutDirection = .vertical
        hasPendingSplitDrawingChanges = false
    }

    func noteCanvasFramePreference() {
        guard isPresented, let presentationStartedAt else { return }
        if !didLogCanvasFrame {
            didLogCanvasFrame = true
            LibraryPerformanceLog.mark("doodle.canvas-frame-preference", since: presentationStartedAt)
            let generation = presentationGeneration
            let callback = LibraryOneShotDisplayLink { [weak self] in
                guard let self,
                      self.isPresented,
                      self.presentationGeneration == generation,
                      let presentationStartedAt = self.presentationStartedAt else { return }
                LibraryPerformanceLog.mark("doodle.canvas-first-frame", since: presentationStartedAt)
                let onFirstCanvasFrame = self.onFirstCanvasFrame
                self.onFirstCanvasFrame = nil
                self.pendingFirstFrameCallback = nil
                onFirstCanvasFrame?()
            }
            pendingFirstFrameCallback = callback
            callback.schedule()
        }
        noteCanvasInteractive()
    }

    func noteCanvasInteractive() {
        guard isPresented, isCanvasActivationReady, !didLogCanvasInteractive,
              !readyFrameReports().isEmpty,
              let presentationStartedAt else { return }
        guard !isLoadingDrawing || drawingLoadDataReceived else { return }
        isLoadingDrawing = false
        didLogCanvasInteractive = true
        LibraryPerformanceLog.mark("doodle.tap-to-canvas-ready", since: presentationStartedAt)
        LibraryPerformanceLog.mark("doodle.canvas-interactive", since: presentationStartedAt)
    }

    private func finishDismissal() {
        pendingFirstFrameCallback = nil
        pendingToolbarFrameCallback?.cancel()
        pendingToolbarFrameCallback = nil
        pendingCanvasActivation = nil
        onFirstCanvasFrame = nil
        isCanvasActivationReady = false
        canvas.controller.showSettings = false
        invalidateCanvasFrame()
        isLoadingDrawing = false
        drawingLoadFailed = false
        drawingLoadDataReceived = false

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isPresented = false }
        canvas.legacyPreviewDataURL = ""
    }
}

@MainActor
final class LibraryDoodleCanvasState: ObservableObject {
    @Published var drawingData = ""
    @Published var legacyPreviewDataURL = ""
    @Published var canvasFrameReport: LibraryDoodleCanvasFrameReport?
    let controller = PencilDrawingController()
}

struct LibraryDoodleOverlay: View {
    @ObservedObject var session: LibraryDoodleSession
    @ObservedObject private var canvas: LibraryDoodleCanvasState
    @ObservedObject private var controller: PencilDrawingController
    @ObservedObject private var questionController: PencilDrawingController
    @State private var showsDelayedLoadingIndicator = false

    init(session: LibraryDoodleSession) {
        self.session = session
        _canvas = ObservedObject(wrappedValue: session.canvas)
        _controller = ObservedObject(wrappedValue: session.canvas.controller)
        _questionController = ObservedObject(wrappedValue: session.splitQuestionController)
    }

    var body: some View {
        GeometryReader { proxy in
            let activeCanvasFrames = canvasPassThroughRects(in: proxy)
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.18)
                    .contentShape(Rectangle())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                LibraryDoodleInteractionShield(
                    passThroughRects: activeCanvasFrames
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(interactionShieldLabel)
                .accessibilityValue("presented=\(session.isPresented)|\(activeCanvasFrames.isEmpty ? "canvas-loading" : "canvas-ready")")
                .accessibilityIdentifier("library-doodle-interaction-shield")

                if let message = canvasError {
                    statusMessage(message)
                        .allowsHitTesting(false)
                } else if showsDelayedLoadingIndicator {
                    ProgressView("正在载入涂鸦")
                        .padding(12)
                        .background(.regularMaterial, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }

                toolbar
                    .padding(.top, max(proxy.safeAreaInsets.top + 5, 28))
                    .padding(.trailing, proxy.safeAreaInsets.trailing + 12)
                    .zIndex(1)

                if controller.showSettings {
                    let toolbarTop = max(proxy.safeAreaInsets.top + 5, 28)
                    let reservedTop = toolbarTop + 40 + 12
                    let availablePanelHeight = max(
                        0,
                        proxy.size.height - reservedTop - proxy.safeAreaInsets.bottom - 12
                    )
                    NativePencilDrawingSettingsPanel(
                        controller: controller,
                        includesSafeAreaBottomPadding: false
                    )
                        .transition(.opacity)
                        .frame(maxWidth: .infinity)
                        .frame(maxHeight: availablePanelHeight, alignment: .bottom)
                        .padding(.bottom, proxy.safeAreaInsets.bottom + 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .zIndex(2)
                }

                if let saveError = session.saveError {
                    statusMessage(saveError)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, proxy.safeAreaInsets.bottom + 18)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(.easeInOut(duration: 0.16), value: controller.showSettings)
        }
        .ignoresSafeArea()
        .allowsHitTesting(session.showsInteractionOverlay)
        .task(id: session.isPresented) {
            await updateDelayedLoadingIndicator(for: session.isPresented)
        }
        .onChange(of: controller.canvasReady) { _, _ in session.noteCanvasInteractive() }
        .onChange(of: questionController.canvasReady) { _, _ in session.noteCanvasInteractive() }
        .onChange(of: controller.toolSettings) { _, _ in session.synchronizeSplitTools() }
        .onAppear { session.noteToolbarMounted() }
    }

    private var waitingForCanvas: Bool {
        session.isLoadingDrawing || !controller.canvasReady
            || (session.isSplitDrawingSession && !questionController.canvasReady)
    }

    private var canvasError: String? {
        controller.canvasLoadError ?? (session.isSplitDrawingSession ? questionController.canvasLoadError : nil)
    }

    @MainActor
    private func updateDelayedLoadingIndicator(for isPresented: Bool) async {
        showsDelayedLoadingIndicator = false
        guard isPresented else { return }

        do {
            try await Task.sleep(nanoseconds: 180_000_000)
        } catch {
            return
        }
        guard !Task.isCancelled,
              session.isPresented,
              waitingForCanvas, canvasError == nil else { return }

        showsDelayedLoadingIndicator = true
        while session.isPresented,
              waitingForCanvas, canvasError == nil {
            do {
                try await Task.sleep(nanoseconds: 20_000_000)
            } catch {
                return
            }
        }
        guard !Task.isCancelled else { return }

        do {
            try await Task.sleep(nanoseconds: 160_000_000)
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        showsDelayedLoadingIndicator = false
    }

    private var toolbar: some View {
        let undoAction: (() -> Void)? = session.isSplitDrawingSession ? { session.undoDrawing() } : nil
        let clearAction: (() -> Void)? = session.isSplitDrawingSession ? { session.clearDrawing() } : nil
        return NativePencilDrawingToolbar<EmptyView>(
            controller: controller,
            toolsEnabled: session.isCanvasActivationReady,
            isClosing: session.isDismissing,
            closeIdentifier: "library-doodle-close",
            waitsForCloseFeedback: session.waitsForCloseFeedback,
            onUndo: undoAction,
            onClear: clearAction,
            onClose: { session.dismiss() }
        ) {
            EmptyView()
        }
    }

    private func statusMessage(_ value: String) -> some View {
        Text(value)
            .font(AppTheme.auxiliaryFont)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppTheme.danger.opacity(0.9), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func canvasPassThroughRects(in proxy: GeometryProxy) -> [CGRect] {
        let origin = proxy.frame(in: .global).origin
        let bounds = CGRect(origin: .zero, size: proxy.size)
        return session.readyCanvasFrames().compactMap { frame in
            let visible = frame.offsetBy(dx: -origin.x, dy: -origin.y).intersection(bounds)
            return visible.isNull || visible.isEmpty ? nil : visible
        }
    }

    private var interactionShieldLabel: String {
        canvasError ?? "涂鸦交互遮罩"
    }
}

/// Mounts PencilKit in the detail page's content coordinate space. The view is
/// attached to the scroll content instead of the window overlay; scrolling
/// therefore moves the text, images, and strokes together without serializing
/// the drawing on every offset change.
struct LibraryDoodleContentLayer: View {
    @ObservedObject var session: LibraryDoodleSession
    let targetRecordID: String
    private let hostIdentifier: String?
    private let batchesStrokePublications: Bool
    var minimumCanvasHeight: CGFloat = 260
    @ObservedObject private var canvas: LibraryDoodleCanvasState
    @ObservedObject private var controller: PencilDrawingController

    private var canvasFrameOwner: LibraryDoodleCanvasFrameOwner {
        LibraryDoodleCanvasFrameOwner(
            targetRecordID: targetRecordID,
            canvasHostID: canvasHostID,
            presentationGeneration: session.presentationGeneration,
            drawingLoadRevision: controller.drawingLoadRevision,
            pane: nil,
            layoutDirection: nil
        )
    }

    init(
        session: LibraryDoodleSession,
        targetRecordID: String,
        canvasHostID: String? = nil,
        minimumCanvasHeight: CGFloat = 260,
        batchesStrokePublications: Bool = false
    ) {
        self.session = session
        self.targetRecordID = targetRecordID
        hostIdentifier = canvasHostID
        self.minimumCanvasHeight = minimumCanvasHeight
        self.batchesStrokePublications = batchesStrokePublications
        _canvas = ObservedObject(wrappedValue: session.canvas)
        _controller = ObservedObject(wrappedValue: session.canvas.controller)
    }

    private var canvasHostID: String { hostIdentifier ?? targetRecordID }

    var body: some View {
        Group {
            if session.shouldMountCanvas(for: targetRecordID, hostID: canvasHostID) {
                GeometryReader { proxy in
                    NativePencilDrawingEditor(
                        encodedData: $canvas.drawingData,
                        legacyPreviewDataURL: canvas.legacyPreviewDataURL,
                        transparentBackground: true,
                        toolbarAtTop: false,
                        isActive: session.isPresented && session.isCanvasActivationReady,
                        minimumCanvasHeight: minimumCanvasHeight,
                        settingsPanelPresentedExternally: true,
                        controller: controller,
                        batchesStrokePublications: batchesStrokePublications,
                        onClose: session.dismiss
                    )
                    .onAppear { session.noteCanvasHostMounted(canvasHostID) }
                    .onDisappear { session.noteCanvasHostUnmounted(canvasHostID) }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .preference(
                        key: LibraryDoodleCanvasFramePreferenceKey.self,
                        value: [canvasFrameOwner: proxy.frame(in: .global)]
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: minimumCanvasHeight)
                .contentShape(Rectangle())
                .opacity(session.showsInteractionOverlay ? 1 : 0)
                .allowsHitTesting(session.showsInteractionOverlay && session.isCanvasActivationReady)
                .accessibilityHidden(!session.showsInteractionOverlay)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library-doodle-content-layer-\(targetRecordID)")
            }
        }
        .onPreferenceChange(LibraryDoodleCanvasFramePreferenceKey.self) { frames in
            guard let frame = frames[canvasFrameOwner] else {
                session.invalidateCanvasFrame(ownedBy: canvasFrameOwner)
                return
            }
            if session.updateCanvasFrame(frame, ownedBy: canvasFrameOwner) {
                session.noteCanvasFramePreference()
            }
        }
        .onDisappear {
            session.noteCanvasHostUnmounted(canvasHostID)
            session.invalidateCanvasFrame(ownedBy: canvasFrameOwner)
        }
    }
}

/// One of two active surfaces, attached to its own scrolling content.
struct LibraryDoodleSplitContentLayer: View {
    @ObservedObject var session: LibraryDoodleSession
    let targetRecordID: String
    let pane: LibraryDoodlePane
    let layoutDirection: LibraryDoodleLayoutDirection
    private let hostNamespace: String
    @Binding var drawingData: String
    var minimumCanvasHeight: CGFloat = 260
    @ObservedObject private var controller: PencilDrawingController

    private var frameOwner: LibraryDoodleCanvasFrameOwner {
        LibraryDoodleCanvasFrameOwner(
            targetRecordID: targetRecordID,
            canvasHostID: canvasHostID,
            presentationGeneration: session.presentationGeneration,
            drawingLoadRevision: controller.drawingLoadRevision,
            pane: pane,
            layoutDirection: layoutDirection
        )
    }

    private var canvasHostID: String {
        LibraryDoodleSession.splitHostID(
            namespace: hostNamespace, recordID: targetRecordID, layout: layoutDirection, pane: pane
        )
    }

    private var isActiveTarget: Bool {
        session.isPresented && session.isCanvasActivationReady
            && session.isSplitDrawingSession
            && session.targetRecordID == targetRecordID
            && session.splitDrawingRecordID == targetRecordID
            && session.splitDrawingLayoutDirection == layoutDirection
    }

    init(
        session: LibraryDoodleSession,
        targetRecordID: String,
        pane: LibraryDoodlePane,
        layoutDirection: LibraryDoodleLayoutDirection,
        drawingData: Binding<String>,
        hostNamespace: String = "split",
        minimumCanvasHeight: CGFloat = 260
    ) {
        self.session = session
        self.targetRecordID = targetRecordID
        self.pane = pane
        self.layoutDirection = layoutDirection
        self.hostNamespace = hostNamespace
        _drawingData = drawingData
        self.minimumCanvasHeight = minimumCanvasHeight
        _controller = ObservedObject(wrappedValue: session.drawingController(for: pane))
    }

    var body: some View {
        Group {
            if isActiveTarget || session.retainsSplitCanvas(for: targetRecordID, layout: layoutDirection, hostID: canvasHostID) {
                GeometryReader { proxy in
                    NativePencilDrawingEditor(
                        encodedData: $drawingData,
                        transparentBackground: true,
                        isActive: isActiveTarget,
                        minimumCanvasHeight: minimumCanvasHeight,
                        settingsPanelPresentedExternally: true,
                        controller: controller,
                        usesSharedDrawingToolbar: true,
                        batchesStrokePublications: true,
                        onBeginDrawing: { session.noteSplitPaneUsed(pane) }
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .preference(
                        key: LibraryDoodleCanvasFramePreferenceKey.self,
                        value: [frameOwner: proxy.frame(in: .global)]
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: minimumCanvasHeight)
                .contentShape(Rectangle())
                .opacity(isActiveTarget && session.showsInteractionOverlay ? 1 : 0)
                .allowsHitTesting(isActiveTarget && session.showsInteractionOverlay)
                .accessibilityHidden(!isActiveTarget || !session.showsInteractionOverlay)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library-doodle-split-layer-\(pane.rawValue)-\(targetRecordID)")
                .onAppear { session.noteSplitCanvasMounted(canvasHostID) }
                .onDisappear { session.noteSplitCanvasUnmounted(canvasHostID) }
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: minimumCanvasHeight)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .onPreferenceChange(LibraryDoodleCanvasFramePreferenceKey.self) { frames in
            guard isActiveTarget else { return }
            guard let frame = frames[frameOwner] else {
                clearCanvasFrameIfOwned()
                return
            }
            if session.updateCanvasFrame(frame, ownedBy: frameOwner) {
                session.noteCanvasFramePreference()
            }
        }
        .onChange(of: isActiveTarget) { _, isActive in
            guard !isActive else { return }
            clearCanvasFrameIfOwned()
        }
        .onDisappear(perform: clearCanvasFrameIfOwned)
    }

    private func clearCanvasFrameIfOwned() {
        session.invalidateCanvasFrame(ownedBy: frameOwner)
    }
}

private struct LibraryDoodleCanvasFramePreferenceKey: PreferenceKey {
    static var defaultValue: [LibraryDoodleCanvasFrameOwner: CGRect] = [:]

    static func reduce(value: inout [LibraryDoodleCanvasFrameOwner: CGRect], nextValue: () -> [LibraryDoodleCanvasFrameOwner: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

private struct LibraryDoodleInteractionShield: UIViewRepresentable {
    let passThroughRects: [CGRect]

    func makeUIView(context: Context) -> ShieldView {
        let view = ShieldView()
        view.backgroundColor = .clear
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: ShieldView, context: Context) {
        view.passThroughRects = passThroughRects
    }

    final class ShieldView: UIView {
        var passThroughRects: [CGRect] = []

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard super.point(inside: point, with: event) else { return false }
            return !passThroughRects.contains { $0.contains(point) }
        }
    }
}
