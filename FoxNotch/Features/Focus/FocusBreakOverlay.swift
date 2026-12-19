import AppKit
import SwiftUI

/// The full-screen break: while a short or long break runs, every display
/// is covered by a softly blurred, dimmed view of the desktop with the
/// countdown in the middle (Settings › Live Activities › Focus › Full-screen
/// break, on by default; DECISIONS A48).
///
/// One borderless window per screen, above the island and every app
/// window, so clicks don't reach other apps; while it shows, FOXNOTCH also
/// hides the Dock and menu bar and turns off app switching (public
/// `NSApplication.PresentationOptions`, restored when the break ends;
/// Force Quit stays available). The blur is `NSVisualEffectView` blending
/// behind the window. The time comes from the wall-clock `FocusTimer`, so
/// display changes, sleep or losing focus never reset it: windows are
/// rebuilt for the new screens and read the same session.
@MainActor
final class FocusBreakOverlay {
    /// Ends the break early (the discreet button or Esc).
    var onEndBreak: (() -> Void)?

    private let timer: FocusTimer
    private let model = FocusBreakModel()
    private var windows: [FocusBreakWindow] = []
    private var screenObserver: NSObjectProtocol?
    private var savedOptions: NSApplication.PresentationOptions?
    private var hideTask: Task<Void, Never>?

    private static let fadeIn: TimeInterval = 0.6
    private static let fadeOut: TimeInterval = 0.7
    /// How long "Break's over" stays before the screen fades away.
    private static let finishedHold: Duration = .seconds(1.6)

    var isShown: Bool { !windows.isEmpty }
    /// Showing "Break's over" before fading away.
    var isFinishing: Bool { hideTask != nil }

    private let style: () -> FocusBreakStyle

    init(timer: FocusTimer, style: @escaping () -> FocusBreakStyle) {
        self.timer = timer
        self.style = style
    }

    /// The chosen look, with System resolved to light or dark.
    private var look: FocusBreakView.Look {
        switch style() {
        case .dark: .dark
        case .light: .light
        case .glass: .glass
        case .system: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? .light : .dark
        }
    }

    /// Covers the screens (or keeps them covered) for the running break.
    func show() {
        hideTask?.cancel()
        hideTask = nil
        model.finished = false
        guard windows.isEmpty else {
            windows.forEach { $0.orderFrontRegardless() }
            return
        }
        buildWindows(fade: true)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        NSApp.activate()
        windows.first?.makeKey()
        applyPresentation()
    }

    /// The break ran to its end: "Break's over" for a moment, then fade.
    func finish() {
        guard isShown, hideTask == nil else { return }
        model.finished = true
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.finishedHold)
            guard let self, !Task.isCancelled else { return }
            self.hideTask = nil
            self.hide()
        }
    }

    /// Fades the screens away (ended early, stopped, paused or turned off).
    func hide(animated: Bool = true) {
        hideTask?.cancel()
        hideTask = nil
        guard isShown else { return }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        restorePresentation()
        let closing = windows
        windows = []
        guard animated else {
            closing.forEach { $0.orderOut(nil) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeOut
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            closing.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            MainActor.assumeIsolated { closing.forEach { $0.orderOut(nil) } }
        }
    }

    // MARK: Windows

    private func buildWindows(fade: Bool) {
        let look = look
        for screen in NSScreen.screens {
            let window = FocusBreakWindow(screen: screen)
            window.contentView = Self.content(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                look: look,
                view: FocusBreakView(timer: timer, model: model, look: look) { [weak self] in self?.onEndBreak?() }
            )
            window.alphaValue = fade ? 0 : 1
            window.orderFrontRegardless()
            windows.append(window)
        }
        guard fade else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeIn
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            windows.forEach { $0.animator().alphaValue = 1 }
        }
    }

    /// Blurred desktop underneath, SwiftUI on top.
    private static func content(frame: NSRect, look: FocusBreakView.Look, view: some View) -> NSView {
        let blur = NSVisualEffectView(frame: frame)
        blur.material = look == .glass ? .hudWindow : .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: look == .light ? .aqua : .darkAqua)
        blur.autoresizingMask = [.width, .height]
        let host = NSHostingView(rootView: view)
        host.frame = blur.bounds
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        return blur
    }

    /// Screens added, removed or resized: one window per screen again,
    /// showing the same session (nothing restarts).
    private func screensChanged() {
        guard isShown else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        buildWindows(fade: false)
        windows.first?.makeKey()
    }

    // MARK: Presentation

    /// Hides the Dock and menu bar and turns off app switching while the
    /// break shows (only takes effect while FOXNOTCH is the active app).
    private func applyPresentation() {
        guard savedOptions == nil else { return }
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
    }

    private func restorePresentation() {
        guard let savedOptions else { return }
        NSApp.presentationOptions = savedOptions
        self.savedOptions = nil
    }
}

/// What the break screens show beyond the timer itself.
@MainActor @Observable
final class FocusBreakModel {
    var finished = false
}

/// A borderless window covering one screen, above the island.
final class FocusBreakWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        // Above the island panel (main menu + 3) and every app window.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The break screen: kind, a large countdown with a soft purple glow,
/// the end time, and a small End Break button.
struct FocusBreakView: View {
    /// Dark, Light or Liquid Glass (lighter dim, the time on a glass pane).
    enum Look { case dark, light, glass }

    let timer: FocusTimer
    let model: FocusBreakModel
    let look: Look
    let onEnd: () -> Void

    private var ink: Color { look == .light ? .black : .white }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var breathe = false

    var body: some View {
        ZStack {
            switch look {
            case .dark: Color.black.opacity(0.38)
            case .light: Color.white.opacity(0.3)
            case .glass: Color.black.opacity(0.12)
            }
            RadialGradient(
                colors: [Theme.purple.opacity(breathe ? 0.22 : 0.14), .clear],
                center: .center, startRadius: 20, endRadius: 520
            )
            VStack(spacing: 0) {
                Spacer()
                countdown
                    .padding(.horizontal, look == .glass ? 64 : 0)
                    .padding(.vertical, look == .glass ? 40 : 0)
                    .background {
                        if look == .glass {
                            RoundedRectangle(cornerRadius: 44, style: .continuous).fill(.ultraThinMaterial)
                                .overlay(RoundedRectangle(cornerRadius: 44, style: .continuous)
                                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
                        }
                    }
                Spacer()
                FocusEndBreakButton(ink: ink, action: onEnd)
                    .opacity(model.finished ? 0 : 1)
                    .padding(.bottom, 56)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, look == .light ? .light : .dark)
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.98)
        .onAppear {
            withAnimation(.easeOut(duration: 0.8)) { appeared = true }
            guard !reduceMotion, EnergyMonitor.shared.animationsRunning, !EnergyMonitor.shared.isSaving else { return }
            withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) { breathe = true }
        }
    }

    @ViewBuilder private var countdown: some View {
        let session = timer.session
        VStack(spacing: 18) {
            Text(model.finished ? "Break's over" : (session?.kind.title ?? "Break").uppercased())
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .tracking(model.finished ? 0 : 3)
                .foregroundStyle(ink.opacity(0.6))
                .contentTransition(.opacity)
            FocusClock(session: model.finished ? nil : session) { now in
                Text(FocusFormat.clock(model.finished ? 0 : (session?.remaining(at: now) ?? 0)))
                    .font(.system(size: 148, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ink.opacity(0.92))
                    .shadow(color: Theme.purple.opacity(0.55), radius: 36)
                    .shadow(color: Theme.purpleLight.opacity(0.25), radius: 8)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: session?.remaining(at: now).rounded(.up))
            }
            Group {
                if model.finished {
                    Text("Welcome back.")
                } else if let label = session?.label {
                    Text(label)
                } else {
                    Text("Step away, breathe, look into the distance.")
                }
            }
            .font(.system(size: 17, weight: .regular, design: .rounded))
            .foregroundStyle(ink.opacity(0.55))
            if !model.finished, let end = session?.endDate {
                Text("Ends at \(end.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(ink.opacity(0.4))
            }
        }
        .multilineTextAlignment(.center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: model.finished)
    }
}

/// Small and quiet until hovered. Esc does the same.
private struct FocusEndBreakButton: View {
    let ink: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label("End Break", systemImage: "xmark")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(ink.opacity(hovering ? 0.9 : 0.45))
                .background(Capsule().fill(ink.opacity(hovering ? 0.14 : 0.06)))
                .overlay(Capsule().strokeBorder(ink.opacity(hovering ? 0.2 : 0.1), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.2), value: hovering)
        .help("End the break now (Esc)")
        .accessibilityLabel("End break")
    }
}
