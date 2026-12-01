@testable import AirvolCore

final class FakeDevice {
    var name: String
    var uid: String
    var volume: Double
    /// nil = device has no balance control.
    var balance: Double?
    /// When true, every read returns nil (Bluetooth handshake in progress).
    var unreadable = false
    /// When true, only the UID read returns nil; the name still reads.
    var uidUnreadable = false
    /// When true, only the volume read returns nil.
    var volumeUnreadable = false
    /// Number of upcoming volume sets that macOS silently ignores.
    var ignoredVolumeSets = 0
    /// Number of upcoming per-ear volume sets that macOS silently ignores.
    var ignoredChannelSets = 0
    /// nil = device does not report per-ear volumes.
    private(set) var channels: ChannelVolumes?

    init(name: String, uid: String, volume: Double, balance: Double?, channels: ChannelVolumes? = nil) {
        self.name = name
        self.uid = uid
        self.volume = volume
        self.balance = balance
        self.channels = channels
    }

    /// Sets both ears and derives main volume and balance like macOS: the main volume follows
    /// the louder ear, and the balance leans towards it.
    func setChannels(left: Double, right: Double) {
        channels = ChannelVolumes(left: left, right: right)
        volume = max(left, right)
        balance = FakeDevice.balance(left: left, right: right)
    }

    static func balance(left: Double, right: Double) -> Double {
        if left == right { return 0.5 }
        // 0.0 = left, 1.0 = right; the louder ear keeps full level
        return left > right ? 0.5 * (right / left) : 1 - 0.5 * (left / right)
    }
}

/// In-memory audio system. Sets notify observers like CoreAudio does.
final class FakeAudioSystem: AudioSystem {
    final class Observer: Cancellable {
        let device: DeviceID
        let onChange: () -> Void
        var cancelled = false

        init(device: DeviceID, onChange: @escaping () -> Void) {
            self.device = device
            self.onChange = onChange
        }

        func cancel() { cancelled = true }
    }

    var devices: [DeviceID: FakeDevice] = [:]
    var defaultDevice: DeviceID?
    private(set) var volumeSets: [Double] = []
    private(set) var balanceSets: [Double] = []
    private(set) var channelSets: [ChannelVolumes] = []
    private var observers: [Observer] = []

    func add(_ id: DeviceID, _ device: FakeDevice) {
        devices[id] = device
    }

    /// Balance changed by the user or by macOS restoring a stored value.
    func changeBalanceExternally(_ id: DeviceID, to balance: Double) {
        devices[id]?.balance = balance
        notify(id)
    }

    /// Per-ear volumes changed by the user or by macOS.
    func changeChannelsExternally(_ id: DeviceID, left: Double, right: Double) {
        devices[id]?.setChannels(left: left, right: right)
        notify(id)
    }

    func activeObservers(_ id: DeviceID) -> Int {
        observers.filter { $0.device == id && !$0.cancelled }.count
    }

    // MARK: AudioSystem

    func defaultOutputDevice() -> DeviceID? { defaultDevice }
    func name(_ id: DeviceID) -> String? { readable(id)?.name }
    func uid(_ id: DeviceID) -> String? { readable(id).flatMap { $0.uidUnreadable ? nil : $0.uid } }
    func volume(_ id: DeviceID) -> Double? { readable(id).flatMap { $0.volumeUnreadable ? nil : $0.volume } }
    func balance(_ id: DeviceID) -> Double? { readable(id)?.balance }

    func setVolume(_ id: DeviceID, _ volume: Double) {
        volumeSets.append(volume)
        guard let device = devices[id] else { return }
        if device.ignoredVolumeSets > 0 {
            device.ignoredVolumeSets -= 1
            return
        }
        device.volume = volume
        notify(id)
    }

    func setBalance(_ id: DeviceID, _ balance: Double) {
        balanceSets.append(balance)
        guard let device = devices[id], device.balance != nil else { return }
        if let ears = device.channels, balance == 0.5 {
            // macOS centers by raising the quieter ear to the louder one
            let louder = max(ears.left, ears.right)
            device.setChannels(left: louder, right: louder)
        }
        device.balance = balance
        notify(id)
    }

    func channelVolumes(_ id: DeviceID) -> ChannelVolumes? { readable(id)?.channels }

    func setChannelVolumes(_ id: DeviceID, _ volumes: ChannelVolumes) {
        channelSets.append(volumes)
        guard let device = devices[id], device.channels != nil else { return }
        if device.ignoredChannelSets > 0 {
            device.ignoredChannelSets -= 1
            return
        }
        device.setChannels(left: volumes.left, right: volumes.right)
        notify(id)
    }

    func observeDevice(_ id: DeviceID, onChange: @escaping () -> Void) -> Cancellable {
        let observer = Observer(device: id, onChange: onChange)
        observers.append(observer)
        return observer
    }

    private func readable(_ id: DeviceID) -> FakeDevice? {
        guard let device = devices[id], !device.unreadable else { return nil }
        return device
    }

    private func notify(_ id: DeviceID) {
        for observer in observers where observer.device == id && !observer.cancelled {
            observer.onChange()
        }
    }
}
