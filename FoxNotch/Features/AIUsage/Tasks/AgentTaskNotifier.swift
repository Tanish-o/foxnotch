import Foundation
import UserNotifications

/// Optional macOS notification when an agent's task finishes (Settings ›
/// AI & Activities, off by default; owner request 2026-12-17, DECISIONS
/// A40). FOXNOTCH only posts its own notification; it never reads or
/// mirrors other apps' notifications (D8 still stands).
///
/// The text is what the island shows: the agent, the outcome and, if the
/// user allows task text, the first line of the prompt. One notification
/// per task (same identifier as the island's completion).
@MainActor
enum AgentTaskNotifier {
    /// Asks macOS for permission; called when the user turns the setting on.
    static func requestAuthorization(completion: @escaping @MainActor (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in completion(granted) }
        }
    }

    static func post(_ task: AIAgentTask) {
        let content = UNMutableNotificationContent()
        switch task.phase {
        case .completed:
            content.title = "\(task.agent.name) finished"
            content.body = task.summary ?? "Task completed."
        case .failed(let reason):
            content.title = "\(task.agent.name) task failed"
            content.body = reason.map { "Failed: \(AIAgentTaskText.readable($0))." } ?? (task.summary ?? "Task failed.")
        case .interrupted:
            content.title = "\(task.agent.name) stopped"
            content.body = task.summary ?? "Task stopped before finishing."
        default:
            return
        }
        if let project = task.project { content.subtitle = project }
        content.sound = .default
        content.threadIdentifier = "ai-tasks"
        let request = UNNotificationRequest(identifier: "task.\(task.id).\(task.turn)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Log.app.error("AI tasks: notification not posted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
