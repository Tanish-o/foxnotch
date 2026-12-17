import SwiftUI

/// The steps of the welcome, in order.
enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome, tour, permissions, personalise, fox, done

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: "Welcome"
        case .tour: "Features"
        case .permissions: "Permissions"
        case .personalise: "Set up your island"
        case .fox: "FOX Companion"
        case .done: "Ready"
        }
    }
}

/// The first-launch welcome:
/// 1. the official FOXNOTCH logo, tagline and what FOXNOTCH is;
/// 2. a short tour of the features, with the real feature views running
///    live where they can (`OnboardingTour`);
/// 3. permissions with their real status, each explained before it is
///    asked for;
/// 4. island setup (opening view, appearance, behaviour, animations,
///    banners);
/// 5. the FOX Companion, with a live preview of its real behaviours;
/// 6. a summary and Finish Setup, which opens the island on the chosen
///    view.
///
/// Every choice writes straight to `AppSettings`, the same settings as in
/// Settings: nothing here is separate state, nothing needs saving at the
/// end, and skipping keeps whatever was already chosen.
struct OnboardingView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry
    /// Closes the welcome. `openIsland` is true for Finish Setup.
    let finish: (_ openIsland: Bool) -> Void

    @State private var step: OnboardingStep = .welcome
    @State private var tourIndex = 0
    @State private var forward = true
    @State private var fox = FoxPreviewModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let minimumSize = CGSize(width: 760, height: 580)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                content(for: step)
                    .id(step)
                    .transition(transition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Theme.Spacing.xxl)
            .padding(.top, Theme.Spacing.xxl + Theme.Spacing.s)

            footer
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.vertical, Theme.Spacing.l)
        }
        .frame(minWidth: Self.minimumSize.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, maxHeight: .infinity)
        .background(OnboardingBackground())
        .tint(Theme.purple)
        .onAppear { fox.paused = settings.foxAnimationsPaused }
    }

    // MARK: Steps

    @ViewBuilder
    private func content(for step: OnboardingStep) -> some View {
        switch step {
        case .welcome: WelcomeStep()
        case .tour: OnboardingTour(registry: registry, index: $tourIndex)
        case .permissions: PermissionsStep()
        case .personalise: PersonaliseStep(settings: settings, registry: registry)
        case .fox: FoxStep(settings: settings, fox: fox)
        case .done: DoneStep(settings: settings, registry: registry)
        }
    }

    private var transition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: forward ? 40 : -40).combined(with: .opacity),
            removal: .opacity.animation(.easeIn(duration: 0.12))
        )
    }

    private func go(to target: OnboardingStep) {
        forward = target.rawValue > step.rawValue
        if target == .tour { tourIndex = forward ? 0 : TourItem.allCases.count - 1 }
        withAnimation(Theme.Motion.animation(Theme.Motion.standard, reduced: reduceMotion)) { step = target }
    }

    /// Continue: through the tour's pages first, then the next step.
    private func advance() {
        if step == .tour, tourIndex < TourItem.allCases.count - 1 {
            withAnimation(Theme.Motion.animation(Theme.Motion.quick, reduced: reduceMotion)) { tourIndex += 1 }
        } else if let next = OnboardingStep(rawValue: step.rawValue + 1) {
            go(to: next)
        }
    }

    private func goBack() {
        if step == .tour, tourIndex > 0 {
            withAnimation(Theme.Motion.animation(Theme.Motion.quick, reduced: reduceMotion)) { tourIndex -= 1 }
        } else if let previous = OnboardingStep(rawValue: step.rawValue - 1) {
            go(to: previous)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Theme.Spacing.m) {
            if step != .done {
                Button("Skip Setup") { finish(false) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.55))
                    .help("Close the welcome and keep the current settings. You can open it again from Settings › General.")
            }
            if step == .tour {
                Button("Skip Tour") { go(to: .permissions) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            StepDots(current: step) { go(to: $0) }
            Spacer()
            if step != .welcome {
                Button("Back", action: goBack)
                    .controlSize(.large)
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .help("Back (⌘←)")
            }
            if step == .done {
                Button("Finish Setup") { finish(true) }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(step == .welcome ? "Get Started" : "Continue", action: advance)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("Continue (Return)")
            }
        }
    }
}

/// Deep black with a soft purple glow from the top, FOXNOTCH's look.
private struct OnboardingBackground: View {
    var body: some View {
        ZStack {
            Color(white: 0.03)
            RadialGradient(colors: [Theme.purple.opacity(0.26), .clear],
                           center: .top, startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
    }
}

/// Small dots for the steps; the current one is a purple capsule. Each
/// dot can be clicked; VoiceOver reads "Step 2 of 6, Features".
private struct StepDots: View {
    let current: OnboardingStep
    let select: (OnboardingStep) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases) { step in
                Capsule()
                    .fill(step == current ? Theme.purple : Color.white.opacity(0.22))
                    .frame(width: step == current ? 16 : 6, height: 6)
                    .contentShape(Rectangle().inset(by: -4))
                    .onTapGesture { select(step) }
                    .help(step.title)
            }
        }
        .animation(Theme.Motion.quick, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue + 1) of \(OnboardingStep.allCases.count), \(current.title)")
    }
}

/// The official FOXNOTCH logo (the app icon), with its purple glow. Never
/// the fox character: the fox is the companion, the logo is the brand.
struct OnboardingLogo: View {
    var size: CGFloat = 132
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: Theme.purple.opacity(0.55), radius: size * 0.21)
            .scaleEffect(appeared || reduceMotion ? 1 : 0.92)
            .opacity(appeared ? 1 : 0)
            .onAppear {
                withAnimation(Theme.Motion.animation(Theme.Motion.gentle, reduced: reduceMotion)) { appeared = true }
            }
            .accessibilityLabel("FOXNOTCH logo")
    }
}

// MARK: - 1. Welcome

private struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer(minLength: 0)
            OnboardingLogo()
            VStack(spacing: Theme.Spacing.s) {
                Text("Welcome to \(AppIdentity.displayName)")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text("Your Mac. Your Island.")
                    .font(.system(size: 19, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.purpleLight)
            }
            Text("FOXNOTCH turns the notch into a Dynamic Island for your Mac: what's playing, your next event, your Mac's battery and performance, your AI agents at work and widgets you arrange yourself, all one hover away. A little fox keeps you company beside it.")
                .font(.body)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 500)
            Text("Setup takes about a minute. Everything here can be changed later in Settings.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.45))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 3. Permissions

private struct PermissionsStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            StepHeader(title: "You decide what FOXNOTCH can see",
                       subtitle: "Each permission is optional and only unlocks the part described. Nothing is asked until you press its button, and a permission you turned down is never asked for again: its button opens System Settings instead. Change any of them later in Settings › Privacy & Permissions.")
            Form {
                Section {
                    PermissionRows()
                } footer: {
                    Caption("Grey: not asked yet. Orange: not allowed. Green: allowed. No account, no analytics, no server; calendar content never leaves your Mac.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - 4. Island setup

private struct PersonaliseStep: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 210), spacing: Theme.Spacing.s)]

    /// Banner kinds offered here; the rest are in Settings › Notifications.
    private let banners: [IslandNotice] = [.phones, .bluetooth, .wifi, .power, .battery, .aiTasks, .downloads]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            StepHeader(title: "Set up your island",
                       subtitle: "Changes apply right away. Continue keeps the defaults if you'd rather decide later.")
            Form {
                Section {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.s) {
                        ForEach(StartViewOption.all(registry: registry, settings: settings)) { option in
                            StartViewTile(option: option, isSelected: settings.startView == option.value) {
                                settings.startView = option.value
                            }
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("The island opens on")
                } footer: {
                    Caption("Home is your custom widget dashboard. Active Activity shows whatever is going on (music, a download, an agent working), or Home when nothing is.")
                }

                Section("Look and feel") {
                    LabeledContent("Appearance") {
                        HStack(spacing: 14) {
                            ForEach(AppearanceMode.allCases) { mode in
                                AppearanceTile(mode: mode, isSelected: settings.appearanceMode == mode) {
                                    settings.appearanceMode = mode
                                }
                            }
                        }
                    }
                    Picker("Size when open", selection: $settings.islandSize) {
                        ForEach(IslandSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Animations", selection: $settings.animationStyle) {
                        ForEach(AnimationStyle.allCases) { Text($0.title).tag($0) }
                    }
                    DetailToggle(title: "Open when the pointer moves over the island",
                                 detail: "Off: click the island to open it.",
                                 isOn: $settings.expandOnHover)
                }

                Section {
                    Picker(selection: $settings.onlyCriticalNotices) {
                        Text("All banners").tag(false)
                        Text("Only critical").tag(true)
                    } label: {
                        Text("Show")
                        Caption("Only critical keeps low battery (10% and 5%) and failed AI tasks, plus the volume and brightness levels.")
                    }
                    .pickerStyle(.segmented)
                    ForEach(banners) { notice in
                        Toggle(isOn: Binding(
                            get: { settings.isNoticeEnabled(notice) },
                            set: { settings.setNotice(notice, enabled: $0) }
                        )) {
                            Label(notice.title, systemImage: notice.symbolName)
                        }
                        .disabled(settings.onlyCriticalNotices)
                    }
                } header: {
                    Text("Banners")
                } footer: {
                    Caption("Banners are FOXNOTCH's own messages in the island, not macOS notifications. Switching one off hides the banner only. More options, including muting single devices, are in Settings › Notifications.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - 5. FOX Companion

private struct FoxStep: View {
    @Bindable var settings: AppSettings
    let fox: FoxPreviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            StepHeader(title: "Meet FOX",
                       subtitle: "A small animated fox that lives to the right of the notch. It roams, naps when nothing is going on, dances while music plays and reacts to your Mac: chargers, low battery, devices, volume and brightness. It's a companion, separate from the FOXNOTCH logo.")

            VStack(spacing: Theme.Spacing.s) {
                FoxPreviewView(model: fox)
                    .opacity(settings.foxCompanionEnabled ? 1 : 0.35)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1)))
                Text("Preview: try its reactions. The real fox reacts only to real events.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
                HStack(spacing: Theme.Spacing.s) {
                    ForEach(FoxPreviewModel.Demo.allCases) { demo in
                        Button {
                            fox.play(demo)
                        } label: {
                            Label(demo.title, systemImage: demo.symbol)
                        }
                        .disabled(fox.paused || !settings.foxCompanionEnabled)
                    }
                    Toggle(isOn: Binding(get: { fox.musicPlaying }, set: { fox.musicPlaying = $0 })) {
                        Label("Music playing", systemImage: "music.note")
                    }
                    .toggleStyle(.button)
                    .disabled(fox.paused || !settings.foxCompanionEnabled)
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)

            Form {
                Section {
                    DetailToggle(title: "Show the FOX Companion",
                                 detail: "Off: no fox, and nothing of it runs.",
                                 isOn: $settings.foxCompanionEnabled)
                    DetailToggle(title: "Animate the fox",
                                 detail: "Off: it holds still and doesn't react, using no power for animation. Also in the fox's right-click menu.",
                                 isOn: Binding(get: { !settings.foxAnimationsPaused },
                                               set: { settings.foxAnimationsPaused = !$0; fox.paused = !$0 }))
                        .disabled(!settings.foxCompanionEnabled)
                    DetailToggle(title: "Say hello when FOXNOTCH starts",
                                 detail: "A short greeting once per launch.",
                                 isOn: $settings.foxGreetingEnabled)
                        .disabled(!settings.foxCompanionEnabled)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - 6. Ready

private struct DoneStep: View {
    let settings: AppSettings
    let registry: FeatureRegistry

    private struct Tip: Identifiable {
        let symbol: String
        let text: String
        var id: String { text }
    }

    private var tips: [Tip] {
        var tips = [
            Tip(symbol: "cursorarrow.motionlines", text: "Hover over the notch, or click it, to open the island."),
            Tip(symbol: "hand.draw", text: "Swipe sideways with two fingers, or click the island and press ← →, to move between views. Esc closes it."),
        ]
        if let shortcut = settings.shortcuts[.toggleIsland] {
            tips.append(Tip(symbol: "keyboard", text: "\(shortcut.display) opens and closes the island from anywhere (Settings › Keyboard Shortcuts)."))
        }
        tips.append(Tip(symbol: "pawprint.fill", text: "Right-click the fox or the island for FOXNOTCH's menu and Settings. There is no menu bar icon."))
        return tips
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer(minLength: 0)
            OnboardingLogo(size: 104)
            VStack(spacing: Theme.Spacing.xs) {
                Text("Your Mac. Your Island. Ready.")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(Theme.purpleLight)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ForEach(tips) { tip in
                    Label {
                        Text(tip.text)
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: tip.symbol)
                            .foregroundStyle(Theme.purpleLight)
                            .frame(width: 22)
                    }
                }
            }
            .frame(maxWidth: 500, alignment: .leading)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    /// What was chosen, in one line.
    private var summary: String {
        let opensOn = StartViewOption.all(registry: registry, settings: settings)
            .first { $0.value == settings.startView }?.title ?? "Home"
        let fox = settings.foxCompanionEnabled ? "FOX on" : "FOX off"
        let banners = settings.onlyCriticalNotices ? "only critical banners" : "all chosen banners"
        return "Opens on \(opensOn) · \(settings.appearanceMode.title) · \(fox) · \(banners)"
    }
}

// MARK: - Shared

struct StepHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(title)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
