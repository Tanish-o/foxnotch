import AppKit

// FOXNOTCH runs as a background utility (LSUIElement): no Dock icon and no
// main window. AppKit owns the lifecycle so the island panel, menu bar item
// and settings window are all managed explicitly.
MainActor.assumeIsolated {
    // `FoxNotch --claude-statusline`: run by Claude Code as its status-line
    // command (only after the user connected it). Reads Claude Code's JSON,
    // keeps the plan limits, prints one line and exits; the app isn't
    // started.
    if CommandLine.arguments.contains(ClaudeStatusLineBridge.argument) {
        ClaudeStatusLineBridge.runStatusLineCommand()
    }
    // `FoxNotch --agent-hook <agent>`: run by an AI agent's lifecycle hook
    // (only after the user connected it). Passes the event to the app and
    // exits at once.
    if CommandLine.arguments.contains(AgentHookBridge.argument) {
        AgentHookBridge.run(arguments: CommandLine.arguments)
    }
    #if DEBUG
    // `FoxNotch --render-states <folder>` writes a PNG of every island state
    // (used for design review and README screenshots), then exits.
    if let index = CommandLine.arguments.firstIndex(of: "--render-states"),
       index + 1 < CommandLine.arguments.count {
        DebugSnapshots.render(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        exit(0)
    }
    // `FoxNotch --benchmark-stats` runs the System Stats dashboard in an
    // off-screen window for 30 s and prints the CPU time it cost.
    // `FoxNotch --test-home` runs the home screen's automated checks.
    if CommandLine.arguments.contains("--test-home") {
        HomeSelfTest.run()
    }
    // `FoxNotch --test-fox` runs FOX Companion's and the settings' checks.
    if CommandLine.arguments.contains("--test-fox") {
        FoxSelfTest.run()
    }
    // `FoxNotch --test-island` runs the Default Home View and
    // Notifications checks.
    if CommandLine.arguments.contains("--test-island") {
        IslandSelfTest.run()
    }
    // `FoxNotch --test-swipe` swipes and steps through the real views.
    if CommandLine.arguments.contains("--test-swipe") {
        SwipeSelfTest.run()
    }
    // `FoxNotch --test-ai-usage` runs the AI usage and task readers' fixture checks
    // (scratch folder only; never the user's logs).
    if CommandLine.arguments.contains("--test-ai-usage") {
        let usage = AgentUsageSelfTest.runAll()
        let tasks = AgentTaskSelfTest.runAll()
        exit(usage && tasks ? 0 : 1)
    }
    // `FoxNotch --test-updates` runs the updater's checks (scratch folder
    // only, no network).
    if CommandLine.arguments.contains("--test-updates") {
        exit(UpdateSelfTest.runAll() ? 0 : 1)
    }
    if CommandLine.arguments.contains("--benchmark-stats") {
        DebugSnapshots.benchmarkSystemStats()
    }
    #endif
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
