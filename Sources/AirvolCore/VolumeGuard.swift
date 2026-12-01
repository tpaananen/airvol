import Foundation

/// Caps the volume and centers the balance when a target device becomes the default output,
/// then corrects balance drift for a limited window. Decisions come from `Rules`; this class
/// only reads devices, keeps per-connection state and applies the decided actions.
///
/// Not thread-safe: call every method, and run every scheduled action, on one serial queue.
/// `@unchecked Sendable` because that queue confinement, not the compiler, prevents data races.
public final class VolumeGuard: @unchecked Sendable {
    /// Snapshot of the current connection, for tests and diagnostics.
    struct Status: Equatable {
        let enforcing: Bool
        let guarded: Bool
    }

    struct Target {
        let device: DeviceID
        let name: String
    }

    let config: Config
    let audio: AudioSystem
    let scheduler: Scheduler
    private let logger: LogSink
    let notifier: Notifier
    private var lastDeviceUID: String?
    private var connection: Connection?
    /// Pending re-read of a default device that answered only partly, and the event it handles.
    private var rereadTimer: Cancellable?
    private var rereadEvent: Event?

    public init(config: Config, audio: AudioSystem, scheduler: Scheduler, log: LogSink, notifier: Notifier) {
        self.config = config
        self.audio = audio
        self.scheduler = scheduler
        self.logger = log
        self.notifier = notifier
    }

    var status: Status? {
        connection.map { Status(enforcing: $0.enforcing, guarded: $0.guarded) }
    }

    // MARK: device changes

    /// Entry point: call on default-output change, wake/unlock and startup.
    public func defaultOutputChanged(_ event: Event) {
        let merged = Rules.mergedEvent(pending: rereadEvent, new: event)
        cancelReread()
        checkDefaultOutput(merged, attempt: 1)
    }

    private func checkDefaultOutput(_ event: Event, attempt: Int) {
        let (device, read) = readDefaultOutput()
        let name = read.name ?? "nil"

        let action = Rules.deviceChange(
            read: read, lastUID: lastDeviceUID, event: event, rereadAttempt: attempt, config: config)
        switch action {
        case .ignore:
            return
        case .reread(let delay):
            // lastDeviceUID stays unchanged, so the re-read is compared against the previous device
            log("Warning: device name or uid unreadable, retrying")
            rereadEvent = event
            rereadTimer = scheduler.after(delay) {
                self.rereadTimer = nil
                self.rereadEvent = nil
                self.checkDefaultOutput(event, attempt: attempt + 1)
            }
        case .end(let reannounced):
            noteChange(name: name, event: event, reannounced: reannounced, uid: read.uid)
            endConnection()
        case .restart(let reannounced):
            noteChange(name: name, event: event, reannounced: reannounced, uid: read.uid)
            endConnection()
            if let device, let uid = read.uid { startConnection(device: device, uid: uid, name: name) }
        }
    }

    private func noteChange(name: String, event: Event, reannounced: Bool, uid: String?) {
        if reannounced { log("Default output re-announced: \(name)") }
        lastDeviceUID = uid
        log("Device changed: \(name)" + Self.suffix(for: event))
    }

    private static func suffix(for event: Event) -> String {
        switch event {
        case .defaultOutput: return " (default output)"
        case .wake: return " (wake)"
        case .startup: return ""
        }
    }

    private func startConnection(device: DeviceID, uid: String, name: String) {
        let c = Connection(uid: uid, name: name)
        connection = c
        startGuard(c, device: device)
        enforce(c, attempt: 1, stable: 0)
    }

    private func endConnection() {
        guard let c = connection else { return }
        c.stepTimer?.cancel()
        c.stepTimer = nil
        endGuard(c)
        connection = nil
    }

    // MARK: helpers

    /// The default output device when it is a target device, otherwise nil.
    func currentTargetDevice() -> Target? {
        guard let device = audio.defaultOutputDevice() else {
            log("Warning: default output device is nil")
            return nil
        }
        guard let name = audio.name(device) else {
            log("Warning: device name is nil")
            return nil
        }
        guard Rules.isTarget(name: name, match: config.deviceName) else {
            log("Device is not a target device: \(name)")
            return nil
        }
        return Target(device: device, name: name)
    }

    func readDefaultOutput() -> (device: DeviceID?, read: DeviceRead) {
        let device = audio.defaultOutputDevice()
        let read = DeviceRead(present: device != nil, name: device.flatMap(audio.name), uid: device.flatMap(audio.uid))
        return (device, read)
    }

    private func cancelReread() {
        rereadTimer?.cancel()
        rereadTimer = nil
        rereadEvent = nil
    }

    /// Keeps a single pending retry or settle-check timer per connection.
    func schedule(_ c: Connection, after delay: TimeInterval, _ action: @escaping () -> Void) {
        c.stepTimer?.cancel()
        c.stepTimer = scheduler.after(delay) {
            c.stepTimer = nil  // fired; clear before the action schedules the next one
            action()
        }
    }

    func log(_ message: String) {
        logger.log(message)
    }
}
