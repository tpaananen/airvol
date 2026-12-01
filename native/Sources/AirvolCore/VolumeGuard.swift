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
        var balanceSeen = false
        var balanceUnsupported = false
        var alertShown = false
        var corrections = 0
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

        init(uid: String) {
            self.uid = uid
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
        let device = audio.defaultOutputDevice()
        let uid = device.flatMap(audio.uid)
        let name = device.flatMap(audio.name) ?? "nil"
        let isTarget = Rules.isTarget(name: name, match: config.deviceName)

        let action = Rules.deviceChange(newUID: uid, lastUID: lastDeviceUID, event: event, isTarget: isTarget)
        switch action {
        case .ignore:
            return
        case .end(let reannounced):
            noteChange(name: name, event: event, reannounced: reannounced, uid: uid)
            endConnection()
        case .restart(let reannounced):
            noteChange(name: name, event: event, reannounced: reannounced, uid: uid)
            endConnection()
            if let device, let uid { startConnection(device: device, uid: uid) }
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

    private func startConnection(device: DeviceID, uid: String) {
        let c = Connection(uid: uid)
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
        let isFinal = attempt >= config.maxAttempts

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
            log("Success: volume locked at \(lockedVolume), balance \(balance.rawValue) after \(attempt) attempt(s)")
            alertOnce(c, Rules.successAlert(name: target.name, lockedVolume: lockedVolume, balance: balance))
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
        if attempt >= config.maxAttempts {
            log("Final attempt done, device never read back cleanly")
            finishEnforcement(c)
        } else {
            let delay = Rules.retryDelay(attempt: attempt, config: config)
            schedule(c, after: delay) { self.enforce(c, attempt: attempt + 1, stable: 0) }
        }
    }

    /// Hands over from enforcement to drift correction (watcher + settle checks).
    private func finishEnforcement(_ c: Connection) {
        c.enforcing = false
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
    private func settleCheck(_ c: Connection, index: Int) {
        guard c.guarded else { return }
        guard let target = currentTargetDevice(), audio.uid(target.device) == c.uid else { return }

        if !c.balanceUnsupported {
            let label = "Settle check \(index + 1)"
            let corrected = recenterBalance(c, device: target.device, reason: label)
            guard c.guarded else { return } // correction limit reached, guard ended
            if !corrected { log("\(label): balance ok") }
        }

        let next = index + 1
        if next < config.settleChecks.count {
            let delay = config.settleChecks[next] - config.settleChecks[index]
            schedule(c, after: delay) { self.settleCheck(c, index: next) }
        }
    }

    /// Returns true when a correction was made.
    @discardableResult
    private func recenterBalance(_ c: Connection, device: DeviceID, reason: String) -> Bool {
        guard !c.balanceUnsupported, c.guarded else { return false }

        switch Rules.driftAction(reading: audio.balance(device), corrections: c.corrections, config: config) {
        case .none:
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
            audio.setBalance(device, config.targetBalance)
            return true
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
