import SwiftUI

/// How a system event looks inside the island: an icon in a soft tinted
/// circle, a title, and either a level bar (volume, brightness) or a short
/// status line. Values animate in place when the same event updates.
struct SystemEventView: View {
    static let contentHeight: CGFloat = 42

    let event: SystemEvent
    @State private var appeared = false

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    if let trailing = event.trailing {
                        Text(trailing)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(tint)
                            .contentTransition(.numericText())
                    }
                }
                if let level = event.level {
                    LevelBar(level: level, tint: tint, dimmed: event.levelDimmed)
                } else if let subtitle = event.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: event)
        .onAppear { appeared = true }
        .accessibilityElement(children: .combine)
    }

    private var icon: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.18))
            Circle()
                .stroke(tint.opacity(0.35), lineWidth: 0.5)
            symbol
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 32, height: 32)
    }

    @ViewBuilder
    private var symbol: some View {
        let image = Image(systemName: event.symbol, variableValue: event.symbolValue)
        switch event.animation {
        case .none:
            image
        case .bounce:
            image.symbolEffect(.bounce, options: .nonRepeating, value: appeared)
        case .connecting:
            image.symbolEffect(.variableColor.iterative.dimInactiveLayers.nonReversing, options: .repeat(2), value: appeared)
        case .pulse:
            image.symbolEffect(.pulse, options: .repeating, isActive: appeared)
        }
    }

    private var tint: Color {
        switch event.tone {
        case .normal: Theme.purpleLight
        case .positive: Theme.positive
        case .warning: Theme.warning
        case .critical: Theme.critical
        }
    }
}

/// A thin rounded track with a glowing fill.
private struct LevelBar: View {
    var level: Double
    var tint: Color
    var dimmed: Bool

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width * CGFloat(min(max(level, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(LinearGradient(colors: [Theme.purple, tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(width, level > 0 ? 6 : 0))
                    .opacity(dimmed ? 0.35 : 1)
            }
        }
        .frame(height: 6)
    }
}
