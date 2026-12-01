/// CoreAudio device identifier (same as `AudioObjectID`).
public typealias DeviceID = UInt32

/// Something that can be stopped: a pending timer or a property listener.
public protocol Cancellable {
    func cancel()
}

/// The audio operations the guard needs. Volume is 0–100, balance 0.0 (left) – 1.0 (right).
/// A nil reading means the device did not answer (not ready, disconnecting or unsupported).
public protocol AudioSystem {
    func defaultOutputDevice() -> DeviceID?
    func name(_ device: DeviceID) -> String?
    func uid(_ device: DeviceID) -> String?
    func volume(_ device: DeviceID) -> Double?
    func setVolume(_ device: DeviceID, _ volume: Double)
    func balance(_ device: DeviceID) -> Double?
    func setBalance(_ device: DeviceID, _ balance: Double)
    /// Calls `onChange` when the device's output volume or balance changes, until cancelled.
    func observeDevice(_ device: DeviceID, onChange: @escaping () -> Void) -> Cancellable
}

/// Runs an action once after a delay in seconds.
public protocol Scheduler {
    func after(_ seconds: Double, _ action: @escaping () -> Void) -> Cancellable
}

public protocol LogSink {
    func log(_ message: String)
}

/// Shows a short user-visible message.
public protocol Notifier {
    func notify(_ message: String)
}
