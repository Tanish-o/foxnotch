import SwiftUI

/// The whole island: glow, black shape, border and the content for the
/// current mode. Hosted full-size in the transparent `IslandPanel`.
struct IslandRootView: View {
    let controller: IslandController
    let settings: AppSettings

    var body: some View {
        let layout = controller.layout
        let floating = controller.geometry.isFloating
        let shape = IslandShape(topRadius: layout.topRadius, bottomRadius: layout.bottomRadius, floating: floating)
        let border = IslandShape(topRadius: layout.topRadius, bottomRadius: layout.bottomRadius, floating: floating, closed: floating)

        // Over a notch, the collapsed island (resting, or a live activity
        // beside the notch) stays black with light content in every
        // appearance: it reads as part of the black hardware notch. Opened
        // (expanded or an alert) it takes the Light/Dark theme.
        let blendsWithNotch = !floating && (controller.mode == .idle || controller.mode.isCollapsedLive)

        ZStack(alignment: .top) {
            IslandGlowView(layout: layout, floating: floating, intensity: settings.glowIntensity)

            shape
                .fill(blendsWithNotch ? Color.black : Theme.surface)
                .frame(width: layout.size.width, height: layout.size.height)
                .overlay(alignment: .top) {
                    IslandContentView(controller: controller, layout: layout)
                        .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
                        .clipShape(shape)
                        .modifier(ForceDark(active: blendsWithNotch))
                }
                .overlay {
                    // No rim on the notch: the surface must stay pure black
                    // right to its edge so it reads as one piece with the
                    // physical notch (a purple stroke here outlined the
                    // island as a separate shape). The glow behind provides
                    // the purple edge light. A floating island (Macs without
                    // a notch) keeps a faint rim, as there is no hardware
                    // to blend with.
                    if floating {
                        border
                            .stroke(Theme.borderGradient, lineWidth: 2)
                            .clipShape(shape)
                            .opacity((0.3 + 0.6 * layout.glowStrength) * max(0.25, settings.glowIntensity))
                    }
                }
                .contentShape(shape)
                .onTapGesture { controller.handleTap() }
        }
        .padding(.top, controller.geometry.topOffset)
        .frame(width: IslandController.canvasSize.width, height: IslandController.canvasSize.height, alignment: .top)
        .animation(controller.animation, value: layout)
        .animation(controller.animation, value: controller.mode)
        .ignoresSafeArea()
    }
}

/// Picks the content for the current island mode.
private struct IslandContentView: View {
    let controller: IslandController
    let layout: IslandLayout

    var body: some View {
        let notch = controller.geometry.notchSize
        let mode = controller.mode

        ZStack(alignment: .top) {
            switch mode {
            case .idle:
                Color.clear

            case .live:
                if let activity = controller.topLiveActivity?.activity {
                    HStack(spacing: 0) {
                        activity.leading
                            .frame(width: activity.leadingWidth, height: notch.height)
                            .frame(width: activity.wingWidth, alignment: .leading)
                        Spacer(minLength: notch.width)
                        activity.trailing
                            .frame(width: activity.trailingWidth, height: notch.height)
                            .frame(width: activity.wingWidth, alignment: .trailing)
                    }
                    .padding(.horizontal, layout.topRadius)
                    .frame(height: notch.height)
                    .transition(IslandContentView.contentTransition)
                }

            case .alert:
                if let alert = controller.currentAlert {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: notch.height)
                        alert.content
                            .frame(height: alert.contentHeight)
                            .padding(.horizontal, 20)
                    }
                    .id(alert.id)
                    .transition(IslandContentView.contentTransition)
                }

            case .expanded:
                VStack(spacing: 0) {
                    ExpandedHeader(controller: controller, layout: layout)
                        .frame(height: notch.height)
                    if let feature = controller.selectedFeatureModule {
                        ZStack(alignment: .top) {
                            feature.makeExpandedView()
                                .frame(height: feature.expandedContentHeight)
                                .padding(.horizontal, 20)
                                .padding(.top, 6)
                                .id(feature.id)
                                .transition(.opacity)
                                .opacity(controller.isLauncherOpen ? 0.25 : 1)
                                .blur(radius: controller.isLauncherOpen ? 6 : 0)
                                .allowsHitTesting(!controller.isLauncherOpen)
                            if controller.isLauncherOpen {
                                // A click anywhere around the launcher closes it.
                                Color.black.opacity(0.001)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(.smooth(duration: 0.24)) { controller.closeLauncher() }
                                    }
                                AppsLauncherGrid(controller: controller)
                                    .padding(.top, 6)
                                    .transition(
                                        .scale(scale: 0.94, anchor: .top)
                                            .combined(with: .opacity)
                                    )
                                    .zIndex(1)
                            }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        IslandMessageView(
                            symbol: "square.grid.2x2",
                            title: "No features enabled",
                            message: "Turn features on in FOXNOTCH Settings."
                        )
                        .padding(.horizontal, 20)
                    }
                }
                .transition(IslandContentView.contentTransition)
            }
        }
    }

    /// Content only fades: the island's shape provides all the motion.
    /// Scaling the content as well made it wobble against the spring.
    static let contentTransition = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.05)),
        removal: .opacity.animation(.easeIn(duration: 0.08))
    )
}

/// The top row of the expanded island: what's showing (or the activity
/// selector) on the left of the notch; buttons of features that ask for
/// one (System Stats), the Apps launcher button and Settings on the right.
/// All other features live in the launcher.
private struct ExpandedHeader: View {
    let controller: IslandController
    let layout: IslandLayout

    var body: some View {
        let active = controller.activeActivities
        HStack(spacing: 0) {
            if active.count >= 2 {
                // Several things going on: pick which one to see.
                ActivitySelector(controller: controller, activities: active)
            } else {
                CurrentFeatureLabel(controller: controller)
            }
            Spacer(minLength: controller.geometry.notchSize.width + 16)
            HStack(spacing: 4) {
                ChannelBadge()
                    .padding(.trailing, 2)
                ForEach(controller.visibleFeatures.filter(\.showsHeaderButton), id: \.id) { feature in
                    FeatureHeaderButton(controller: controller, feature: feature)
                }
                AppsLauncherButton(controller: controller)
                IslandIconButton(symbol: "gearshape.fill", size: 11.5, frame: 24, tint: Theme.secondaryText, help: "FOXNOTCH Settings") {
                    controller.collapse()
                    AppCommands.openSettings()
                }
            }
        }
        .padding(.horizontal, layout.topRadius + 12)
        .animation(.smooth(duration: 0.24), value: controller.selectedFeature)
    }
}

/// Segmented choice between the activities going on now (e.g. AI Agents
/// and Music). With more than two, the unselected ones show only their
/// icon so the row fits beside the notch.
private struct ActivitySelector: View {
    let controller: IslandController
    let activities: [any IslandFeature]
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(activities, id: \.id) { feature in
                let isSelected = controller.selectedFeature == feature.id
                Button {
                    withAnimation(.smooth(duration: 0.28)) { controller.select(feature.id) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: feature.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                        if isSelected || activities.count <= 2 {
                            Text(feature.title)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(isSelected ? Theme.primaryText : Theme.secondaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Theme.purple.opacity(0.32))
                                .overlay(Capsule().stroke(Theme.purple.opacity(0.6), lineWidth: 0.5))
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(IslandPressStyle())
                .help(feature.title)
                .accessibilityLabel(feature.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.wash(0.06)))
    }
}

/// Dark colours for content on the black collapsed island, whatever the
/// appearance.
private struct ForceDark: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.environment(\.colorScheme, .dark) } else { content }
    }
}
