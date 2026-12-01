import Foundation

/// What triggered a device check.
public enum Event: Equatable {
    /// macOS changed the default output device.
    case defaultOutput
    /// The Mac woke from sleep or the screen was unlocked.
    case wake
    /// The app just started.
    case startup
}

/// Balance status of one enforcement pass.
public enum BalanceState: String, Equatable {
    case ok, pending, unsupported
}

/// What to do with a balance reading during enforcement.
public enum BalanceDecision: Equatable {
    case ok
    /// No reading yet; try again on the next pass.
    case notReady
    /// The device never reported a balance; stop asking for this connection.
    case unsupported
    case recenter(from: Double)
}

public enum VolumeAction: Equatable {
    case keep
    case cap(to: Int)
    /// No reading; the device is not ready or is disconnecting.
    case notReady
}

/// Result of one enforcement pass: the new stable-pass count and what happens next.
public struct PassOutcome: Equatable {
    public enum Step: Equatable {
        case success(lockedVolume: Int)
        case retry(after: Double)
        case giveUp
    }

    public let stable: Int
    public let step: Step
}

/// What to do with a balance reading inside the guard window.
public enum DriftAction: Equatable {
    case none
    case recenter(from: Double)
    /// Correction limit reached; macOS keeps restoring another value.
    case giveUp(at: Double)
}

/// The ear whose level the other ear is set to.
public enum Ear: String, Equatable {
    case left, right
    /// Both or neither ear changed, or there is no earlier reading.
    case quieter
}

/// How to correct balance drift inside the guard window.
public enum EarMatch: Equatable {
    /// Set both ears to `level`, the level of the `follow` ear.
    case match(level: Double, follow: Ear)
    /// Per-ear volumes are unavailable; set the balance to the target.
    case recenter
}

/// How to react to a device check.
public enum ChangeAction: Equatable {
    case ignore
    /// End the current connection only.
    case end(reannounced: Bool)
    /// End the current connection and start enforcing on the new default device.
    case restart(reannounced: Bool)
    /// The device answered only partly; read it again after a delay.
    case reread(after: Double)
}

/// What one read of the default output device returned.
public struct DeviceRead: Equatable {
    /// A default output device exists.
    public let present: Bool
    public let name: String?
    public let uid: String?

    public init(present: Bool, name: String?, uid: String?) {
        self.present = present
        self.name = name
        self.uid = uid
    }

    /// No device, or a device with both name and UID. A partial read happens during the Bluetooth handshake.
    var isClean: Bool { !present || (name != nil && uid != nil) }
}

/// Next step after a pass that could not read the device.
public enum RetryStep: Equatable {
    case retry(after: Double)
    case giveUp
}

/// What a settle check does with the current default output device.
public enum SettleAction: Equatable {
    case check
    /// The device could not be read; skip this check but keep the later ones.
    case skip
    /// Another device is the default output; no further checks.
    case stop
}

/// The next settle check and the delay until it runs.
public struct SettleStep: Equatable {
    public let index: Int
    public let delay: Double
}

/// Pure decision functions. No state and no side effects, so each is tested with plain values.
public enum Rules {
    public static func retryDelay(attempt: Int, config: Config) -> Double {
        min(config.retryDelay * pow(2, Double(attempt - 1)), config.maxRetryDelay)
    }

    /// Worst-case enforcement time plus the last settle check, the debounce and a 1 s margin,
    /// so the last settle check and its follow-up event run before the guard window closes.
    public static func minimumGuardDuration(config: Config) -> Double {
        let enforcement = (1..<max(config.maxAttempts, 1)).reduce(0.0) { sum, attempt in
            sum + retryDelay(attempt: attempt, config: config)
        }
        return enforcement + (config.settleChecks.last ?? 0) + config.watchDebounce + 1
    }

    public static func isFinalAttempt(_ attempt: Int, config: Config) -> Bool {
        attempt >= config.maxAttempts
    }

    public static func badReadOutcome(attempt: Int, config: Config) -> RetryStep {
        isFinalAttempt(attempt, config: config) ? .giveUp : .retry(after: retryDelay(attempt: attempt, config: config))
    }

    /// Returns nil after the last settle check.
    public static func nextSettleCheck(index: Int, config: Config) -> SettleStep? {
        let next = index + 1
        guard next < config.settleChecks.count else { return nil }
        return SettleStep(index: next, delay: config.settleChecks[next] - config.settleChecks[index])
    }

    public static func settleAction(read: DeviceRead, connectionUID: String) -> SettleAction {
        guard read.present, read.isClean else { return .skip }
        return read.uid == connectionUID ? .check : .stop
    }

    /// Combines the event of a pending re-read with a new event. A pending default-output change
    /// must survive a wake or unlock, otherwise a quick reconnect would be ignored as unchanged.
    public static func mergedEvent(pending: Event?, new: Event) -> Event {
        pending == .defaultOutput || new == .defaultOutput ? .defaultOutput : new
    }

    public static func isTarget(name: String, match: String) -> Bool {
        name.lowercased().contains(match.lowercased())
    }

    public static func isCentered(_ balance: Double, config: Config) -> Bool {
        abs(balance - config.targetBalance) <= config.balanceTolerance
    }

    /// A nil reading means "not ready yet" until the final attempt. Only a device that never
    /// reported a number during this connection is treated as unsupported.
    public static func balanceDecision(reading: Double?, seenBefore: Bool, isFinal: Bool, config: Config) -> BalanceDecision {
        guard let balance = reading else {
            return seenBefore || !isFinal ? .notReady : .unsupported
        }
        return isCentered(balance, config: config) ? .ok : .recenter(from: balance)
    }

    /// Only lowers the volume, so a quieter starting level is kept.
    public static func volumeAction(current: Double?, target: Int) -> VolumeAction {
        guard let current else { return .notReady }
        return current > Double(target) + 0.5 ? .cap(to: target) : .keep
    }

    public static func passOutcome(volume: Double?, balance: BalanceState, previousStable: Int,
                                   attempt: Int, config: Config) -> PassOutcome {
        let good = isVolumeOk(volume, target: config.targetVolume) && balance != .pending
        let stable = good ? previousStable + 1 : 0
        let isFinal = isFinalAttempt(attempt, config: config)

        if let volume, good, stable >= config.stablePasses || isFinal {
            // a volume of exactly target + 0.5 passes but would display rounded up
            return PassOutcome(stable: stable, step: .success(lockedVolume: min(roundToInt(volume), config.targetVolume)))
        }
        if isFinal {
            return PassOutcome(stable: stable, step: .giveUp)
        }
        return PassOutcome(stable: stable, step: .retry(after: retryDelay(attempt: attempt, config: config)))
    }

    public static func driftAction(reading: Double?, corrections: Int, config: Config) -> DriftAction {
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
    public static func earMatch(previous: ChannelVolumes?, current: ChannelVolumes?, repeats: Int = 0) -> EarMatch {
        guard let current, repeats < maxIneffectiveMatches else { return .recenter }
        switch changedEar(previous: previous, current: current) {
        case .left: return .match(level: current.left, follow: .left)
        case .right: return .match(level: current.right, follow: .right)
        case .quieter: return .match(level: min(current.left, current.right), follow: .quieter)
        }
    }

    /// Counts consecutive ear matches that started from the same reading, meaning the
    /// previous match did not reach the device.
    public static func matchRepeats(lastAttempt: ChannelVolumes?, current: ChannelVolumes?, previousRepeats: Int) -> Int {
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
    public static func deviceChange(read: DeviceRead, lastUID: String?, event: Event,
                                    rereadAttempt: Int, config: Config) -> ChangeAction {
        if !read.isClean && !isFinalAttempt(rereadAttempt, config: config) {
            return .reread(after: retryDelay(attempt: rereadAttempt, config: config))
        }
        let unchanged = read.uid == lastUID
        if unchanged && event != .defaultOutput { return .ignore }

        let reannounced = unchanged && read.uid != nil
        let matches = read.name.map { isTarget(name: $0, match: config.deviceName) } ?? false
        return read.uid != nil && matches ? .restart(reannounced: reannounced) : .end(reannounced: reannounced)
    }

    // MARK: texts

    /// Names only what failed: the volume, the balance, or both.
    public static func failureAlert(name: String, target: Int, volume: Double?, balance: BalanceState) -> String {
        let balanceText = balance == .pending ? ", balance could not be centered" : ""
        if let volume, isVolumeOk(volume, target: target) {
            return "\(name) connected, volume set to \(min(roundToInt(volume), target))" + balanceText
        }
        return "\(name) connected, volume targeting to \(target) did not succeed. Current volume \(shownVolume(volume))"
            + balanceText
    }

    /// For enforcement that never read the device; volume and balance are unknown.
    public static func unreadableAlert(name: String, target: Int) -> String {
        "\(name) connected, volume targeting to \(target) did not succeed. Device could not be read"
    }

    public static func shownVolume(_ volume: Double?) -> String {
        volume.map { String(roundToInt($0)) } ?? "n/a"
    }

    /// Formats a number without trailing zeros: 30 → "30", 2.5 → "2.5".
    public static func number(_ value: Double) -> String {
        String(format: "%g", value)
    }

    static func isVolumeOk(_ volume: Double?, target: Int) -> Bool {
        guard let volume else { return false }
        return volume <= Double(target) + 0.5
    }

    static func roundToInt(_ value: Double) -> Int {
        Int((value + 0.5).rounded(.down))
    }
}
