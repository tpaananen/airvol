import AppKit
import Foundation

/// Forwards wake-from-sleep and screen-unlock to `onWake` on `queue`.
final class WakeObserver {
    private var tokens: [NSObjectProtocol] = []

    init(queue: DispatchQueue, onWake: @escaping @Sendable () -> Void) {
        let forward: @Sendable (Notification) -> Void = { _ in queue.async(execute: onWake) }
        tokens.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: nil, using: forward))
        tokens.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil, using: forward))
    }
}
