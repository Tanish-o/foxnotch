import AppKit
import SwiftUI

/// Settings › Live Activities (activity stack, Focus timer, live sports,
/// transfers, iPhone) and Settings › AI Agents (usage and tasks). And what's
/// possible for iPhone Live Activities. Keys go straight to the Keychain.
struct ActivitiesSettingsView: View {
    /// Settings › Live Activities or Settings › AI Agents.
    enum Part { case liveActivities, aiAgents }

    @Bindable var settings: AppSettings
    var part: Part = .liveActivities
    let secrets = SecretStore.shared

    var body: some View {
        Form {
            switch part {
            case .liveActivities:
                ActivityStackSettingsSection(settings: settings)
                sportsSection
                transfersSection
                phoneSection
            case .aiAgents:
                aiSection
                AgentTasksSection(settings: settings)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: AI usage

    private var aiSection: some View {
        Section {
            featureToggle(.aiUsage, "Show AI usage")
            Toggle("Show the selected agent's usage around the notch", isOn: $settings.aiUsageCompact)
            Toggle("Alert when a stated limit is almost or fully used", isOn: $settings.aiUsageAlerts)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Ask Claude Code for live plan limits", isOn: $settings.aiClaudeLiveLimits)
                Text("Runs your installed Claude Code briefly to ask for its session and weekly limits, as an editor would. Claude Code asks Anthropic with its own sign-in; no prompt is sent, nothing is billed, and FOXNOTCH never sees a credential. At most every 90 seconds while AI Agents is open, every 30 minutes otherwise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Token history from the agents' local logs", isOn: $settings.aiLocalUsageHistory)
                Text("Counts tokens per day, model and project from the records Claude Code, Codex, Gemini CLI and OpenCode keep on this Mac, and reads Codex's latest limits from its session logs when Codex can't be asked. Those records also hold your conversations: only the usage numbers, model names, times and folder names are read, never the text. The counts stay on this Mac for 60 days; turning this off deletes them. Costs are estimates at the providers' published API prices, not your bill.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Found automatically").fontWeight(.medium)
                Text("FOXNOTCH looks for these in their usual install locations, with no keys to enter. It never reads tokens or passwords: sign-in comes from each agent's own status command or settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(AIAgentRegistry.all.filter { $0.kind == .commandLine }, id: \.id) { agent in
                    Text("• \(agent.name): \(Self.usageNote(agent.usageSupport))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ClaudeConnectionRow()
                    .padding(.top, 4)
                Text("• AI apps (Claude, Codex, ChatGPT, Gemini, Perplexity, Cursor, Windsurf): merged into their provider's card; they don't expose sign-in or usage to other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Optional API keys").fontWeight(.medium)
            ForEach(AIUsageProviders.all, id: \.id) { provider in
                APIKeyField(
                    title: provider.name,
                    hint: provider.keyHint,
                    detail: provider.coverage,
                    account: AIUsageProviders.account(for: provider)
                )
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Not available").fontWeight(.medium)
                ForEach(AIUsageProviders.unavailable) { service in
                    Text("• \(service.name): \(service.reason)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("AI Usage")
        } footer: {
            Text("Limits come only from each agent's own interface or from official provider APIs with your keys; token history only from the agents' own records on this Mac. FOXNOTCH never guesses limits, never reads credentials, and never signs in to chat apps. Cost figures are labelled estimates.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private static func usageNote(_ support: AIAgentUsageSupport) -> String {
        switch support {
        case .supported: "plan limits from the agent itself"
        case .needsConnection: "session and weekly limits once connected (below)"
        case .notSupported(let reason): reason
        }
    }

    // MARK: Sports

    private var sportsSection: some View {
        Section {
            featureToggle(.liveSports, "Show live sports")
            ForEach(Sport.allCases) { sport in
                let provider = SportsProviders.make(sport)
                APIKeyField(
                    title: "\(sport.title) — \(provider.name)",
                    hint: provider.keyHint,
                    detail: provider.quotaNote,
                    account: sport.keyAccount
                )
            }
            Picker("Refresh followed live matches every", selection: $settings.sportsRefreshInterval) {
                Text("1 minute").tag(60.0)
                Text("2 minutes").tag(120.0)
                Text("3 minutes").tag(180.0)
                Text("5 minutes").tag(300.0)
            }
            Toggle("Highlight goals, wickets, breaks and results", isOn: $settings.sportsHighlights)
        } header: {
            Text("Live Sports")
        } footer: {
            Text("Scores refresh only for matches you follow, only while they're in play, and never while you're offline. A score that couldn't be refreshed is marked as not live. Free API plans have daily request limits.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Transfers

    private var transfersSection: some View {
        Section {
            featureToggle(.transfers, "Show downloads in progress")
            LabeledContent("Watched folder") {
                HStack {
                    Text(settings.transfersFolderURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Choose…", action: chooseFolder)
                    if !settings.transfersFolderPath.isEmpty {
                        Button("Use Downloads") { settings.transfersFolderPath = "" }
                    }
                }
            }
        } header: {
            Text("Transfers")
        } footer: {
            Text("Recognises Chrome, Edge, Brave and Arc (.crdownload), Safari (.download), Firefox (.part) and Opera downloads. Progress and time left appear only when the browser publishes the total size; otherwise progress is shown as unknown. macOS asks once for access to the folder. AirDrop progress and uploads from other apps aren't available to other apps through public APIs, so they're not shown.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.transfersFolderURL
        panel.prompt = "Watch Folder"
        if panel.runModal() == .OK, let url = panel.url {
            settings.transfersFolderPath = url.path
        }
    }

    // MARK: iPhone

    private var phoneSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 6) {
                    Text(PhoneActivitiesInfo.limitation)
                        .font(.callout)
                    Text("Instead:")
                        .font(.caption.weight(.semibold))
                    ForEach(PhoneActivitiesInfo.alternatives, id: \.self) { line in
                        Text("• " + line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .foregroundStyle(Theme.purple)
            }
        } header: {
            Text(PhoneActivitiesInfo.title)
        }
    }

    // MARK: Helpers

    private func featureToggle(_ id: FeatureID, _ title: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { settings.isFeatureEnabled(id) },
            set: { settings.setFeature(id, enabled: $0) }
        ))
    }
}

/// A secure field for one API key: saved to the Keychain, never shown again.
private struct APIKeyField: View {
    let title: String
    let hint: String
    let detail: String
    let account: String

    @State private var draft = ""
    @State private var failed = false

    var body: some View {
        let saved = SecretStore.shared.isSet(account)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).fontWeight(.medium)
                if saved {
                    Text("Saved in Keychain")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.green.opacity(0.2)))
                        .foregroundStyle(.green)
                }
                Spacer()
                if saved {
                    Button("Remove") { SecretStore.shared.set("", for: account) }
                }
            }
            HStack {
                SecureField(saved ? "Replace key" : hint, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Button("Save", action: save)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(failed ? "Couldn't save to the Keychain." : detail)
                .font(.caption)
                .foregroundStyle(failed ? .orange : .secondary)
        }
        .padding(.vertical, 2)
    }

    private func save() {
        guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        failed = !SecretStore.shared.set(draft, for: account)
        draft = ""
    }
}

/// Connects FOXNOTCH to Claude Code's status line, the only documented
/// source of Claude's session and weekly limits.
private struct ClaudeConnectionRow: View {
    @State private var state = ClaudeStatusLineBridge.state

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude Code status line (optional)").fontWeight(.medium)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch state {
            case .available:
                Button("Connect") {
                    ClaudeStatusLineBridge.connect()
                    state = ClaudeStatusLineBridge.state
                }
            case .connected:
                Button("Disconnect") {
                    ClaudeStatusLineBridge.disconnect()
                    state = ClaudeStatusLineBridge.state
                }
            case .otherStatusLine:
                EmptyView()
            }
        }
        .onAppear { state = ClaudeStatusLineBridge.state }
    }

    private var detail: String {
        switch state {
        case .available:
            "A second source of Claude limits, for when live limits are off or unavailable: Claude Code also gives them to its status line. Connect adds FOXNOTCH as that status line in ~/.claude/settings.json (a backup is kept). No credentials are read."
        case .connected:
            "Connected: limits update after each Claude Code reply (Pro, Max and Ultra plans). Disconnect removes the entry."
        case .otherStatusLine:
            "You already use your own Claude Code status line, so FOXNOTCH won't replace it. Live limits (above) don't need it."
        }
    }
}

/// Connects AI agents' lifecycle hooks, so FOXNOTCH can show when they're
/// working and when a task finishes.
private struct AgentTasksSection: View {
    @Bindable var settings: AppSettings
    @State private var states: [TaskAgent: AgentHookInstaller.State] = [:]
    @State private var notificationsDenied = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Follow agents from their session logs", isOn: $settings.aiTaskLogMonitoring)
                Text("Shows a small working indicator in the notch while Claude Code, Codex, Cursor or OpenCode works, and its result when it finishes, without connecting anything. FOXNOTCH watches the records these agents keep on this Mac and reads only when a task starts, steps and ends, the folder's name, the model and tool names. Nothing is stored or sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(TaskAgent.hookable, id: \.self) { agent in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agent.name)
                        Text(note(agent))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    switch states[agent] ?? .notInstalled {
                    case .notInstalled:
                        Text("Not installed").foregroundStyle(.secondary)
                    case .available:
                        Button("Connect") { change(agent, connect: true) }
                    case .connected:
                        Button("Disconnect") { change(agent, connect: false) }
                    }
                }
            }
            Toggle("Show the first line of the task", isOn: $settings.aiTaskSummaries)
            Toggle("Show a popup when a task finishes (failed tasks always show)", isOn: $settings.aiTaskPopups)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Also send a macOS notification", isOn: Binding(
                    get: { settings.aiTaskSystemNotifications },
                    set: { on in
                        guard on else { settings.aiTaskSystemNotifications = false; return }
                        AgentTaskNotifier.requestAuthorization { granted in
                            settings.aiTaskSystemNotifications = granted
                            notificationsDenied = !granted
                        }
                    }
                ))
                Text(notificationsDenied
                     ? "macOS didn't allow notifications from FOXNOTCH. Allow them in System Settings › Notifications."
                     : "One notification when an agent finishes, fails or stops, in Notification Centre too. Off by default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("AI Agent Tasks")
        } footer: {
            Text("Hooks are the most precise source: they also say when an agent is waiting for you. Connect adds a FOXNOTCH command to the agent's own documented hooks (a backup of its settings file is kept; Disconnect removes it). The hook passes only the event, the session, the folder's name, a tool's name and, if allowed, the first line of your prompt. A task counts as done only when the agent says so: a quiet or closed session is never called finished.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: reload)
    }

    private func note(_ agent: TaskAgent) -> String {
        switch agent {
        case .claude: "Working, waiting for you, done, failed or stopped. Also works in the Claude app's Code tab."
        case .codex: "Working, done or stopped. Codex asks you to review and trust new hooks once (in Codex)."
        case .gemini: "Working, waiting for permission and done. Gemini CLI is followed through its hooks only."
        case .opencode, .cursor: "Followed from its own records (above)."
        }
    }

    private func change(_ agent: TaskAgent, connect: Bool) {
        if connect { AgentHookInstaller.connect(agent) } else { AgentHookInstaller.disconnect(agent) }
        reload()
    }

    private func reload() {
        for agent in TaskAgent.hookable {
            let installed = AIAgentRegistry.providers.first { $0.id == agent.providerID }?
                .parts.contains { $0.kind == .commandLine && $0.locate() != nil } ?? false
            states[agent] = AgentHookInstaller.state(agent, installed: installed)
        }
    }
}
