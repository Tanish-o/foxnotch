import Foundation

/// Runs an agent's own, non-interactive status command and hands back its
/// output for parsing. Used only for commands that report state (e.g.
/// `codex login status`), never for anything that signs in, signs out or
/// changes settings.
///
/// Safety: no shell (arguments are passed directly), no input, a minimal
/// environment, a hard timeout, output capped at 64 KB. Callers extract
/// only the non-secret facts they need (signed in or not, which method);
/// raw output is never stored, logged or shown.
enum AIAuthenticationStatusService {
    struct Output: Sendable {
        var status: Int32
        var text: String
    }

    static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval = 8) async -> Output? {
        await Task.detached(priority: .utility) {
            runBlocking(executable, arguments, timeout: timeout)
        }.value
    }

    /// Environment for agent commands: enough to find Node and the user's
    /// config, nothing else from FOXNOTCH's own environment.
    static var environment: [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = AIAgentDiscoveryService.commandLineDirectories.map(\.path)
            + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return [
            "HOME": home,
            "PATH": path.joined(separator: ":"),
            "LANG": "en_US.UTF-8",
            "NO_COLOR": "1",
            "TERM": "dumb",
        ]
    }

    private static func runBlocking(_ executable: URL, _ arguments: [String], timeout: TimeInterval) -> Output? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) {
            if process.isRunning { process.terminate() }
        }
        var data = Data()
        let handle = pipe.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if data.count < 65_536 { data.append(chunk.prefix(65_536 - data.count)) }
        }
        process.waitUntilExit()
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }
}
