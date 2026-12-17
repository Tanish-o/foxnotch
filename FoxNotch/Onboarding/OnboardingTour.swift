import SwiftUI

/// The pages of the feature tour. Only features that exist in this build;
/// each says what it does and, where it matters, what it can't do.
enum TourItem: Int, CaseIterable, Identifiable {
    case island, music, calendar, systemStats, aiAgents, home, events

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .island: "Smart Island"
        case .music: "Music"
        case .calendar: "Calendar"
        case .systemStats: "System Performance"
        case .aiAgents: "AI Agents"
        case .home: "Home & Widgets"
        case .events: "Mac Events"
        }
    }

    var symbol: String {
        switch self {
        case .island: "capsule.fill"
        case .music: "music.note"
        case .calendar: "calendar"
        case .systemStats: "gauge.with.dots.needle.67percent"
        case .aiAgents: "sparkles"
        case .home: "square.grid.2x2.fill"
        case .events: "bell.badge.fill"
        }
    }

    var headline: String {
        switch self {
        case .island: "The notch, now useful"
        case .music: "What's playing, at a glance"
        case .calendar: "Your next event, counting down"
        case .systemStats: "Your Mac, live"
        case .aiAgents: "Your AI agents at work"
        case .home: "A dashboard you arrange"
        case .events: "Mac events, in the island"
        }
    }

    var detail: String {
        switch self {
        case .island:
            "A black island grows out of the notch. Collapsed, it shows what's going on beside the notch; hover or click and it opens with the full view. Swipe or use ← → to move between views, and pick the one it opens on."
        case .music:
            "Artwork, track, progress and controls for Apple Music and Spotify, with a play-state animation beside the notch."
        case .calendar:
            "Upcoming events from the calendars on this Mac, with a countdown to the next one. Read on this Mac only."
        case .systemStats:
            "CPU, GPU, memory, battery and power, network and storage, measured only while you look."
        case .aiAgents:
            "Which agents are installed and signed in (Claude Code, Codex, Gemini CLI and their apps), tasks starting and finishing, and the usage they report themselves."
        case .home:
            "Clocks, calendar, battery, music, system readings and the fox as widgets: drag, resize and layer them, pick a theme and save several layouts."
        case .events:
            "Volume and brightness levels, charging and low battery, Wi-Fi and Bluetooth devices appear in the island instead of macOS's indicators. You choose which, in Settings › Notifications."
        }
    }

    /// What doesn't work, said plainly.
    var limits: String? {
        switch self {
        case .music: "Not supported: YouTube Music and media in browsers. macOS has no public way for one app to read another's playback."
        case .calendar: "Needs Calendar access (next step). Without it, the island says so instead of showing anything."
        case .systemStats: "Unavailable: CPU/GPU temperature and fan speed (no public API). macOS's thermal state is shown instead."
        case .aiAgents: "Task monitoring is opt-in (Settings › AI & Activities › Connect). Usage appears only where the agent reports it."
        case .home: "Apple's own widgets can't be placed in other apps, so these are FOXNOTCH widgets."
        case .island, .events: nil
        }
    }

    /// The feature whose real view is shown as the preview.
    var feature: FeatureID? {
        switch self {
        case .music: .music
        case .calendar: .calendar
        case .systemStats: .systemStats
        case .aiAgents: .aiUsage
        case .home: .home
        case .island, .events: nil
        }
    }
}

/// The tour: a list of features on the left, the selected one's preview
/// and description on the right. Continue and Back in the welcome's
/// footer page through it.
struct OnboardingTour: View {
    let registry: FeatureRegistry
    @Binding var index: Int

    private var item: TourItem { TourItem(rawValue: index) ?? .island }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xl) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("What's in the island")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.bottom, Theme.Spacing.s)
                    .accessibilityAddTraits(.isHeader)
                ForEach(TourItem.allCases) { entry in
                    TourListRow(item: entry, isSelected: entry == item) { index = entry.rawValue }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 190)

            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                TourPreview(item: item, registry: registry)
                    .frame(maxWidth: .infinity, minHeight: 230, maxHeight: 260)
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    Text(item.headline)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    Text(item.detail)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                    if let limits = item.limits {
                        Label {
                            Text(limits)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .id(item)
                Spacer(minLength: 0)
            }
        }
    }
}

private struct TourListRow: View {
    let item: TourItem
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            Label {
                Text(item.title)
                    .fontWeight(isSelected ? .semibold : .regular)
            } icon: {
                Image(systemName: item.symbol)
                    .foregroundStyle(isSelected ? Theme.purpleLight : Color.white.opacity(0.55))
                    .frame(width: 20)
            }
            .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(isSelected ? Theme.purple.opacity(0.22) : Color.white.opacity(hovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The preview area: the feature's real island view, live, when the
/// feature is on; an illustration for the island itself and Mac events;
/// a plain note when the feature is switched off.
private struct TourPreview: View {
    let item: TourItem
    let registry: FeatureRegistry

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                    .fill(Color.white.opacity(0.035))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07)))
                content(fitting: CGSize(width: proxy.size.width - 32, height: proxy.size.height - 40))
                    .id(item)
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                        .padding(10)
                }
            }
        }
    }

    private var badge: String? {
        guard let id = item.feature else { return item == .island ? "Illustration" : nil }
        return registry.isActive(id) ? "Live from your Mac" : nil
    }

    @ViewBuilder
    private func content(fitting size: CGSize) -> some View {
        if item == .island {
            IslandIllustration()
        } else if item == .events {
            EventKindsList()
        } else if let id = item.feature, let feature = registry.feature(id), registry.isActive(id) {
            LiveFeaturePreview(feature: feature, fitting: size)
        } else {
            VStack(spacing: Theme.Spacing.s) {
                Image(systemName: item.symbol)
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.purpleLight)
                Text("\(item.title) is switched off")
                    .foregroundStyle(.white.opacity(0.8))
                Text("Switch it on in Settings › Features to see it here.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}

/// A feature's own expanded island view (the same one the island shows,
/// with real data), drawn on an island-black card and scaled to fit. It
/// can't be clicked here, so nothing in the welcome changes playback or
/// opens anything.
private struct LiveFeaturePreview: View {
    let feature: any IslandFeature
    let fitting: CGSize

    /// The island's usual content width when a feature doesn't ask for
    /// its own (590 pt wide, 20 pt padding each side).
    private static let defaultContentWidth: CGFloat = 550

    var body: some View {
        let contentWidth = feature.expandedContentWidth ?? Self.defaultContentWidth
        let contentHeight = feature.expandedContentHeight
        let card = CGSize(width: contentWidth + 40, height: contentHeight + 22)
        let scale = max(0.3, min(1, fitting.width / card.width, fitting.height / card.height))

        feature.makeExpandedView()
            .frame(width: contentWidth, height: contentHeight)
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .frame(width: card.width, height: card.height, alignment: .top)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
            .scaleEffect(scale)
            .frame(width: card.width * scale, height: card.height * scale)
            .shadow(color: Theme.purple.opacity(0.35), radius: 18)
            .onAppear { feature.didBecomeVisible() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Live preview of \(feature.title)")
    }
}

/// The island growing out of the notch and back, on a loop. Drawn shapes
/// only (no data); still under Reduce Motion.
private struct IslandIllustration: View {
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Menu bar.
                Rectangle()
                    .fill(Color.white.opacity(0.07))
                    .frame(height: 22)
                UnevenRoundedRectangle(bottomLeadingRadius: open ? 26 : 10, bottomTrailingRadius: open ? 26 : 10,
                                       style: .continuous)
                    .fill(Color.black)
                    .frame(width: open ? 340 : 150, height: open ? 150 : 22)
                    .shadow(color: Theme.purple.opacity(open ? 0.6 : 0.35), radius: open ? 22 : 10)
                    .overlay(alignment: .top) {
                        if open {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 6) {
                                    ForEach(0..<4) { i in
                                        Capsule().fill(i == 0 ? Theme.purple : Color.white.opacity(0.15))
                                            .frame(width: i == 0 ? 46 : 30, height: 8)
                                    }
                                }
                                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)).frame(height: 44)
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                                }
                                .frame(height: 34)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 30)
                            .transition(.opacity)
                        } else {
                            HStack {
                                Capsule().fill(Theme.purple).frame(width: 14, height: 8)
                                Spacer()
                                Capsule().fill(Theme.purpleLight.opacity(0.7)).frame(width: 18, height: 6)
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 7)
                            .transition(.opacity)
                        }
                    }
            }
            .frame(width: 400)
            Spacer(minLength: 0)
        }
        .padding(.top, 18)
        .accessibilityElement()
        .accessibilityLabel("Illustration: the island growing out of the notch")
        .task {
            guard !reduceMotion else { open = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.8))
                withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { open.toggle() }
            }
        }
    }
}

/// The kinds of banner the island can show (the real list from
/// `IslandNotice`), not example events.
private struct EventKindsList: View {
    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(IslandNotice.allCases) { notice in
                Label {
                    Text(notice.title)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } icon: {
                    Image(systemName: notice.symbolName)
                        .foregroundStyle(Theme.purpleLight)
                        .frame(width: 18)
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Capsule().fill(Color.black))
            }
        }
        .padding(Theme.Spacing.l)
    }
}
