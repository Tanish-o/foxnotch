import SwiftUI

/// Subtle `+N` pill rendered on the collapsed island when multiple live
/// activities are stacked behind the primary activity.
struct StackCountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("+\(count)")
                .font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Theme.purple.opacity(0.85)))
                .overlay(Capsule().strokeBorder(Theme.purpleLight.opacity(0.6), lineWidth: 0.5))
                .accessibilityLabel("\(count) more active \(count == 1 ? "activity" : "activities")")
        }
    }
}

/// Header button that opens/closes the Smart Activity Stack overview card list.
struct StackOverviewButton: View {
    let controller: IslandController

    var body: some View {
        let isOpen = controller.isStackOverviewOpen
        let count = controller.activityStack.count
        Button {
            withAnimation(controller.prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.24)) {
                controller.toggleStackOverview()
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "square.stack.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
            }
            .foregroundStyle(isOpen ? Theme.onAccent : Theme.primaryText)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background {
                Capsule()
                    .fill(isOpen ? Theme.purple : Theme.wash(0.08))
                    .overlay(Capsule().strokeBorder(isOpen ? Theme.purpleLight.opacity(0.6) : Theme.hairline, lineWidth: 0.5))
            }
            .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
        .help("Smart Activity Stack (\(count))")
        .accessibilityLabel("Smart Activity Stack, \(count) active")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// Expanded Smart Activity Stack overview: shows every active, paused,
/// completed, or alert activity as its own interactive card.
struct ActivityStackView: View {
    let controller: IslandController

    var body: some View {
        let stack = controller.activityStack
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.purpleLight)
                Text("Activity Stack")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                if !stack.isEmpty {
                    Text("\(stack.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.purpleLight)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.purple.opacity(0.2)))
                }
                Spacer()
                if stack.count >= 2 {
                    Button {
                        _ = controller.cycleActivity(by: 1)
                    } label: {
                        Label("Next", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Theme.wash(0.07)))
                    }
                    .buttonStyle(IslandPressStyle())
                    .help("Cycle to next activity")
                }
                Button("Done") {
                    withAnimation(controller.prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.24)) {
                        controller.closeStackOverview()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.purpleLight)
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 4)

            if stack.isEmpty {
                IslandMessageView(
                    symbol: "square.stack",
                    title: "No active items",
                    message: "Live activities like Music, AI tasks, downloads, and sports appear here as they run."
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(stack) { item in
                            ActivityStackCard(
                                item: item,
                                isSelected: controller.selectedFeature == item.id,
                                onSelect: {
                                    withAnimation(controller.prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.28)) {
                                        controller.select(item.id)
                                    }
                                },
                                onDismiss: item.isDismissible ? {
                                    withAnimation(controller.prefersReducedMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.24)) {
                                        controller.dismissActivity(item.id)
                                    }
                                } : nil
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct ActivityStackCard: View {
    let item: StackedActivity
    let isSelected: Bool
    let onSelect: () -> Void
    let onDismiss: (() -> Void)?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onSelect) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(item.statusColor.opacity(0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(item.statusColor.opacity(0.35), lineWidth: 0.5)
                            )
                        Image(systemName: item.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(item.statusColor)
                    }
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.primaryText)
                                .lineLimit(1)
                            ActivityStatePill(state: item.state)
                            if item.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(Theme.purpleLight)
                                    .accessibilityLabel("Primary activity")
                            }
                        }
                        HStack(spacing: 5) {
                            Text(item.subtitle ?? item.category.shortTitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("·")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.tertiaryText)
                            Text(item.updatedAt, style: .relative)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(Theme.tertiaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.wash(hovering ? 0.14 : 0.06)))
                        .contentShape(Circle())
                }
                .buttonStyle(IslandPressStyle())
                .help("Dismiss \(item.title)")
                .accessibilityLabel("Dismiss \(item.title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Theme.purple.opacity(0.16) : Theme.wash(hovering ? 0.08 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? Theme.purple.opacity(0.55) : Theme.hairline,
                    lineWidth: isSelected ? 1 : 0.5
                )
        )
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }
}

private struct ActivityStatePill: View {
    let state: ActivityState

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(state.tint)
                .frame(width: 4.5, height: 4.5)
            Text(state.title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(state.tint)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(Capsule().fill(state.tint.opacity(0.14)))
    }
}
