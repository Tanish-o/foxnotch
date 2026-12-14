import SwiftUI

/// Album artwork with a purple placeholder when none is available.
///
/// When the track changes, the previous cover stays on screen until the new
/// one has loaded, then cross-fades. This avoids a flash of the placeholder
/// (a visible jump) on every track change.
struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var cornerRadius: CGFloat

    @State private var shown: NSImage?

    var body: some View {
        let current = image ?? shown
        ZStack {
            LinearGradient(colors: [Theme.purpleDeep, Theme.purple.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let current {
                Image(nsImage: current)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .id(ObjectIdentifier(current))
                    .transition(.opacity)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Theme.primaryText.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 0.5)
        )
        .animation(.easeInOut(duration: 0.3), value: current.map(ObjectIdentifier.init))
        .onAppear { if let image { shown = image } }
        .onChange(of: image.map(ObjectIdentifier.init)) { _, _ in
            if let image { shown = image }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Collapsed (around the notch): artwork and indicator only

struct MusicCompactLeading: View {
    let media: MediaController

    var body: some View {
        HStack(spacing: 0) {
            ArtworkView(image: media.nowPlaying?.artwork, size: 22, cornerRadius: 6)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now playing")
    }
}

struct MusicCompactTrailing: View {
    let media: MediaController

    var body: some View {
        let playing = media.nowPlaying?.isPlaying ?? false
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            AudioVisualizer(isPlaying: playing, barCount: 4, barWidth: 2.5, spacing: 2.5)
                .frame(width: 24, height: 14)
        }
        .padding(.trailing, 10)
    }
}

// MARK: - Expanded: the full player

struct MusicExpandedView: View {
    let media: MediaController

    var body: some View {
        if let track = media.nowPlaying {
            PlayerView(media: media, track: track)
        } else {
            IslandMessageView(
                symbol: "music.note",
                title: "Nothing playing",
                message: "Play something in \(media.supportedAppNames.joined(separator: " or ")) and it appears here automatically."
            )
        }
    }
}

/// Player name, artwork, title, artist, progress with times, and controls
/// (shuffle, previous, play/pause, next, repeat). Shuffle and repeat appear
/// only when the player reports them.
private struct PlayerView: View {
    let media: MediaController
    let track: NowPlaying

    var body: some View {
        let automationDenied = media.automationDeniedApps.contains(track.appName)

        HStack(alignment: .center, spacing: 16) {
            ArtworkView(image: track.artwork, size: 104, cornerRadius: 16)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.purpleLight.opacity(0.25), lineWidth: 0.75)
                )
                .onTapGesture { media.openSourceApp() }
                .help("Open \(track.appName)")

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(track.appName)
                        .font(.system(size: 9.5, weight: .bold))
                        .textCase(.uppercase)
                        .tracking(0.6)
                        .foregroundStyle(Theme.purpleLight)
                    Spacer(minLength: 8)
                    AudioVisualizer(isPlaying: track.isPlaying, barCount: 5, barWidth: 3, spacing: 2.5)
                        .frame(width: 26, height: 14)
                }
                .frame(height: 14)

                Text(track.displayTitle)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                    .padding(.top, 3)
                Text(track.displayArtist)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if automationDenied {
                    AutomationHint(appName: track.appName)
                } else {
                    ProgressRow(track: track)
                    ControlsRow(media: media, track: track)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct ControlsRow: View {
    let media: MediaController
    let track: NowPlaying

    var body: some View {
        HStack(spacing: 0) {
            ToggleControl(
                symbol: "shuffle",
                isOn: track.shuffle == true,
                isSupported: track.shuffle != nil,
                help: track.shuffle == true ? "Shuffle on" : "Shuffle off"
            ) { media.send(.toggleShuffle) }

            Spacer(minLength: 0)
            HStack(spacing: 14) {
                IslandIconButton(symbol: "backward.fill", size: 14, frame: 30, help: "Previous") { media.send(.previous) }
                PlayPauseButton(isPlaying: track.isPlaying) { media.send(.playPause) }
                IslandIconButton(symbol: "forward.fill", size: 14, frame: 30, help: "Next") { media.send(.next) }
            }
            Spacer(minLength: 0)

            ToggleControl(
                symbol: track.repeatMode == .one ? "repeat.1" : "repeat",
                isOn: (track.repeatMode ?? .off) != .off,
                isSupported: track.repeatMode != nil,
                help: track.repeatMode == .one ? "Repeat one" : (track.repeatMode == .all ? "Repeat all" : "Repeat off")
            ) { media.send(.cycleRepeat) }
        }
    }
}

/// Shuffle / repeat. Keeps its space when unsupported so the transport
/// buttons stay centred.
private struct ToggleControl: View {
    let symbol: String
    let isOn: Bool
    let isSupported: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        if isSupported {
            IslandIconButton(symbol: symbol, size: 12, frame: 28, tint: isOn ? Theme.purpleLight : Theme.tertiaryText, help: help, action: action)
        } else {
            Color.clear.frame(width: 28, height: 28)
        }
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.purple.opacity(0.85)))
                .overlay(Circle().stroke(Theme.purpleLight.opacity(0.6), lineWidth: 0.5))
                .islandGlow(Circle(), radius: 8, opacity: 0.55)
        }
        .buttonStyle(IslandPressStyle())
        .help(isPlaying ? "Pause" : "Play")
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

/// Elapsed time, progress bar and total duration. Ticks only while playing;
/// the bar glides linearly between ticks so it moves smoothly.
private struct ProgressRow: View {
    let track: NowPlaying

    var body: some View {
        if let duration = track.duration, duration > 0 {
            if track.isPlaying {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    row(elapsed: track.elapsed(at: context.date) ?? 0, duration: duration)
                }
            } else {
                row(elapsed: track.elapsed(at: .now) ?? 0, duration: duration)
            }
        } else {
            Color.clear.frame(height: 12)
        }
    }

    private func row(elapsed: TimeInterval, duration: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Text(Self.format(elapsed))
                .frame(width: 34, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule()
                        .fill(Theme.accentGradient)
                        .frame(width: geo.size.width * CGFloat(min(1, elapsed / duration)))
                        .animation(track.isPlaying ? .linear(duration: 1) : .easeOut(duration: 0.2), value: elapsed)
                }
            }
            .frame(height: 4)
            Text(Self.format(duration))
                .frame(width: 34, alignment: .trailing)
        }
        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.tertiaryText)
        .frame(height: 12)
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct AutomationHint: View {
    let appName: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Allow FOXNOTCH to control \(appName) for artwork, progress and controls.")
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Open Settings") { Permissions.openAutomationSettings() }
                .buttonStyle(.link)
        }
        .font(Theme.Font.caption)
    }
}
