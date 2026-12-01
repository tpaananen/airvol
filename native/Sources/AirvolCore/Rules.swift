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

/// How to react to a device check.
public enum ChangeAction: Equatable {
    case ignore
    /// End the current connection only.
    case end(reannounced: Bool)
    /// End the current connection and start enforcing on the new default device.
    case restart(reannounced: Bool)
}

/// Pure decision functions. No state and no side effects, so each is tested with plain values.
public enum Rules {
    public static func retryDelay(attempt: Int, config: Config) -> Double {
        min(config.retryDelay * pow(2, Double(attempt - 1)), config.maxRetryDelay)
    }

    /// Worst-case enforcement time plus the last settle check.
    public static func minimumGuardDuration(config: Config) -> Double {
        let enforcement = (1..<max(config.maxAttempts, 1)).reduce(0.0) { sum, attempt in
            sum + retryDelay(attempt: attempt, config: config)
        }
        return enforcement + (config.settleChecks.last ?? 0)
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
        let isFinal = attempt >= config.maxAttempts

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

    /// Same device still default (incl. wake/unlock): leave volume and balance alone.
    /// The same device announced again as default (a quick Bluetooth drop) is enforced again.
    public static func deviceChange(newUID: String?, lastUID: String?, event: Event, isTarget: Bool) -> ChangeAction {
        let reannounced = newUID == lastUID
        if reannounced && event != .defaultOutput { return .ignore }
        return newUID != nil && isTarget ? .restart(reannounced: reannounced) : .end(reannounced: reannounced)
    }

    // MARK: texts

    public static func successAlert(name: String, lockedVolume: Int, balance: BalanceState) -> String {
        "\(name) connected, volume set to \(lockedVolume)" + (balance == .unsupported ? ", balance not adjustable" : "")
    }

    public static func failureAlert(name: String, target: Int, volume: Double?, balance: BalanceState) -> String {
        "\(name) connected, volume targeting to \(target) did not succeed. Current volume \(shownVolume(volume))"
            + (balance == .pending ? ", balance could not be centered" : "")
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
