import SwiftUI

// MARK: - Shared pieces

extension FocusSession.Kind {
    /// Purple for focus and timers, green for breaks.
    var tint: Color { isBreak ? Theme.positive : Theme.purpleLight }
}

/// Redraws once a second, on the second boundaries of the countdown, only
/// while a session runs and the island can be seen. Paused, finished or
/// unseen: one frame, no timer.
struct FocusClock<Content: View>: View {
    let session: FocusSession?
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if let session, let end = session.endDate, EnergyMonitor.shared.animationsRunning {
            // Anchored to the end so the seconds flip exactly when the
            // displayed value changes.
            TimelineView(.periodic(from: end.addingTimeInterval(-session.duration.rounded(.up) - 1), by: 1)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

/// A progress ring, filling as the session runs.
struct FocusRing: View {
    let progress: Double
    let tint: Color
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

// MARK: - Compact: beside the notch

struct FocusCompactLeading: View {
    let timer: FocusTimer

    var body: some View {
        HStack(spacing: 0) {
            content.frame(width: 22, height: 22)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder private var content: some View {
        if let session = timer.session {
            FocusClock(session: session) { now in
                ZStack {
                    FocusRing(progress: session.progress(at: now), tint: session.kind.tint, lineWidth: 2.2)
                    Image(systemName: session.isPaused ? "pause.fill" : session.kind.symbolName)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(session.isPaused ? Theme.secondaryText : session.kind.tint)
                }
            }
        } else if timer.justFinished != nil {
            FocusDoneBadge(size: 22)
        }
    }

    private var accessibilityText: String {
        if let session = timer.session {
            return session.isPaused ? "\(session.kind.title), paused" : session.kind.title
        }
        return timer.justFinished.map { FocusText.finishedTitle($0.kind) } ?? "Focus"
    }
}

struct FocusCompactTrailing: View {
    let timer: FocusTimer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            content
        }
        .padding(.trailing, 9)
    }

    @ViewBuilder private var content: some View {
        if let session = timer.session {
            FocusClock(session: session) { now in
                let animate = !reduceMotion && !EnergyMonitor.shared.isSaving && !session.isPaused
                Text(FocusFormat.clock(session.remaining(at: now)))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(session.isPaused ? Theme.secondaryText : Theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(animate ? .numericText(countsDown: true) : .identity)
                    .animation(animate ? .snappy(duration: 0.3) : nil, value: Int(session.remaining(at: now).rounded(.up)))
            }
            .accessibilityLabel("Time left")
        } else if timer.justFinished != nil {
            Text("Done")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.positive)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// The completion state: a check with a soft glow and one bounce.
private struct FocusDoneBadge: View {
    let size: CGFloat
    @State private var appeared = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: size * 0.82, weight: .semibold))
            .foregroundStyle(Theme.positive)
            .symbolEffect(.bounce, options: .nonRepeating, value: appeared)
            .islandGlow(Circle(), color: Theme.positive, radius: size * 0.3, opacity: 0.45)
            .onAppear { appeared = true }
    }
}

// MARK: - Expanded

struct FocusExpandedView: View {
    let timer: FocusTimer
    let settings: AppSettings

    var body: some View {
        Group {
            if let session = timer.session {
                FocusRunningView(timer: timer, session: session, settings: settings)
            } else {
                FocusStartView(timer: timer, settings: settings)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A session in progress: big ring with the time, label, controls.
private struct FocusRunningView: View {
    let timer: FocusTimer
    let session: FocusSession
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 18) {
            FocusClock(session: session) { now in
                ZStack {
                    FocusRing(progress: session.progress(at: now), tint: session.kind.tint, lineWidth: 5)
                    VStack(spacing: 1) {
                        Text(FocusFormat.clock(session.remaining(at: now)))
                            .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(session.isPaused ? Theme.secondaryText : Theme.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(session.isPaused ? "Paused" : "left")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .padding(10)
                }
            }
            .frame(width: 104, height: 104)
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: session.kind.symbolName)
                    Text(heading)
                }
                .font(.system(size: 9.5, weight: .bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(session.kind.tint)

                FocusLabelField(timer: timer, session: session)
                    .padding(.top, 5)

                Text(endText)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 3)

                Spacer(minLength: 6)

                HStack(spacing: 10) {
                    FocusPrimaryButton(
                        symbol: session.isPaused ? "play.fill" : "pause.fill",
                        help: session.isPaused ? "Resume" : "Pause"
                    ) { timer.togglePause() }
                    IslandIconButton(symbol: "arrow.counterclockwise", size: 13, frame: 30, help: "Restart") { timer.restart() }
                    IslandIconButton(symbol: "stop.fill", size: 12, frame: 30, help: "End session") { timer.stop() }
                    Spacer(minLength: 0)
                    if guarding {
                        Label("Distraction control", systemImage: "moon.fill")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.purpleLight)
                            .help("Distraction control is on for \(settings.focusProfile.name)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heading: String {
        session.kind == .focus
            ? "\(settings.focusProfile.name) · round \(session.round) of \(max(1, timer.config().rounds))"
            : session.kind.title
    }

    /// Distraction control applies to this session.
    private var guarding: Bool {
        session.kind == .focus && settings.focusDistractionControl && settings.focusProfile.hasDistractionRules
    }

    private var endText: String {
        if session.isPaused { return "Paused" }
        guard let end = session.endDate else { return "" }
        return "Ends at \(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// The session's label, editable in place. Committed on Return or when the
/// field loses focus, so typing isn't trimmed mid-word.
private struct FocusLabelField: View {
    let timer: FocusTimer
    let session: FocusSession
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Add a label", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.primaryText)
            .lineLimit(1)
            .focused($focused)
            .onSubmit { timer.setLabel(text) }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { timer.setLabel(text) }
            }
            .onAppear { text = session.label ?? "" }
            .onChange(of: session.id) { _, _ in text = session.label ?? "" }
            .onChange(of: text) { _, new in
                if new.count > 60 { text = String(new.prefix(60)) }
            }
    }
}

/// Nothing running: presets for the Pomodoro cycle and a custom countdown.
private struct FocusStartView: View {
    @Bindable var timer: FocusTimer
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                TextField("What are you working on?", text: $timer.draftLabel)
                    .textFieldStyle(.plain)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .onChange(of: timer.draftLabel) { _, new in
                        if new.count > 60 { timer.draftLabel = String(new.prefix(60)) }
                    }
                    .padding(.trailing, 112)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.hairline, lineWidth: 0.5))
            .overlay(alignment: .trailing) {
                FocusProfileMenu(settings: settings).padding(.trailing, 4)
            }

            HStack(spacing: 8) {
                ForEach([FocusSession.Kind.focus, .shortBreak, .longBreak], id: \.self) { kind in
                    FocusPresetChip(
                        kind: kind,
                        minutes: FocusFormat.minutes(timer.duration(of: kind)),
                        isSuggested: kind == timer.nextKind
                    ) { timer.start(kind) }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.purpleLight)
                Text("Timer")
                    .font(Theme.Font.compactTitle)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 4)
                IslandIconButton(symbol: "minus", size: 11, frame: 24, help: "Shorter") { step(-1) }
                Text(FocusFormat.minutes(TimeInterval(timer.customMinutes * 60)))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                    .frame(minWidth: 70)
                IslandIconButton(symbol: "plus", size: 11, frame: 24, help: "Longer") { step(1) }
                Button("Start") { timer.start(.timer) }
                    .buttonStyle(IslandCapsuleButtonStyle())
                    .help("Start a \(FocusFormat.minutes(TimeInterval(timer.customMinutes * 60))) countdown")
            }

            HStack(spacing: 6) {
                Text(cycleText)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
                if timer.completedRounds > 0 {
                    Button("Reset") { timer.resetCycle() }
                        .buttonStyle(.plain)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.purpleLight)
                        .help("Start the Pomodoro cycle over")
                }
            }
        }
    }

    /// Steps of 1 min up to 10, 5 up to 60, then 15.
    private func step(_ direction: Int) {
        let value = timer.customMinutes
        let size = direction > 0
            ? (value < 10 ? 1 : value < 60 ? 5 : 15)
            : (value <= 10 ? 1 : value <= 60 ? 5 : 15)
        var next = value + direction * size
        if direction > 0, size > 1 { next = next / size * size }
        if direction < 0, size > 1, value % size != 0 { next = value / size * size }
        timer.customMinutes = min(FocusTimer.minutesRange.upperBound, max(FocusTimer.minutesRange.lowerBound, next))
    }

    private var cycleText: String {
        let rounds = max(1, timer.config().rounds)
        let done = timer.completedRounds % rounds
        return "Round \(timer.nextRound) of \(rounds)" + (done > 0 ? " · \(done) done" : "")
    }
}

/// The profile in use, switchable in place; details live in Settings › Focus.
private struct FocusProfileMenu: View {
    let settings: AppSettings

    var body: some View {
        let current = settings.focusProfile
        Menu {
            ForEach(settings.focusProfiles) { profile in
                Button {
                    settings.selectFocusProfile(profile.id)
                } label: {
                    Label(profile.name, systemImage: profile.id == current.id ? "checkmark" : profile.symbol)
                }
            }
            Divider()
            Button("Focus Settings…") { AppCommands.openSettings(pane: "focus") }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: current.symbol)
                Text(current.name)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.purpleLight)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(Theme.purple.opacity(0.18)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Focus profile: lengths, breaks and distraction rules")
    }
}

private struct FocusPresetChip: View {
    let kind: FocusSession.Kind
    let minutes: String
    let isSuggested: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: kind.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(kind.tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind.title)
                        .font(Theme.Font.compactTitle)
                        .foregroundStyle(Theme.primaryText)
                    Text(minutes)
                        .font(Theme.Font.compactSubtitle)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? Theme.raisedHover : Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSuggested ? kind.tint.opacity(0.6) : Theme.hairline, lineWidth: isSuggested ? 1 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help("Start \(kind.title.lowercased()), \(minutes)")
    }
}

private struct FocusPrimaryButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.purple.opacity(0.85)))
                .overlay(Circle().stroke(Theme.purpleLight.opacity(0.6), lineWidth: 0.5))
                .islandGlow(Circle(), radius: 8, opacity: 0.55)
        }
        .buttonStyle(IslandPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}
