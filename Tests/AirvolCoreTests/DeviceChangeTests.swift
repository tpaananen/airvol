import Testing

@testable import AirvolCore

/// Reactions to default-output changes, wake and startup.
@Suite struct DeviceChangeTests {
    @Test func wakeWithSameDeviceChangesNothing() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 31)
        h.airpods.volume = 60
        h.log.clear()

        h.guardian.defaultOutputChanged(.wake)
        h.scheduler.advance(by: 31)

        #expect(h.log.lines.isEmpty)
        #expect(h.airpods.volume == 60)
    }

    @Test func reannouncedSameDeviceIsEnforcedAgain() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 31)
        h.airpods.volume = 50  // quick Bluetooth drop: macOS resets to 50

        h.switchDefault(to: Harness.airpods)
        h.scheduler.advance(by: 1)

        #expect(h.log.contains("Default output re-announced: AirPods Pro"))
        #expect(h.airpods.volume == 20)
    }

    @Test func switchingAwayEndsConnectionAndAllTimers() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 0.1)

        h.switchDefault(to: Harness.speakers)

        #expect(h.log.contains("Device changed: MacBook Pro Speakers (default output)"))
        #expect(h.guardian.status == nil)
        #expect(h.scheduler.pendingCount == 0)
        #expect(h.audio.activeObservers(Harness.airpods) == 0)
    }

    @Test func switchingBackStartsNewConnection() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 1)
        h.switchDefault(to: Harness.speakers)
        h.airpods.volume = 50

        h.switchDefault(to: Harness.airpods)
        h.scheduler.advance(by: 1)

        #expect(h.airpods.volume == 20)
        #expect(h.log.lines.filter { $0.hasPrefix("Success:") }.count == 2)
    }

    @Test func enforcementStopsWhenAnotherTargetBecomesDefault() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.audio.add(3, FakeDevice(name: "AirPods Max", uid: "airpods-2", volume: 50, balance: 0.5))
        h.audio.defaultDevice = 3  // event not delivered yet
        h.scheduler.advance(by: 0.3)

        #expect(h.log.contains("Default device changed during enforcement, stopping"))
        #expect(h.guardian.status?.enforcing == false)

        h.guardian.defaultOutputChanged(.defaultOutput)
        h.scheduler.advance(by: 1)
        #expect(h.audio.devices[3]?.volume == 20)
    }

    @Test func startupWithAirPodsAlreadyDefaultIsEnforced() {
        let h = Harness()
        h.audio.add(Harness.airpods, FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5))
        h.audio.defaultDevice = Harness.airpods

        h.guardian.defaultOutputChanged(.startup)
        h.scheduler.advance(by: 1)

        #expect(h.log.contains("Device changed: AirPods Pro"))
        #expect(h.airpods.volume == 20)
    }

    @Test func unreadableNameAtConnectIsReadAgain() {
        let h = Harness()
        let airpods = FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5)
        airpods.unreadable = true
        h.audio.add(Harness.airpods, airpods)
        _ = h.scheduler.after(0.1) { airpods.unreadable = false }

        h.switchDefault(to: Harness.airpods)
        #expect(h.log.contains("Warning: device name or uid unreadable, retrying"))
        #expect(h.guardian.status == nil)

        h.scheduler.advance(by: 1)
        #expect(h.log.contains("Device changed: AirPods Pro (default output)"))
        #expect(airpods.volume == 20)
    }

    @Test func deviceChangeCancelsPendingReread() {
        let h = Harness()
        h.audio.add(Harness.airpods, FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5))
        h.airpods.unreadable = true
        h.switchDefault(to: Harness.airpods)

        h.switchDefault(to: Harness.speakers)
        #expect(h.scheduler.pendingCount == 0)
    }

    @Test func wakeDuringRereadKeepsPendingReannounce() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 31)
        h.airpods.volume = 50  // quick Bluetooth drop: macOS resets to 50
        h.airpods.unreadable = true

        h.switchDefault(to: Harness.airpods)  // re-read pending as .defaultOutput
        h.guardian.defaultOutputChanged(.wake)
        h.airpods.unreadable = false
        h.scheduler.advance(by: 1)

        #expect(h.log.contains("Default output re-announced: AirPods Pro"))
        #expect(h.airpods.volume == 20)
    }

    @Test func startupWithoutOutputDeviceDoesNothing() {
        let h = Harness()
        h.guardian.defaultOutputChanged(.startup)
        #expect(h.guardian.status == nil)
        #expect(h.scheduler.pendingCount == 0)
    }
}
