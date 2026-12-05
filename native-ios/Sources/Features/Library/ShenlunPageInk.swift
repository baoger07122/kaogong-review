import PencilKit
import SwiftUI

@MainActor
final class ShenlunPageInk: ObservableObject {
    @Published var data = ""
    let controller = PencilDrawingController()
    var lastSaved = ""
    var previewed = ""
    var autosave: Task<Void, Never>?
    var pendingWrite: Task<Void, Error>?

    func load(_ drawing: PKDrawing?, encoded: String) {
        autosave?.cancel()
        controller.beginDrawingReload()
        controller.invalidateDecodedDrawing()
        if let drawing { controller.remember(drawing, encoded: encoded) }
        lastSaved = encoded
        previewed = encoded
        data = encoded
    }
}

struct ShenlunPageInkCanvas: View {
    @ObservedObject var ink: ShenlunPageInk
    let active: Bool
    let height: CGFloat
    let onChange: () -> Void

    var body: some View {
        NativePencilDrawingEditor(
            encodedData: $ink.data, transparentBackground: true, isActive: active,
            minimumCanvasHeight: height, settingsPanelPresentedExternally: true,
            controller: ink.controller, usesSharedDrawingToolbar: true, batchesStrokePublications: true
        )
        .opacity(active ? 1 : 0)
        .allowsHitTesting(active)
        .accessibilityHidden(!active)
        .onChange(of: ink.data) { _, _ in onChange() }
    }
}

struct ShenlunInkSettingsOverlay: View {
    @ObservedObject var controller: PencilDrawingController
    let active: Bool

    var body: some View {
        if active, controller.showSettings {
            NativePencilDrawingSettingsPanel(controller: controller)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
