import AppKit
import SwiftUI

/// The welcome window: always dark (FOXNOTCH's deep black and purple),
/// centred, with no title bar chrome other than the close button. Closing
/// it counts as skipping, so it never comes back on its own.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: AppSettings
    private let registry: FeatureRegistry
    /// Runs when the user finishes with "Open the Island".
    private let openIsland: () -> Void
    private var isFinishing = false

    init(settings: AppSettings, registry: FeatureRegistry, openIsland: @escaping () -> Void) {
        self.settings = settings
        self.registry = registry
        self.openIsland = openIsland
    }

    var isShowing: Bool { window?.isVisible == true }

    func show() {
        OnboardingPolicy.markShown(defaults: .standard)
        // The welcome explains each permission before asking; no prompt
        // appears on its own while it is open.
        Permissions.defersAutomaticPrompts = true
        if window == nil {
            let view = OnboardingView(settings: settings, registry: registry) { [weak self] open in
                self?.finish(openIsland: open)
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            window.contentMinSize = OnboardingView.minimumSize
            window.setContentSize(OnboardingView.minimumSize)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = .black
            window.title = "Welcome to \(AppIdentity.displayName)"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        isFinishing = false
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish(openIsland open: Bool) {
        isFinishing = true
        OnboardingPolicy.markFinished(defaults: .standard, settings: settings)
        Permissions.defersAutomaticPrompts = false
        window?.close()
        if open {
            // Give the window a moment to go, then show the island on the
            // view the user chose.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [openIsland] in openIsland() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        // The close button counts as Skip.
        if !isFinishing {
            OnboardingPolicy.markFinished(defaults: .standard, settings: settings)
        }
        Permissions.defersAutomaticPrompts = false
        // A fresh view next time it is opened from Settings.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible != true else { return }
            self.window = nil
        }
    }
}
