import SwiftUI

/// Pressed state for island buttons: a quick scale-down.
struct IslandPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A round icon button used throughout the island.
struct IslandIconButton: View {
    let symbol: String
    var size: CGFloat = 13
    var frame: CGFloat = 26
    var tint: Color = Theme.primaryText
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: frame, height: frame)
                .background(Circle().fill(hovering ? Theme.raisedHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(IslandPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Placeholder shown by features that have nothing to display yet, or need
/// a permission.
struct IslandMessageView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accentGradient)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.purple.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                Text(message)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(IslandCapsuleButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Purple capsule button for primary actions inside the island.
struct IslandCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.purple.opacity(configuration.isPressed ? 0.5 : 0.75)))
            .overlay(Capsule().stroke(Theme.purpleLight.opacity(0.5), lineWidth: 0.5))
    }
}

/// A small capsule naming a non-stable build's channel (e.g. "BETA"), so
/// it's never mistaken for the released app. Shows nothing on Stable.
struct ChannelBadge: View {
    var body: some View {
        if let badge = AppIdentity.channelBadge {
            Text(badge)
                .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(Theme.purpleLight)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.purple.opacity(0.16)))
                .overlay(Capsule().strokeBorder(Theme.purple.opacity(0.45), lineWidth: 0.5))
                .accessibilityLabel("\(badge.capitalized) build")
                .help("\(AppIdentity.appName) \(AppIdentity.versionLabel)")
        }
    }
}

