import Foundation

/// Initial enforcement: caps the volume and centers the balance until enough passes are stable
/// or the attempts run out, then hands over to the guard window.
extension VolumeGuard {
    func enforce(_ c: Connection, attempt: Int, stable: Int) {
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
        let outcome = Rules.passOutcome(
            volume: volume, balance: balance, previousStable: stable,
            attempt: attempt, config: config)
        log(
            "Attempt \(attempt): volume \(Messages.shownVolume(volume)), balance \(balance.rawValue), "
                + "stable \(outcome.stable)/\(config.stablePasses)")

        switch outcome.step {
        case .success(let lockedVolume):
            // no notification on success: osascript costs more memory than the whole agent
            log("Success: volume locked at \(lockedVolume), balance \(balance.rawValue) after \(attempt) attempt(s)")
            finishEnforcement(c)
        case .giveUp:
            log("Final attempt done, volume \(Messages.shownVolume(volume)), balance \(balance.rawValue)")
            alertOnce(
                c,
                Messages.failureAlert(name: target.name, target: config.targetVolume, volume: volume, balance: balance))
            finishEnforcement(c)
        case .retry(let delay):
            schedule(c, after: delay) { self.enforce(c, attempt: attempt + 1, stable: outcome.stable) }
        }
    }

    /// Counts a failed pass and retries, so enforcement always ends through `finishEnforcement`.
    /// If the device really went away, its change event ends the connection and its timers.
    func badRead(_ c: Connection, attempt: Int, reason: String) {
        log("Attempt \(attempt): \(reason)")
        switch Rules.badReadOutcome(attempt: attempt, config: config) {
        case .giveUp:
            log("Final attempt done, device never read back cleanly")
            alertOnce(c, Messages.unreadableAlert(name: c.name, target: config.targetVolume))
            finishEnforcement(c)
        case .retry(let delay):
            schedule(c, after: delay) { self.enforce(c, attempt: attempt + 1, stable: 0) }
        }
    }

    /// Hands over from enforcement to drift correction (watcher + settle checks).
    func finishEnforcement(_ c: Connection) {
        c.enforcing = false
        c.channels = c.watchedDevice.flatMap(audio.channelVolumes)
        schedule(c, after: config.settleChecks[0]) { self.settleCheck(c, index: 0) }
    }

    func checkBalance(_ c: Connection, target: Target, isFinal: Bool) -> BalanceState {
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
            return .pending  // an immediate read-back is unreliable; verify on the next pass
        }
    }

    /// Returns the volume after capping, or nil when the device does not respond.
    func capVolume(_ device: DeviceID) -> Double? {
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

    /// Shows at most one notification per connection.
    func alertOnce(_ c: Connection, _ message: String) {
        guard !c.alertShown else { return }
        c.alertShown = true
        notifier.notify(message)
    }
}
