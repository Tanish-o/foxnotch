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
///
/// Tiles can be dragged into the user's own order: the tile lifts and
/// follows the pointer, the others slide out of its way, and the order is
/// saved when it's dropped (Settings › Personalisation can restore the
/// default). A click without movement still opens the feature.
struct AppsLauncherGrid: View {
    let controller: IslandController

    static let tileSize = CGSize(width: 78, height: 64)
    static let spacing: CGFloat = 8

    /// The order while a tile is being dragged; nil otherwise.
    @State private var draft: [FeatureID]?
    @State private var dragged: FeatureID?
    /// Where the dragged tile started, and how far the pointer has moved.
    @State private var dragStart: CGPoint = .zero
    @State private var translation: CGSize = .zero
    /// When the last drag ended: the release that ends a drag isn't a click.
    @State private var dragEndedAt = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let features = controller.visibleFeatures
        let order = draft ?? features.map(\.id)
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = order.compactMap { byID[$0] }
        let columnCount = Self.columnCount(for: features.count)
        let columns = Array(repeating: GridItem(.fixed(Self.tileSize.width), spacing: Self.spacing), count: columnCount)
        LazyVGrid(columns: columns, spacing: Self.spacing) {
            ForEach(shown, id: \.id) { feature in
                let isDragged = dragged == feature.id
                AppsLauncherTile(
                    feature: feature,
                    isSelected: controller.selectedFeature == feature.id,
                    isActive: controller.liveActivities[feature.id] != nil,
                    isLifted: isDragged
                ) {
                    guard dragged == nil, Date().timeIntervalSince(dragEndedAt) > 0.3 else { return }
                    withAnimation(.smooth(duration: 0.24)) { controller.select(feature.id) }
                }
                .offset(isDragged ? offset(for: feature.id, in: order, columns: columnCount) : .zero)
                .zIndex(isDragged ? 1 : 0)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
                        .onChanged { value in dragChanged(feature.id, value: value, columns: columnCount) }
                        .onEnded { _ in dragEnded() }
                )
                .accessibilityAction(named: "Move earlier") { move(feature.id, by: -1) }
                .accessibilityAction(named: "Move later") { move(feature.id, by: 1) }
            }
        }
        .coordinateSpace(name: Self.space)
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
        .accessibilityHint("Drag a tile to change the order.")
    }

    private static let space = "appsLauncherGrid"

    static func columnCount(for count: Int) -> Int {
        min(max(count, 1), IslandController.launcherColumns)
    }

    /// The centre of slot `index` in the grid's coordinate space.
    static func center(of index: Int, columns: Int) -> CGPoint {
        let column = index % columns, row = index / columns
        return CGPoint(x: CGFloat(column) * (tileSize.width + spacing) + tileSize.width / 2,
                       y: CGFloat(row) * (tileSize.height + spacing) + tileSize.height / 2)
    }

    /// The slot nearest to a point, clamped to the tiles there are.
    static func slot(at point: CGPoint, columns: Int, count: Int) -> Int {
        let column = min(columns - 1, max(0, Int((point.x / (tileSize.width + spacing)).rounded(.down))))
        let rows = max(1, (count + columns - 1) / columns)
        let row = min(rows - 1, max(0, Int((point.y / (tileSize.height + spacing)).rounded(.down))))
        return min(count - 1, row * columns + column)
    }

    /// Keeps the dragged tile under the pointer while its slot changes.
    private func offset(for id: FeatureID, in order: [FeatureID], columns: Int) -> CGSize {
        guard let index = order.firstIndex(of: id) else { return .zero }
        let slot = Self.center(of: index, columns: columns)
        return CGSize(width: dragStart.x + translation.width - slot.x,
                      height: dragStart.y + translation.height - slot.y)
    }

    private func dragChanged(_ id: FeatureID, value: DragGesture.Value, columns: Int) {
        var order = draft ?? controller.visibleFeatures.map(\.id)
        if dragged == nil {
            guard let index = order.firstIndex(of: id) else { return }
            draft = order
            dragStart = Self.center(of: index, columns: columns)
            withAnimation(.smooth(duration: 0.18)) { dragged = id }
        }
        translation = value.translation
        let point = CGPoint(x: dragStart.x + translation.width, y: dragStart.y + translation.height)
        let target = Self.slot(at: point, columns: columns, count: order.count)
        guard let from = order.firstIndex(of: id), from != target else { return }
        order.move(fromOffsets: IndexSet(integer: from), toOffset: target > from ? target + 1 : target)
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { draft = order }
    }

    private func dragEnded() {
        dragEndedAt = Date()
        if let draft, draft != controller.visibleFeatures.map(\.id) {
            controller.registry.setOrder(ofEnabled: draft)
        }
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
            dragged = nil
            translation = .zero
            draft = nil
        }
    }

    /// Keyboard / VoiceOver reordering.
    private func move(_ id: FeatureID, by step: Int) {
        var order = controller.visibleFeatures.map(\.id)
        guard let from = order.firstIndex(of: id) else { return }
        let to = min(order.count - 1, max(0, from + step))
        guard to != from else { return }
        order.swapAt(from, to)
        withAnimation(.smooth(duration: 0.24)) { controller.registry.setOrder(ofEnabled: order) }
    }
}

private struct AppsLauncherTile: View {
    let feature: any IslandFeature
    let isSelected: Bool
    /// The feature has a live activity going on (music playing, a
    /// download...).
    let isActive: Bool
    /// Being dragged to a new place.
    var isLifted = false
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
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.raisedHover)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.purple.opacity(0.6), lineWidth: 0.75)
                    )
                    .shadow(color: Theme.shadow, radius: 10, y: 4)
                    .opacity(isLifted ? 1 : 0)
            )
            .scaleEffect(isLifted ? 1.08 : (hovering ? 1.04 : 1))
            .animation(.smooth(duration: 0.16), value: hovering)
            .animation(.smooth(duration: 0.18), value: isLifted)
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
