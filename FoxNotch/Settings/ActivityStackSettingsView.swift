import SwiftUI

/// Settings section for configuring the Smart Activity Stack inside
/// Settings › Live Activities.
struct ActivityStackSettingsSection: View {
    @Bindable var settings: AppSettings

    var body: some View {
        let ordered = settings.orderedActivityCategories()
        Section {
            Toggle("Automatically switch to higher-priority activities", isOn: $settings.activityAutoSwitch)
            Toggle("Show +N indicator when multiple activities are active", isOn: $settings.activityStackIndicators)
            Picker("Switch cooldown (anti-flicker)", selection: $settings.activityAntiFlickerSeconds) {
                Text("Off").tag(0.0)
                Text("2 seconds").tag(2.0)
                Text("3 seconds").tag(3.0)
                Text("5 seconds").tag(5.0)
                Text("10 seconds").tag(10.0)
            }
            Picker("Expire completed activities after", selection: $settings.activityCompletedTTL) {
                Text("5 seconds").tag(5.0)
                Text("15 seconds").tag(15.0)
                Text("30 seconds").tag(30.0)
                Text("1 minute").tag(60.0)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Priority order & visibility")
                        .fontWeight(.medium)
                    Spacer()
                    Button("Reset Defaults") {
                        settings.resetActivityStackDefaults()
                    }
                    .controlSize(.small)
                }
                Text("Higher categories take presentation priority when auto-switching is enabled. Uncheck a category to hide it from the stack.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, category in
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { settings.isActivityCategoryEnabled(category) },
                            set: { settings.setActivityCategory(category, enabled: $0) }
                        )) {
                            Label(category.title, systemImage: category.symbolName)
                                .font(.callout)
                        }
                        Spacer()
                        Button {
                            settings.moveActivityCategory(category, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0 || category == .critical)
                        .help("Move up")

                        Button {
                            settings.moveActivityCategory(category, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == ordered.count - 1 || category == .critical)
                        .help("Move down")
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(.top, 2)
        } header: {
            Text("Smart Activity Stack")
        } footer: {
            Text("Critical alerts always bypass the cooldown. Turning off a category hides it from the stack without disabling its underlying feature.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
