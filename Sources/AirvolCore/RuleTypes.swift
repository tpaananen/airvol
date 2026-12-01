import Foundation

/// What triggered a device check.
public enum Event: Equatable, Sendable {
    /// macOS changed the default output device.
    case defaultOutput
    /// The Mac woke from sleep or the screen was unlocked.
    case wake
    /// The app just started.
    case startup
}

/// Balance status of one enforcement pass.
enum BalanceState: String, Equatable {
    case ok, pending, unsupported
}

/// What to do with a balance reading during enforcement.
enum BalanceDecision: Equatable {
    case ok
    /// No reading yet; try again on the next pass.
    case notReady
    /// The device never reported a balance; stop asking for this connection.
    case unsupported
    case recenter(from: Double)
}

enum VolumeAction: Equatable {
    case keep
    case cap(to: Int)
    /// No reading; the device is not ready or is disconnecting.
    case notReady
}

/// Result of one enforcement pass: the new stable-pass count and what happens next.
struct PassOutcome: Equatable {
    enum Step: Equatable {
        case success(lockedVolume: Int)
        case retry(after: TimeInterval)
        case giveUp
    }

    let stable: Int
    let step: Step
}

/// What to do with a balance reading inside the guard window.
enum DriftAction: Equatable {
    case none
    case recenter(from: Double)
    /// Correction limit reached; macOS keeps restoring another value.
    case giveUp(at: Double)
}

/// The ear whose level the other ear is set to.
enum Ear: String, Equatable {
    case left, right
    /// Both or neither ear changed, or there is no earlier reading.
    case quieter
}

/// How to correct balance drift inside the guard window.
enum EarMatch: Equatable {
    /// Set both ears to `level`, the level of the `follow` ear.
    case match(level: Double, follow: Ear)
    /// Per-ear volumes are unavailable; set the balance to the target.
    case recenter
}

/// How to react to a device check.
enum ChangeAction: Equatable {
    case ignore
    /// End the current connection only.
    case end(reannounced: Bool)
    /// End the current connection and start enforcing on the new default device.
    case restart(reannounced: Bool)
    /// The device answered only partly; read it again after a delay.
    case reread(after: TimeInterval)
}

/// What one read of the default output device returned.
struct DeviceRead: Equatable {
    /// A default output device exists.
    let present: Bool
    let name: String?
    let uid: String?

    /// No device, or a device with both name and UID. A partial read happens during the Bluetooth handshake.
    var isClean: Bool { !present || (name != nil && uid != nil) }
}

/// Next step after a pass that could not read the device.
enum RetryStep: Equatable {
    case retry(after: TimeInterval)
    case giveUp
}

/// What a settle check does with the current default output device.
enum SettleAction: Equatable {
    case check
    /// The device could not be read; skip this check but keep the later ones.
    case skip
    /// Another device is the default output; no further checks.
    case stop
}

/// The next settle check and the delay until it runs.
struct SettleStep: Equatable {
    let index: Int
    let delay: TimeInterval
}
