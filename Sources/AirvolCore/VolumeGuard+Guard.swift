import Foundation

/// Guard window: watches the device for balance drift and runs the settle checks after enforcement.
extension VolumeGuard {
    func startGuard(_ c: Connection, device: DeviceID) {
        c.observer = audio.observeDevice(device) { self.deviceDidChange(c) }
        c.watchedDevice = device
        c.guarded = true
        c.guardTimer = scheduler.after(config.guardDuration) {
            c.guardTimer = nil
            self.log(
                "Guard window of \(Messages.number(self.config.guardDuration)) s ended, balance no longer enforced")
            self.endGuard(c)
        }
    }

    func endGuard(_ c: Connection) {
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
    func deviceDidChange(_ c: Connection) {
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
    func settleCheck(_ c: Connection, index: Int) {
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
                guard c.guarded else { return }  // correction limit reached, guard ended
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
    func recenterBalance(_ c: Connection, device: DeviceID, reason: String) -> Bool {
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
            log(
                String(
                    format: "%@: balance still drifting (%.3f) after %d corrections, giving up for this connection",
                    reason, at, config.maxCorrections))
            endGuard(c)
            return false
        case .recenter(let from):
            c.corrections += 1
            log(
                String(
                    format: "%@: balance drifted to %.3f, re-centering (%d/%d)",
                    reason, from, c.corrections, config.maxCorrections))
            matchEars(c, device: device, reason: reason)
            return true
        }
    }

    /// Sets the other ear to the level of the ear that changed. Centering the balance instead
    /// would raise the quieter ear, because macOS keeps the louder ear's level.
    /// The baseline is not moved here: the write may be ignored, and only a later read shows it.
    func matchEars(_ c: Connection, device: DeviceID, reason: String) {
        let current = audio.channelVolumes(device)
        c.matchRepeats = Rules.matchRepeats(
            lastAttempt: c.lastMatchFrom, current: current, previousRepeats: c.matchRepeats)

        switch Rules.earMatch(previous: c.channels, current: current, repeats: c.matchRepeats) {
        case .recenter:
            if current != nil { log("\(reason): per-ear volumes not applied, centering balance instead") }
            audio.setBalance(device, config.targetBalance)
        case .match(let level, let follow):
            log("\(reason): matching both ears to \(follow.rawValue) ear (\(Messages.number(level)))")
            c.lastMatchFrom = current
            audio.setChannelVolumes(device, ChannelVolumes(left: level, right: level))
        }
    }
}
