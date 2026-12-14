import SwiftUI

/// The single Apps button in the expanded island's header. Opens the
/// launcher; a dot marks unseen updates in a feature that isn't showing.
struct AppsLauncherButton: View {
    let controller: IslandController

    @State private var hovering = false

    var body: some View {
        let open = controller.isLauncherOpen
        let hasBadge = controller.visibleFeatures.contains {
            $0.id != controller.selectedFeature && $0.badgeCount > 0
        }
        Button {
            withAnimation(.smooth(duration: 0.24)) { controller.toggleLauncher() }
        } label: {
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(open ? Theme.purpleLight : Theme.secondaryText)
                .frame(width: 26, height: 22)
                .background(
                    Capsule().fill(open ? Theme.purple.opacity(0.3) : (hovering ? Theme.raised : .clear))
                )
                .overlay(Capsule().stroke(Theme.purple.opacity(open ? 0.6 : 0), lineWidth: 0.5))
                .overlay(alignment: .topTrailing) {
                    if hasBadge, !open {
                        Circle()
                            .fill(Theme.purpleLight)
                            .frame(width: 6, height: 6)
                            .shadow(color: Theme.purple, radius: 3)
                            .offset(x: -1, y: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help("Apps")
        .accessibilityLabel("Apps")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// The current feature's name in the header, so it's clear what's showing
/// now that the tab row is gone. Clicking it opens the launcher.
struct CurrentFeatureLabel: View {
    let controller: IslandController

    var body: some View {
        if let feature = controller.selectedFeatureModule {
            Button {
                withAnimation(.smooth(duration: 0.24)) { controller.toggleLauncher() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: feature.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.purpleLight)
                    Text(feature.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle())
            .id(feature.id)
            .transition(.opacity)
            .help("Show all apps")
        }
    }
}

/// Grid of every enabled feature. Built from the feature registry, so a
/// new feature appears here automatically. Shown over the expanded
/// island's content; picking a tile opens that feature's own view.
struct AppsLauncherGrid: View {
    let controller: IslandController

    var body: some View {
        let features = controller.visibleFeatures
        let columns = Array(
            repeating: GridItem(.fixed(78), spacing: 8),
            count: min(max(features.count, 1), IslandController.launcherColumns)
        )
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(features, id: \.id) { feature in
                AppsLauncherTile(
                    feature: feature,
                    isSelected: controller.selectedFeature == feature.id,
                    isActive: controller.liveActivities[feature.id] != nil
                ) {
                    withAnimation(.smooth(duration: 0.24)) { controller.select(feature.id) }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Theme.purple.opacity(0.35), lineWidth: 0.5)
                )
                .shadow(color: Theme.shadow, radius: 14, y: 6)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apps")
    }
}

private struct AppsLauncherTile: View {
    let feature: any IslandFeature
    let isSelected: Bool
    /// The feature has a live activity going on (music playing, a
    /// download...).
    let isActive: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.raised))
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Theme.purple.opacity(isSelected ? 0.9 : (hovering ? 0.45 : 0)), lineWidth: 0.75)
                    Image(systemName: feature.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isSelected ? Theme.onAccent : (hovering ? Theme.purpleLight : Theme.primaryText.opacity(0.85)))
                }
                .frame(width: 36, height: 36)
                .overlay(alignment: .topTrailing) {
                    if feature.badgeCount > 0 || isActive {
                        Circle()
                            .fill(Theme.purpleLight)
                            .frame(width: 7, height: 7)
                            .shadow(color: Theme.purple, radius: 3)
                            .offset(x: 2, y: -2)
                    }
                }
                Text(feature.title)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Theme.primaryText : Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 78, height: 64)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovering && !isSelected ? Theme.wash(0.04) : .clear)
            )
            .scaleEffect(hovering ? 1.04 : 1)
            .animation(.smooth(duration: 0.16), value: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help(feature.title)
        .accessibilityLabel(feature.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A feature's own button in the header (features that set
/// `showsHeaderButton`, e.g. System Stats). Opens the feature; clicked
/// again, goes back to what was showing before.
struct FeatureHeaderButton: View {
    let controller: IslandController
    let feature: any IslandFeature

    @State private var hovering = false

    var body: some View {
        let selected = controller.selectedFeature == feature.id
        Button {
            withAnimation(controller.animation) { controller.toggleHeaderFeature(feature.id) }
        } label: {
            Image(systemName: feature.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Theme.purpleLight : Theme.secondaryText)
                .frame(width: 26, height: 22)
                .background(
                    Capsule().fill(selected ? Theme.purple.opacity(0.3) : (hovering ? Theme.raised : .clear))
                )
                .overlay(Capsule().stroke(Theme.purple.opacity(selected ? 0.6 : 0), lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help(selected ? "Close \(feature.title)" : feature.title)
        .accessibilityLabel(feature.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
