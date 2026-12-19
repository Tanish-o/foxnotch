import SwiftUI

/// Settings › Notifications: which banners FOXNOTCH shows in the island,
/// muted devices, repeats, and the indicators around the collapsed notch.
///
/// These are FOXNOTCH's own island banners; FOXNOTCH doesn't read or mirror
/// macOS notifications. Every switch hides only what is shown: monitoring,
/// the fox, Home widgets and each feature keep working, and critical alerts
/// (critically low battery, a failed AI task) always show.
struct NotificationSettingsView: View {
    @Bindable var settings: AppSettings
    let registry: FeatureRegistry

    var body: some View {
        Form {
            Section {
                DetailToggle(title: "Only critical alerts",
                             detail: "Hides every banner except critically low battery (10% and 5%) and failed AI tasks. Volume and brightness still show when you press their keys.",
                             isOn: $settings.onlyCriticalNotices)
            } footer: {
                Caption("Switching a banner off only hides it: FOXNOTCH keeps watching, so the fox, Home widgets, the island's views and critical alerts keep working. The same banner for something that hasn't changed isn't shown again.")
            }

            Section("Devices and Connections") {
                noticeToggle(.phones)
                noticeToggle(.bluetooth)
                DetailToggle(title: "Also show disconnections",
                             detail: "A banner when a device disconnects, not only when it connects.",
                             isOn: $settings.showDeviceDisconnects)
                    .disabled(!devicesShown)
                Picker(selection: $settings.deviceRepeatInterval) {
                    ForEach(BannerRepeatInterval.allCases) { Text($0.title).tag($0) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show the same device again")
                        Caption("For devices that connect and disconnect on their own.")
                    }
                }
                .disabled(!devicesShown)
                noticeToggle(.wifi)
            }

            MutedDevicesSection(settings: settings)

            Section("Power") {
                noticeToggle(.power)
                noticeToggle(.battery)
            }

            Section {
                noticeToggle(.volume)
                DetailToggle(title: "Show volume only in FOXNOTCH",
                             detail: "FOXNOTCH handles the volume keys so the macOS volume indicator doesn't appear. Needs Accessibility.",
                             isOn: $settings.replaceVolumeIndicator)
                    .disabled(!settings.isNoticeEnabled(.volume))
                noticeToggle(.brightness)
                DetailToggle(title: "Show brightness only in FOXNOTCH",
                             detail: "FOXNOTCH handles the brightness keys so the macOS Display indicator doesn't appear. Needs Accessibility.",
                             isOn: $settings.replaceBrightnessIndicator)
                    .disabled(!settings.isNoticeEnabled(.brightness))
            } header: {
                Text("Mac Controls")
            } footer: {
                Caption("With volume or brightness off, macOS shows its own indicator for those keys again.")
            }

            Section("Activities") {
                noticeToggle(.aiTasks, feature: .aiUsage)
                noticeToggle(.aiLimits, feature: .aiUsage)
                noticeToggle(.downloads, feature: .transfers)
                noticeToggle(.sports, feature: .liveSports)
                noticeToggle(.focus, feature: .focus)
            }

            Section {
                indicatorToggle(.music, feature: .music)
                indicatorToggle(.downloads, feature: .transfers)
                indicatorToggle(.aiTasks, feature: .aiUsage)
                indicatorToggle(.sports, feature: .liveSports)
                indicatorToggle(.focus, feature: .focus)
            } header: {
                Text("Around the Notch")
            } footer: {
                Caption("What the collapsed island shows on either side of the notch. A hidden one keeps running and is still in the open island.")
            }
        }
        .formStyle(.grouped)
    }

    /// Any device banner can show, so the device options matter.
    private var devicesShown: Bool {
        !settings.onlyCriticalNotices && (settings.isNoticeEnabled(.phones) || settings.isNoticeEnabled(.bluetooth))
    }

    private func noticeToggle(_ notice: IslandNotice, feature: FeatureID? = nil) -> some View {
        let featureOff = feature.map { !settings.isFeatureEnabled($0) } ?? false
        let featureName = feature.flatMap { registry.feature($0)?.title }
        var detail = notice.detail
        if featureOff, let featureName {
            detail += " \(featureName) is switched off in Features."
        } else if settings.onlyCriticalNotices, !notice.isFeedback {
            detail += notice.hasCriticalAlerts ? " Only its critical alerts show now." : " Hidden while only critical alerts show."
        }
        return Toggle(isOn: Binding(
            get: { settings.isNoticeEnabled(notice) },
            set: { settings.setNotice(notice, enabled: $0) }
        )) {
            NotificationRowLabel(title: notice.title, detail: detail, symbolName: notice.symbolName)
        }
        .disabled(featureOff)
    }

    private func indicatorToggle(_ indicator: IslandIndicator, feature: FeatureID) -> some View {
        let featureOff = !settings.isFeatureEnabled(feature)
        var detail = indicator.detail
        if featureOff, let name = registry.feature(feature)?.title {
            detail += " \(name) is switched off in Features."
        }
        return Toggle(isOn: Binding(
            get: { settings.isIndicatorEnabled(indicator) },
            set: { settings.setIndicator(indicator, enabled: $0) }
        )) {
            NotificationRowLabel(title: indicator.title, detail: detail, symbolName: indicator.symbolName)
        }
        .disabled(featureOff)
    }
}

/// An icon, a title and a plain explanation, read together by VoiceOver.
private struct NotificationRowLabel: View {
    let title: String
    let detail: String
    let symbolName: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Caption(detail)
            }
        } icon: {
            Image(systemName: symbolName)
                .foregroundStyle(Theme.purple)
                .accessibilityHidden(true)
        }
    }
}

/// Per-device switches: the devices paired with this Mac, plus any muted
/// device that is no longer paired (so it can be unmuted).
private struct MutedDevicesSection: View {
    @Bindable var settings: AppSettings
    @State private var paired: [SystemEventDevice] = []
    @State private var bluetooth = Permissions.bluetooth

    var body: some View {
        Section {
            if bluetooth != .granted {
                Caption("Bluetooth permission is needed to list your devices (Privacy & Permissions).")
            } else if devices.isEmpty {
                Caption("No paired Bluetooth devices.")
            }
            ForEach(devices) { device in
                Toggle(isOn: Binding(
                    get: { !settings.isDeviceMuted(id: device.id) },
                    set: { settings.setDevice(id: device.id, name: device.name, muted: !$0) }
                )) {
                    NotificationRowLabel(title: device.name, detail: detail(for: device),
                                         symbolName: device.isPhoneOrComputer ? "iphone" : "dot.radiowaves.left.and.right")
                }
                .accessibilityHint("Switch off to mute this device's banners.")
            }
        } header: {
            HStack {
                Text("Devices")
                Spacer()
                Button("Refresh") { reload() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(bluetooth != .granted)
                    .accessibilityLabel("Refresh the device list")
            }
        } footer: {
            Caption("Switch a device off to mute it: no banner and no greeting from the fox when it connects or disconnects. FOXNOTCH still sees it, so unmuting works at once.")
        }
        .onAppear(perform: reload)
    }

    private var devices: [SystemEventDevice] {
        let pairedIDs = Set(paired.map(\.id))
        let mutedOnly = settings.mutedDevices
            .filter { !pairedIDs.contains($0.key) }
            .map { SystemEventDevice(id: $0.key, name: $0.value, isPhoneOrComputer: BluetoothMonitor.isPhoneOrComputer(classMajor: 0, name: $0.value)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return paired + mutedOnly
    }

    private func detail(for device: SystemEventDevice) -> String {
        if settings.isDeviceMuted(id: device.id) { return "Muted." }
        let kind: IslandNotice = device.isPhoneOrComputer ? .phones : .bluetooth
        if !settings.isNoticeEnabled(kind) {
            return "Hidden by “\(kind.title)” above."
        }
        return device.isPhoneOrComputer ? "iPhone, iPad or Mac." : "Accessory."
    }

    private func reload() {
        bluetooth = Permissions.bluetooth
        // Reading the paired list needs the Bluetooth permission; without
        // it macOS would ask from here, so don't touch IOBluetooth.
        paired = bluetooth == .granted ? BluetoothMonitor.pairedDevices() : []
    }
}
