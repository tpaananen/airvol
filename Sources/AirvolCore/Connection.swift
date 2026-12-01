extension VolumeGuard {
    /// State for one connection of a target device. Enforcement, the guard window and the
    /// settle checks all read and write it, always on the guard's serial queue.
    final class Connection {
        // Identity of the connected device.
        let uid: String
        /// Name at connect; used in alerts when the device cannot be read later.
        let name: String

        // Balance support and alerts.
        var balanceSeen = false
        var balanceUnsupported = false
        var alertShown = false

        // Drift correction inside the guard window.
        var corrections = 0
        /// Per-ear volumes last read while the balance was even, used to find the ear that changed.
        var channels: ChannelVolumes?
        /// Reading the last ear match started from, and how many matches in a row started from it.
        var lastMatchFrom: ChannelVolumes?
        var matchRepeats = 0

        // Phase flags.
        /// Initial enforcement is running; drift events are left to it.
        var enforcing = true
        /// Inside the guard window; drift is corrected.
        var guarded = false

        // Device observation and timers.
        var watchedDevice: DeviceID?
        var observer: Cancellable?
        /// Single pending enforcement retry or settle check, so the two chains never overlap.
        var stepTimer: Cancellable?
        var debounceTimer: Cancellable?
        var guardTimer: Cancellable?

        init(uid: String, name: String) {
            self.uid = uid
            self.name = name
        }
    }
}
