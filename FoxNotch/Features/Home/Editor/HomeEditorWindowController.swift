import AppKit
import SwiftUI

/// The Home Screen editor window. Edits a draft; the island keeps showing
/// the saved home screen until Save. Closing with unsaved changes asks.
@MainActor
final class HomeEditorWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private unowned let feature: HomeFeature

    init(feature: HomeFeature) {
        self.feature = feature
    }

    func show() {
        feature.layouts.beginEditing()
        if window == nil {
            let hosting = NSHostingController(rootView: HomeEditorView(
                feature: feature,
                close: { [weak self] in self?.window?.performClose(nil) },
                cancel: { [weak self] in self?.close() }
            ))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Home Screen"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 1080, height: 720))
            window.contentMinSize = NSSize(width: 980, height: 640)
            window.center()
            window.setFrameAutosaveName("FoxNotchHomeEditor")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closes without asking (Cancel, or the feature switched off):
    /// unsaved changes are discarded.
    func close() {
        feature.layouts.discard()
        window?.orderOut(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard feature.layouts.hasUnsavedChanges else {
            feature.layouts.discard()
            return true
        }
        let alert = NSAlert()
        alert.messageText = "Save changes to your home screen?"
        alert.informativeText = "If you don't save, your changes since opening the editor are lost."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            feature.layouts.save()
            feature.layouts.discard()
            return true
        case .alertSecondButtonReturn:
            feature.layouts.discard()
            return true
        default:
            return false
        }
    }
}
