import AirvolCore
import Foundation

/// Shows a macOS notification through osascript. A plain executable cannot use
/// UNUserNotificationCenter, which requires an app bundle.
/// `@unchecked Sendable` because `running` is only touched on the serial `queue`.
final class ScriptNotifier: Notifier, @unchecked Sendable {
    private var running: Set<Process> = []
    private let queue: DispatchQueue
    private let log: LogSink

    init(queue: DispatchQueue, log: LogSink) {
        self.queue = queue
        self.log = log
    }

    func notify(_ message: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // passed as an argument, so the message needs no AppleScript escaping
        process.arguments = [
            "-e", "on run argv", "-e", "display notification (item 1 of argv) with title \"airvol\"",
            "-e", "end run", message,
        ]
        process.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.queue.async { self.running.remove(finished) }
        }
        do {
            try process.run()
            running.insert(process)
        } catch {
            // the notification is the only user-visible alarm, so keep its text in the log
            log.log("Warning: could not show notification (\(error.localizedDescription)): \(message)")
        }
    }
}
