import Foundation

enum AppleScriptError: Error, Equatable {
    /// The user declined (or has not yet allowed) Automation for this app
    /// in System Settings › Privacy & Security › Automation.
    case notAuthorized
    case failed(code: Int, message: String)
}

/// Runs AppleScript off the main thread. The first script sent to each app
/// can show the system Automation prompt and block until it is answered, so
/// scripts never run on the main thread. Compiled scripts are cached.
final class AppleScriptRunner: @unchecked Sendable {
    static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "com.foxnotch.applescript", qos: .userInitiated)
    /// Only touched on `queue`.
    private var compiled: [String: NSAppleScript] = [:]

    func run(_ source: String) async -> Result<NSAppleEventDescriptor, AppleScriptError> {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.execute(source))
            }
        }
    }

    private func execute(_ source: String) -> Result<NSAppleEventDescriptor, AppleScriptError> {
        let script: NSAppleScript
        if let cached = compiled[source] {
            script = cached
        } else if let created = NSAppleScript(source: source) {
            compiled[source] = created
            script = created
        } else {
            return .failure(.failed(code: 0, message: "Could not create script"))
        }

        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
            // -1743: errAEEventNotPermitted. -1744: would need to ask the user.
            if code == -1743 || code == -1744 {
                return .failure(.notAuthorized)
            }
            return .failure(.failed(code: code, message: message))
        }
        return .success(result)
    }
}

extension NSAppleEventDescriptor {
    /// Items of an AppleScript list result (1-based in AppleScript).
    var listItems: [NSAppleEventDescriptor] {
        guard numberOfItems > 0 else { return [] }
        return (1...numberOfItems).compactMap { atIndex($0) }
    }
}
