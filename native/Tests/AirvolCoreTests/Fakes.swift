@testable import AirvolCore

/// Virtual clock: scheduled actions run only when the test calls `advance(by:)`.
final class FakeScheduler: Scheduler {
    final class Item: Cancellable {
        let time: Double
        let order: Int
        let action: () -> Void
        var cancelled = false

        init(time: Double, order: Int, action: @escaping () -> Void) {
            self.time = time
            self.order = order
            self.action = action
        }

        func cancel() { cancelled = true }
    }

    private(set) var now = 0.0
    private var items: [Item] = []
    private var nextOrder = 0

    func after(_ seconds: Double, _ action: @escaping () -> Void) -> Cancellable {
        nextOrder += 1
        let item = Item(time: now + seconds, order: nextOrder, action: action)
        items.append(item)
        return item
    }

    /// Runs due actions in time order, including ones they schedule within the window.
    func advance(by seconds: Double) {
        let end = now + seconds
        while let item = nextDue(before: end) {
            items.removeAll { $0 === item }
            now = item.time
            item.action()
        }
        now = end
    }

    var pendingCount: Int { items.filter { !$0.cancelled }.count }

    private func nextDue(before end: Double) -> Item? {
        items.filter { !$0.cancelled && $0.time <= end }
            .min { ($0.time, $0.order) < ($1.time, $1.order) }
    }
}

final class FakeDevice {
    var name: String
    var uid: String
    var volume: Double
    /// nil = device has no balance control.
    var balance: Double?
    /// When true, every read returns nil (Bluetooth handshake in progress).
    var unreadable = false
    /// Number of upcoming volume sets that macOS silently ignores.
    var ignoredVolumeSets = 0

    init(name: String, uid: String, volume: Double, balance: Double?) {
        self.name = name
        self.uid = uid
        self.volume = volume
        self.balance = balance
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
    private var observers: [Observer] = []

    func add(_ id: DeviceID, _ device: FakeDevice) {
        devices[id] = device
    }

    /// Balance changed by the user or by macOS restoring a stored value.
    func changeBalanceExternally(_ id: DeviceID, to balance: Double) {
        devices[id]?.balance = balance
        notify(id)
    }

    func activeObservers(_ id: DeviceID) -> Int {
        observers.filter { $0.device == id && !$0.cancelled }.count
    }

    // MARK: AudioSystem

    func defaultOutputDevice() -> DeviceID? { defaultDevice }
    func name(_ id: DeviceID) -> String? { readable(id)?.name }
    func uid(_ id: DeviceID) -> String? { readable(id)?.uid }
    func volume(_ id: DeviceID) -> Double? { readable(id)?.volume }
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
        device.balance = balance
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

final class RecordingLog: LogSink {
    private(set) var lines: [String] = []
    func log(_ message: String) { lines.append(message) }
    func contains(_ text: String) -> Bool { lines.contains { $0.contains(text) } }
    func clear() { lines.removeAll() }
}

final class RecordingNotifier: Notifier {
    private(set) var messages: [String] = []
    func notify(_ message: String) { messages.append(message) }
}

/// Wires a VolumeGuard to fakes. Device 1 is the AirPods, device 2 the built-in speakers.
final class Harness {
    static let airpods: DeviceID = 1
    static let speakers: DeviceID = 2

    let scheduler = FakeScheduler()
    let audio = FakeAudioSystem()
    let log = RecordingLog()
    let notifier = RecordingNotifier()
    let guardian: VolumeGuard

    init(config: Config = Config()) {
        guardian = VolumeGuard(config: config, audio: audio, scheduler: scheduler, log: log, notifier: notifier)
        audio.add(Harness.speakers, FakeDevice(name: "MacBook Pro Speakers", uid: "speakers", volume: 40, balance: 0.5))
    }

    /// Adds the AirPods and makes them the default output, as macOS does on connect.
    @discardableResult
    func connectAirPods(volume: Double = 50, balance: Double? = 0.5, uid: String = "airpods-1") -> FakeDevice {
        let device = FakeDevice(name: "AirPods Pro", uid: uid, volume: volume, balance: balance)
        audio.add(Harness.airpods, device)
        switchDefault(to: Harness.airpods)
        return device
    }

    func switchDefault(to id: DeviceID?) {
        audio.defaultDevice = id
        guardian.defaultOutputChanged(.defaultOutput)
    }

    var airpods: FakeDevice { audio.devices[Harness.airpods]! }
}
