import SwiftUI

/// Settings › Personalisation: the island's Default Home View.
///
/// The choices are the island's real views: Home (the widget dashboard),
/// "Active Activity" (FOXNOTCH's original behaviour) and every feature
/// registered in `AppDelegate`. A choice that is switched off stays
/// selectable but the island opens on Home until it is switched on again.
struct PersonalisationSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)]

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(options) { option in
                        StartViewTile(option: option, isSelected: settings.startView == option.value) {
                            settings.startView = option.value
                        }
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Default Home View")
                if let note = fallbackNote {
                    Label {
                        Caption(note)
                    } icon: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Default Home View")
            } footer: {
                Caption("The island opens on this view when you hover over it, click it or press its shortcut, and comes back to it when an activity you were looking at ends. Clicking a banner still opens what the banner is about. Every other view stays one click away in the island's tabs and Apps.")
            }
        }
        .formStyle(.grouped)
    }

    private var options: [StartViewOption] {
        StartViewOption.all(registry: registry, settings: settings)
    }

    /// Explains the fallback when the chosen view is switched off.
    private var fallbackNote: String? {
        guard case .feature(let id) = settings.startView else { return nil }
        guard let feature = registry.feature(id) else {
            return "That view is no longer available, so the island opens on Home."
        }
        guard !settings.isFeatureEnabled(id) else { return nil }
        return "\(feature.title) is switched off in Features, so the island opens on Home until you switch it on."
    }
}

struct StartViewOption: Identifiable {
    var value: IslandStartView
    var title: String
    var detail: String
    var symbolName: String
    var isAvailable: Bool
    var id: String { value.rawValue }

    /// Home first, then what's going on, then every other feature in the
    /// order of the island's tabs.
    @MainActor
    static func all(registry: FeatureRegistry, settings: AppSettings) -> [StartViewOption] {
        var result: [StartViewOption] = []
        if let home = registry.all.first(where: { $0.isHome }) {
            result.append(option(for: home, settings: settings))
        }
        result.append(StartViewOption(
            value: .activeActivity,
            title: "Active Activity",
            detail: "Whatever's going on now: music playing, a download, an agent working. Home when nothing is.",
            symbolName: "bolt.fill",
            isAvailable: true
        ))
        for feature in registry.all where !feature.isHome {
            result.append(option(for: feature, settings: settings))
        }
        return result
    }

    @MainActor
    private static func option(for feature: any IslandFeature, settings: AppSettings) -> StartViewOption {
        StartViewOption(
            value: .feature(feature.id),
            title: feature.isHome ? "Home" : feature.title,
            detail: Self.details[feature.id.rawValue] ?? feature.summary,
            symbolName: feature.symbolName,
            isAvailable: settings.isFeatureEnabled(feature.id)
        )
    }

    /// Short descriptions for the tiles (a feature's Settings summary is
    /// used for any feature not listed here).
    private static let details: [String: String] = [
        "home": "Your widget dashboard: clock, calendar, battery and more, arranged your way.",
        "music": "The player for Music or Spotify, with controls.",
        "calendar": "Your next events, with a countdown.",
        "aiUsage": "What your AI agents are doing and the usage they report.",
        "systemStats": "Live CPU, GPU, memory, battery, network and storage.",
        "transfers": "Downloads in progress in your watched folder.",
        "liveSports": "Scores of the matches you follow.",
    ]
}

/// One choice: a small island preview with the view's symbol, its name and
/// a line about it. Purple ring and checkmark when selected.
struct StartViewTile: View {
    let option: StartViewOption
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                preview
                HStack(spacing: 4) {
                    Text(option.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.purple)
                            .accessibilityHidden(true)
                    }
                }
                Text(option.isAvailable ? option.detail : "Switched off in Features: opens Home instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(hovering || isSelected ? 0.07 : 0.03))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Theme.purple : Color.secondary.opacity(hovering ? 0.5 : 0.2),
                                  lineWidth: isSelected ? 2 : 1)
            }
            .opacity(option.isAvailable ? 1 : 0.6)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.title)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityHint(option.isAvailable ? option.detail : "Switched off in Features. The island opens on Home instead.")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// A tiny black island, like the real one, with the view's symbol in
    /// FOXNOTCH purple.
    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.purple.opacity(isSelected ? 0.7 : 0.25), lineWidth: 1)
            Capsule()
                .fill(Color(white: 0.12))
                .frame(width: 34, height: 6)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 5)
            Image(systemName: option.symbolName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .shadow(color: Theme.purple.opacity(0.8), radius: isSelected ? 8 : 4)
        }
        .frame(height: 54)
        .accessibilityHidden(true)
    }
}

/// Settings › Dashboard: the order of the island's views (Apps tiles,
/// header buttons, swiping), with Restore Default Layout.
struct ViewOrderSection: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    var body: some View {
        Section {
            ForEach(registry.ordered, id: \.id) { feature in
                let isOn = settings.isFeatureEnabled(feature.id)
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.tertiary)
                    Image(systemName: feature.symbolName)
                        .foregroundStyle(Theme.purple)
                        .frame(width: 20)
                    Text(feature.title)
                    Spacer()
                    if !isOn {
                        Text("Off").foregroundStyle(.secondary)
                    }
                }
                .opacity(isOn ? 1 : 0.55)
                .accessibilityElement(children: .combine)
            }
            .onMove { from, to in
                var ids = registry.ordered.map(\.id.rawValue)
                ids.move(fromOffsets: from, toOffset: to)
                withAnimation(.smooth(duration: 0.24)) { settings.featureOrder = ids }
            }
            HStack {
                Spacer()
                Button("Restore Default Layout") {
                    withAnimation(.smooth(duration: 0.24)) { settings.resetFeatureOrder() }
                }
                .disabled(settings.featureOrder.isEmpty)
            }
        } header: {
            Text("Order of Views")
        } footer: {
            Caption("Drag to reorder. This is the order of the tiles in the island's Apps, the header buttons and swiping between views. You can also drag tiles in Apps directly. Restore Default Layout puts them back in FOXNOTCH's order.")
        }
    }
}
