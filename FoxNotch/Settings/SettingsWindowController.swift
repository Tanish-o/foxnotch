import AppKit
import SwiftUI

/// The FOXNOTCH Settings window. FOXNOTCH has no Dock icon, so the app is
/// activated while Settings is open to bring the window to the front.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let makeView: (@escaping (SettingsPane) -> Void) -> SettingsView

    init(makeView: @escaping (@escaping (SettingsPane) -> Void) -> SettingsView) {
        self.makeView = makeView
    }

    func show() {
        if window == nil {
            let window = NSWindow()
            // The window title follows the section shown, as in System
            // Settings.
            let hosting = NSHostingController(rootView: makeView { [weak window] pane in window?.title = pane.title })
            // SwiftUI's toolbar goes into the window's unified toolbar.
            hosting.sceneBridgingOptions = [.toolbars]
            window.contentViewController = hosting
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width: 700, height: 480)
            window.setContentSize(NSSize(width: 800, height: 580))
            window.setFrameAutosaveName("FOXNOTCHSettings")
            if !window.setFrameUsingName("FOXNOTCHSettings") { window.center() }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep the window object around; reopening is instant.
    }
}
