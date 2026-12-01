import AirvolCore
import AppKit
import Foundation
import os

/// Runs actions on one serial queue, the same queue CoreAudio listeners use.
final class DispatchScheduler: Scheduler {
    private let queue: DispatchQueue

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func after(_ seconds: Double, _ action: @escaping () -> Void) -> Cancellable {
        let item = DispatchWorkItem(block: action)
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
        return item
    }
}

extension DispatchWorkItem: Cancellable {}

/// Writes to the macOS unified log (subsystem com.airvol). Also prints when run in a terminal.
final class UnifiedLog: LogSink {
    private let logger = Logger(subsystem: "com.airvol", category: "guard")
    private let echo: Bool

    init(echo: Bool) {
        self.echo = echo
    }

    func log(_ message: String) {
        // .public: device names are not secret here, and private values would show as <private>
        logger.notice("\(message, privacy: .public)")
        if echo { print(message) }
    }
}

/// Shows a macOS notification through osascript. A plain executable cannot use
/// UNUserNotificationCenter, which requires an app bundle.
final class ScriptNotifier: Notifier {
    private var running: Set<Process> = []
    private let queue: DispatchQueue

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func notify(_ message: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // passed as an argument, so the message needs no AppleScript escaping
        process.arguments = ["-e", "on run argv", "-e", "display notification (item 1 of argv) with title \"airvol\"",
                             "-e", "end run", message]
        process.terminationHandler = { [weak self] finished in
            self?.queue.async { self?.running.remove(finished) }
        }
        if (try? process.run()) != nil { running.insert(process) }
    }
}

/// Forwards wake-from-sleep and screen-unlock to `onWake` on `queue`.
final class WakeObserver {
    private var tokens: [NSObjectProtocol] = []

    init(queue: DispatchQueue, onWake: @escaping () -> Void) {
        let forward: (Notification) -> Void = { _ in queue.async(execute: onWake) }
        tokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: nil, using: forward))
        tokens.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil, using: forward))
    }
}
