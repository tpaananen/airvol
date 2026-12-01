@testable import AirvolCore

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
    func connectAirPods(
        volume: Double = 50, balance: Double? = 0.5, uid: String = "airpods-1",
        channels: ChannelVolumes? = nil
    ) -> FakeDevice {
        let device = FakeDevice(name: "AirPods Pro", uid: uid, volume: volume, balance: balance, channels: channels)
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
