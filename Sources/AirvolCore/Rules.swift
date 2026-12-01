import Foundation

/// Pure decision functions. No state and no side effects, so each is tested with plain values.
public enum Rules {
    static func retryDelay(attempt: Int, config: Config) -> TimeInterval {
        min(config.retryDelay * pow(2, Double(attempt - 1)), config.maxRetryDelay)
    }

    /// Worst-case enforcement time plus the last settle check, the debounce and a 1 s margin,
    /// so the last settle check and its follow-up event run before the guard window closes.
    static func minimumGuardDuration(config: Config) -> TimeInterval {
        let enforcement = (1..<max(config.maxAttempts, 1)).reduce(TimeInterval(0)) { sum, attempt in
            sum + retryDelay(attempt: attempt, config: config)
        }
        return enforcement + (config.settleChecks.last ?? 0) + config.watchDebounce + 1
    }

    static func isFinalAttempt(_ attempt: Int, config: Config) -> Bool {
        attempt >= config.maxAttempts
    }

    static func badReadOutcome(attempt: Int, config: Config) -> RetryStep {
        isFinalAttempt(attempt, config: config) ? .giveUp : .retry(after: retryDelay(attempt: attempt, config: config))
    }

    /// Returns nil after the last settle check.
    static func nextSettleCheck(index: Int, config: Config) -> SettleStep? {
        let next = index + 1
        guard next < config.settleChecks.count else { return nil }
        return SettleStep(index: next, delay: config.settleChecks[next] - config.settleChecks[index])
    }

    static func settleAction(read: DeviceRead, connectionUID: String) -> SettleAction {
        guard read.present, read.isClean else { return .skip }
        return read.uid == connectionUID ? .check : .stop
    }

    /// Combines the event of a pending re-read with a new event. A pending default-output change
    /// must survive a wake or unlock, otherwise a quick reconnect would be ignored as unchanged.
    static func mergedEvent(pending: Event?, new: Event) -> Event {
        pending == .defaultOutput || new == .defaultOutput ? .defaultOutput : new
    }

    public static func isTarget(name: String, match: String) -> Bool {
        name.lowercased().contains(match.lowercased())
    }

    static func isCentered(_ balance: Double, config: Config) -> Bool {
        abs(balance - config.targetBalance) <= config.balanceTolerance
    }

    /// A nil reading means "not ready yet" until the final attempt. Only a device that never
    /// reported a number during this connection is treated as unsupported.
    static func balanceDecision(reading: Double?, seenBefore: Bool, isFinal: Bool, config: Config) -> BalanceDecision {
        guard let balance = reading else {
            return seenBefore || !isFinal ? .notReady : .unsupported
        }
        return isCentered(balance, config: config) ? .ok : .recenter(from: balance)
    }

    /// Only lowers the volume, so a quieter starting level is kept.
    static func volumeAction(current: Double?, target: Int) -> VolumeAction {
        guard let current else { return .notReady }
        return current > Double(target) + 0.5 ? .cap(to: target) : .keep
    }

    static func passOutcome(
        volume: Double?, balance: BalanceState, previousStable: Int,
        attempt: Int, config: Config
    ) -> PassOutcome {
        let good = isVolumeOk(volume, target: config.targetVolume) && balance != .pending
        let stable = good ? previousStable + 1 : 0
        let isFinal = isFinalAttempt(attempt, config: config)

        if let volume, good, stable >= config.stablePasses || isFinal {
            // a volume of exactly target + 0.5 passes but would display rounded up
            return PassOutcome(
                stable: stable, step: .success(lockedVolume: min(roundToInt(volume), config.targetVolume)))
        }
        if isFinal {
            return PassOutcome(stable: stable, step: .giveUp)
        }
        return PassOutcome(stable: stable, step: .retry(after: retryDelay(attempt: attempt, config: config)))
    }

    static func driftAction(reading: Double?, corrections: Int, config: Config) -> DriftAction {
        guard let balance = reading, !isCentered(balance, config: config) else { return .none }
        return corrections >= config.maxCorrections ? .giveUp(at: balance) : .recenter(from: balance)
    }

    /// Smallest per-ear difference, on the 0–100 scale, that counts as a change.
    static let earChangeThreshold = 0.5

    /// Ear matches allowed from an unchanged reading. macOS often ignores the first set, so one
    /// ineffective match is retried before falling back to centering the balance.
    static let maxIneffectiveMatches = 2

    /// Sets the other ear to the level of the ear that changed since `previous`. When that is
    /// unclear, both ears get the quieter level, so a correction never raises the volume.
    /// `repeats` counts earlier matches that left the reading unchanged; after
    /// `maxIneffectiveMatches` of them the per-ear writes are treated as ineffective.
    static func earMatch(previous: ChannelVolumes?, current: ChannelVolumes?, repeats: Int = 0) -> EarMatch {
        guard let current, repeats < maxIneffectiveMatches else { return .recenter }
        switch changedEar(previous: previous, current: current) {
        case .left: return .match(level: current.left, follow: .left)
        case .right: return .match(level: current.right, follow: .right)
        case .quieter: return .match(level: min(current.left, current.right), follow: .quieter)
        }
    }

    /// Counts consecutive ear matches that started from the same reading, meaning the
    /// previous match did not reach the device.
    static func matchRepeats(lastAttempt: ChannelVolumes?, current: ChannelVolumes?, previousRepeats: Int) -> Int {
        guard let lastAttempt, let current, isSame(lastAttempt, current) else { return 0 }
        return previousRepeats + 1
    }

    static func isSame(_ a: ChannelVolumes, _ b: ChannelVolumes) -> Bool {
        abs(a.left - b.left) <= earChangeThreshold && abs(a.right - b.right) <= earChangeThreshold
    }

    static func changedEar(previous: ChannelVolumes?, current: ChannelVolumes) -> Ear {
        guard let previous else { return .quieter }
        let left = abs(current.left - previous.left) > earChangeThreshold
        let right = abs(current.right - previous.right) > earChangeThreshold
        switch (left, right) {
        case (true, false): return .left
        case (false, true): return .right
        default: return .quieter
        }
    }

    /// Same device still default (incl. wake/unlock): leave volume and balance alone.
    /// The same device announced again as default (a quick Bluetooth drop) is enforced again.
    /// A partial read is retried with the enforcement backoff; after the last attempt it ends the connection.
    static func deviceChange(
        read: DeviceRead, lastUID: String?, event: Event,
        rereadAttempt: Int, config: Config
    ) -> ChangeAction {
        if !read.isClean && !isFinalAttempt(rereadAttempt, config: config) {
            return .reread(after: retryDelay(attempt: rereadAttempt, config: config))
        }
        let unchanged = read.uid == lastUID
        if unchanged && event != .defaultOutput { return .ignore }

        let reannounced = unchanged && read.uid != nil
        let matches = read.name.map { isTarget(name: $0, match: config.deviceName) } ?? false
        return read.uid != nil && matches ? .restart(reannounced: reannounced) : .end(reannounced: reannounced)
    }

    static func isVolumeOk(_ volume: Double?, target: Int) -> Bool {
        guard let volume else { return false }
        return volume <= Double(target) + 0.5
    }

    static func roundToInt(_ value: Double) -> Int {
        Int((value + 0.5).rounded(.down))
    }
}
