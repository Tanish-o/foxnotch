import Foundation

/// Watches one kind of Mac event. Monitors are independent: each owns its
/// system observation, keeps whatever state it needs to turn raw changes into
/// meaningful events (and to stay quiet at launch), and hands finished
/// `SystemEvent`s to `emit`. They run on the main thread.
@MainActor
protocol SystemEventMonitor: AnyObject {
    var kind: SystemEventKind { get }
    func start(emit: @escaping (SystemEvent) -> Void)
    func stop()
}
