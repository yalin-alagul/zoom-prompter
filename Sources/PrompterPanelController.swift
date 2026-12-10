import AppKit
import SwiftUI

/// Owns a floating, non-activating NSPanel that stays on top of Zoom
/// (including full-screen Zoom) without stealing keyboard focus.
final class PrompterPanelController {
    private var panel: NSPanel?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 490),
                styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = "Zoom Prompter"
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.contentView = NSHostingView(rootView: PrompterPanelView(model: model))
            panel.contentMinSize = NSSize(width: 440, height: 460)
            panel.center()
            panel.setFrameAutosaveName("PrompterPanel")
            self.panel = panel
        }
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
    }
}
