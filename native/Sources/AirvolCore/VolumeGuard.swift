import Foundation

/// Caps the volume and centers the balance when a target device becomes the default output,
/// then corrects balance drift for a limited window. Decisions come from `Rules`; this class
/// only reads devices, keeps per-connection state and applies the decided actions.
///
/// Not thread-safe: call every method, and run every scheduled action, on one serial queue.
public final class VolumeGuard {
    /// Snapshot of the current connection, for tests and diagnostics.
    public struct Status: Equatable {
        public let enforcing: Bool
        public let guarded: Bool
    }

    /// State for one connection of a target device.
    final class Connection {
        let uid: String
        /// Name at connect; used in alerts when the device cannot be read later.
        let name: String
        var balanceSeen = false
        var balanceUnsupported = false
        var alertShown = false
        var corrections = 0
        /// Per-ear volumes last read while the balance was even, used to find the ear that changed.
        var channels: ChannelVolumes?
        /// Reading the last ear match started from, and how many matches in a row started from it.
        var lastMatchFrom: ChannelVolumes?
        var matchRepeats = 0
        /// Initial enforcement is running; drift events are left to it.
        var enforcing = true
        /// Inside the guard window; drift is corrected.
        var guarded = false
        var watchedDevice: DeviceID?
        var observer: Cancellable?
        /// Single pending retry or settle-check timer, so chains never overlap.
        var retryTimer: Cancellable?
        var debounceTimer: Cancellable?
        var guardTimer: Cancellable?

        init(uid: String, name: String) {
            self.uid = uid
            self.name = name
        }
    }

    private struct Target {
        let device: DeviceID
        let name: String
    }

    private let config: Config
    private let audio: AudioSystem
    private let scheduler: Scheduler
    private let logger: LogSink
    private let notifier: Notifier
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

    public var status: Status? {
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

        switch Rules.deviceChange(read: read, lastUID: lastDeviceUID, event: event, rereadAttempt: attempt, config: config) {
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
        c.retryTimer?.cancel()
        c.retryTimer = nil
        endGuard(c)
        connection = nil
    }

    // MARK: enforcement

    private func enforce(_ c: Connection, attempt: Int, stable: Int) {
        let isFinal = Rules.isFinalAttempt(attempt, config: config)

        // A nil device, name or uid can be a brief bad read during the Bluetooth handshake.
        guard let target = currentTargetDevice() else {
            return badRead(c, attempt: attempt, reason: "no readable target device as default output")
        }
        guard let uid = audio.uid(target.device) else {
            return badRead(c, attempt: attempt, reason: "device uid is nil")
        }
        guard uid == c.uid else {
            // a different target is now default; its own change event starts a new connection
            log("Default device changed during enforcement, stopping")
            c.enforcing = false
            return
        }

        // center balance first so the volume is applied evenly
        let balance = checkBalance(c, target: target, isFinal: isFinal)
        let volume = capVolume(target.device)
        let outcome = Rules.passOutcome(volume: volume, balance: balance, previousStable: stable,
                                        attempt: attempt, config: config)
        log("Attempt \(attempt): volume \(Rules.shownVolume(volume)), balance \(balance.rawValue), "
            + "stable \(outcome.stable)/\(config.stablePasses)")

        switch outcome.step {
        case .success(let lockedVolume):
            // no notification on success: osascript costs more memory than the whole agent
            log("Success: volume locked at \(lockedVolume), balance \(balance.rawValue) after \(attempt) attempt(s)")
            finishEnforcement(c)
        case .giveUp:
            log("Final attempt done, volume \(Rules.shownVolume(volume)), balance \(balance.rawValue)")
            alertOnce(c, Rules.failureAlert(name: target.name, target: config.targetVolume, volume: volume, balance: balance))
            finishEnforcement(c)
        case .retry(let delay):
            schedule(c, after: delay) { self.enforce(c, attempt: attempt + 1, stable: outcome.stable) }
        }
    }

    /// Counts a failed pass and retries, so enforcement always ends through `finishEnforcement`.
    /// If the device really went away, its change event ends the connection and its timers.
    private func badRead(_ c: Connection, attempt: Int, reason: String) {
        log("Attempt \(attempt): \(reason)")
        switch Rules.badReadOutcome(attempt: attempt, config: config) {
        case .giveUp:
            log("Final attempt done, device never read back cleanly")
            alertOnce(c, Rules.unreadableAlert(name: c.name, target: config.targetVolume))
            finishEnforcement(c)
        case .retry(let delay):
            schedule(c, after: delay) { self.enforce(c, attempt: attempt + 1, stable: 0) }
        }
    }

    /// Hands over from enforcement to drift correction (watcher + settle checks).
    private func finishEnforcement(_ c: Connection) {
        c.enforcing = false
        c.channels = c.watchedDevice.flatMap(audio.channelVolumes)
        schedule(c, after: config.settleChecks[0]) { self.settleCheck(c, index: 0) }
    }

    private func checkBalance(_ c: Connection, target: Target, isFinal: Bool) -> BalanceState {
        if c.balanceUnsupported { return .unsupported }
        let reading = audio.balance(target.device)
        if reading != nil { c.balanceSeen = true }

        switch Rules.balanceDecision(reading: reading, seenBefore: c.balanceSeen, isFinal: isFinal, config: config) {
        case .ok:
            return .ok
        case .notReady:
            return .pending
        case .unsupported:
            c.balanceUnsupported = true
            log("Balance never reported by \(target.name), treating as unsupported for this connection")
            return .unsupported
        case .recenter(let from):
            log(String(format: "Balance off-center (%.3f), setting to %.2f", from, config.targetBalance))
            audio.setBalance(target.device, config.targetBalance)
            return .pending // an immediate read-back is unreliable; verify on the next pass
        }
    }

    /// Returns the volume after capping, or nil when the device does not respond.
    private func capVolume(_ device: DeviceID) -> Double? {
        switch Rules.volumeAction(current: audio.volume(device), target: config.targetVolume) {
        case .notReady:
            return nil
        case .keep:
            break
        case .cap(let to):
            audio.setVolume(device, Double(to))
        }
        return audio.volume(device)
    }

    // MARK: guard window

    private func startGuard(_ c: Connection, device: DeviceID) {
        c.observer = audio.observeDevice(device) { self.deviceDidChange(c) }
        c.watchedDevice = device
        c.guarded = true
        c.guardTimer = scheduler.after(config.guardDuration) {
            c.guardTimer = nil
            self.log("Guard window of \(Rules.number(self.config.guardDuration)) s ended, balance no longer enforced")
            self.endGuard(c)
        }
    }

    private func endGuard(_ c: Connection) {
        c.guardTimer?.cancel()
        c.debounceTimer?.cancel()
        c.observer?.cancel()
        c.guardTimer = nil
        c.debounceTimer = nil
        c.observer = nil
        c.watchedDevice = nil
        c.guarded = false
    }

    /// Debounces bursts of volume/balance events into one drift check.
    private func deviceDidChange(_ c: Connection) {
        c.debounceTimer?.cancel()
        c.debounceTimer = scheduler.after(config.watchDebounce) {
            c.debounceTimer = nil
            // changes made by initial enforcement are verified by enforcement itself
            if c.guarded, !c.enforcing, let device = c.watchedDevice {
                self.recenterBalance(c, device: device, reason: "Watcher")
            }
        }
    }

    /// Balance-only re-checks after success; volume is left alone so manual changes stick.
    /// A failed read skips only this check; a different readable device ends the checks.
    private func settleCheck(_ c: Connection, index: Int) {
        guard c.guarded else { return }
        let label = "Settle check \(index + 1)"
        let (device, read) = readDefaultOutput()

        switch Rules.settleAction(read: read, connectionUID: c.uid) {
        case .stop:
            log("\(label): default output changed, stopped")
            return
        case .skip:
            log("\(label): device not readable, skipped")
        case .check:
            if let device, !c.balanceUnsupported {
                let corrected = recenterBalance(c, device: device, reason: label)
                guard c.guarded else { return } // correction limit reached, guard ended
                if !corrected { log("\(label): balance ok") }
            }
        }

        if let next = Rules.nextSettleCheck(index: index, config: config) {
            schedule(c, after: next.delay) { self.settleCheck(c, index: next.index) }
        }
    }

    /// Corrects balance drift, usually by matching the ears (see `matchEars`). The name and the
    /// "re-centering" log text predate ear matching and are kept for log filters.
    /// Returns true when a correction was made.
    @discardableResult
    private func recenterBalance(_ c: Connection, device: DeviceID, reason: String) -> Bool {
        guard !c.balanceUnsupported, c.guarded else { return false }

        switch Rules.driftAction(reading: audio.balance(device), corrections: c.corrections, config: config) {
        case .none:
            // the only place the baseline moves: after a read shows even ears, whether from a
            // user volume change or a correction that reached the device
            c.channels = audio.channelVolumes(device) ?? c.channels
            c.lastMatchFrom = nil
            c.matchRepeats = 0
            return false
        case .giveUp(let at):
            log(String(format: "%@: balance still drifting (%.3f) after %d corrections, giving up for this connection",
                       reason, at, config.maxCorrections))
            endGuard(c)
            return false
        case .recenter(let from):
            c.corrections += 1
            log(String(format: "%@: balance drifted to %.3f, re-centering (%d/%d)",
                       reason, from, c.corrections, config.maxCorrections))
            matchEars(c, device: device, reason: reason)
            return true
        }
    }

    /// Sets the other ear to the level of the ear that changed. Centering the balance instead
    /// would raise the quieter ear, because macOS keeps the louder ear's level.
    /// The baseline is not moved here: the write may be ignored, and only a later read shows it.
    private func matchEars(_ c: Connection, device: DeviceID, reason: String) {
        let current = audio.channelVolumes(device)
        c.matchRepeats = Rules.matchRepeats(lastAttempt: c.lastMatchFrom, current: current, previousRepeats: c.matchRepeats)

        switch Rules.earMatch(previous: c.channels, current: current, repeats: c.matchRepeats) {
        case .recenter:
            if current != nil { log("\(reason): per-ear volumes not applied, centering balance instead") }
            audio.setBalance(device, config.targetBalance)
        case .match(let level, let follow):
            log("\(reason): matching both ears to \(follow.rawValue) ear (\(Rules.number(level)))")
            c.lastMatchFrom = current
            audio.setChannelVolumes(device, ChannelVolumes(left: level, right: level))
        }
    }

    // MARK: helpers

    /// The default output device when it is a target device, otherwise nil.
    private func currentTargetDevice() -> Target? {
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

    private func readDefaultOutput() -> (device: DeviceID?, read: DeviceRead) {
        let device = audio.defaultOutputDevice()
        let read = DeviceRead(present: device != nil, name: device.flatMap(audio.name), uid: device.flatMap(audio.uid))
        return (device, read)
    }

    private func cancelReread() {
        rereadTimer?.cancel()
        rereadTimer = nil
        rereadEvent = nil
    }

    /// Keeps a single pending retry/settle timer per connection.
    private func schedule(_ c: Connection, after delay: Double, _ action: @escaping () -> Void) {
        c.retryTimer?.cancel()
        c.retryTimer = scheduler.after(delay) {
            c.retryTimer = nil // fired; clear before the action schedules the next one
            action()
        }
    }

    private func alertOnce(_ c: Connection, _ message: String) {
        guard !c.alertShown else { return }
        c.alertShown = true
        notifier.notify(message)
    }

    private func log(_ message: String) {
        logger.log(message)
    }
}
