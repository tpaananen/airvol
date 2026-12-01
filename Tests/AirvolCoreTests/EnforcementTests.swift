import Testing

@testable import AirvolCore

/// Volume and balance enforcement right after connect.
@Suite struct EnforcementTests {
    @Test func capsVolumeAndSucceedsAfterTwoStablePasses() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 0.3)

        #expect(h.airpods.volume == 20)
        #expect(h.log.contains("Success: volume locked at 20, balance ok after 2 attempt(s)"))
        #expect(h.notifier.messages.isEmpty)  // only failures notify
        #expect(h.guardian.status == VolumeGuard.Status(enforcing: false, guarded: true))
    }

    @Test func quieterStartingVolumeIsKept() {
        let h = Harness()
        h.connectAirPods(volume: 12)
        h.scheduler.advance(by: 1)

        #expect(h.airpods.volume == 12)
        #expect(h.audio.volumeSets.isEmpty)
        #expect(h.log.contains("Success: volume locked at 12"))
        #expect(h.notifier.messages.isEmpty)
    }

    @Test func otherDevicesAreIgnored() {
        let h = Harness()
        h.switchDefault(to: Harness.speakers)
        h.scheduler.advance(by: 30)

        #expect(h.audio.volumeSets.isEmpty)
        #expect(h.guardian.status == nil)
    }

    @Test func retriesWhileMacOSIgnoresTheVolumeSet() {
        let h = Harness()
        let airpods = FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5)
        airpods.ignoredVolumeSets = 3
        h.audio.add(Harness.airpods, airpods)
        h.switchDefault(to: Harness.airpods)
        h.scheduler.advance(by: 5)

        #expect(airpods.volume == 20)
        #expect(h.audio.volumeSets.count == 4)
        #expect(h.log.contains("after 5 attempt(s)"))
    }

    @Test func givesUpAfterMaxAttemptsAndKeepsGuarding() {
        let h = Harness()
        let airpods = FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5)
        airpods.ignoredVolumeSets = 100
        h.audio.add(Harness.airpods, airpods)
        h.switchDefault(to: Harness.airpods)
        h.scheduler.advance(by: 15)

        #expect(h.audio.volumeSets.count == 10)
        #expect(h.log.contains("Final attempt done, volume 50, balance ok"))
        #expect(
            h.notifier.messages == ["AirPods Pro connected, volume targeting to 20 did not succeed. Current volume 50"])
        #expect(h.guardian.status == VolumeGuard.Status(enforcing: false, guarded: true))
    }

    @Test func unreadableDeviceIsRetriedUntilItAnswers() {
        let h = Harness()
        let airpods = h.connectAirPods(volume: 50)
        airpods.unreadable = true
        _ = h.scheduler.after(1) { airpods.unreadable = false }
        h.scheduler.advance(by: 5)

        #expect(h.log.contains("Attempt 2: no readable target device as default output"))
        #expect(h.log.contains("Success"))
        #expect(h.guardian.status?.enforcing == false)
    }

    @Test func neverReadableDeviceStillFinishesEnforcement() {
        let h = Harness()
        let airpods = h.connectAirPods(volume: 50)
        airpods.unreadable = true
        h.scheduler.advance(by: 15)

        #expect(h.log.contains("Final attempt done, device never read back cleanly"))
        #expect(h.guardian.status?.enforcing == false)
        #expect(
            h.notifier.messages == [
                "AirPods Pro connected, volume targeting to 20 did not succeed. Device could not be read"
            ])
    }

    @Test func unreadableUIDIsRetriedAndAlertsOnce() {
        let h = Harness()
        let airpods = h.connectAirPods(volume: 50)
        airpods.uidUnreadable = true
        h.scheduler.advance(by: 15)

        #expect(h.log.contains("Attempt 2: device uid is nil"))
        #expect(h.log.contains("Attempt 10: device uid is nil"))
        #expect(h.log.contains("Final attempt done, device never read back cleanly"))
        #expect(
            h.notifier.messages == [
                "AirPods Pro connected, volume targeting to 20 did not succeed. Device could not be read"
            ])
        #expect(h.guardian.status == VolumeGuard.Status(enforcing: false, guarded: true))
    }

    @Test func unreadableVolumeGivesUpWithUnknownVolume() {
        let h = Harness()
        let airpods = FakeDevice(name: "AirPods Pro", uid: "airpods-1", volume: 50, balance: 0.5)
        airpods.volumeUnreadable = true
        h.audio.add(Harness.airpods, airpods)
        h.switchDefault(to: Harness.airpods)
        h.scheduler.advance(by: 15)

        #expect(h.audio.volumeSets.isEmpty)
        #expect(h.log.contains("Attempt 10: volume n/a, balance ok, stable 0/2"))
        #expect(h.log.contains("Final attempt done, volume n/a, balance ok"))
        #expect(
            h.notifier.messages == ["AirPods Pro connected, volume targeting to 20 did not succeed. Current volume n/a"]
        )
        #expect(h.guardian.status == VolumeGuard.Status(enforcing: false, guarded: true))
    }

    @Test func missingDefaultOutputDuringEnforcementIsRetried() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.audio.defaultDevice = nil  // no change event yet
        _ = h.scheduler.after(1) { h.audio.defaultDevice = Harness.airpods }
        h.scheduler.advance(by: 5)

        #expect(h.log.contains("Warning: default output device is nil"))
        #expect(h.log.contains("Attempt 2: no readable target device as default output"))
        #expect(h.log.contains("Success: volume locked at 20"))
        #expect(h.notifier.messages.isEmpty)
        #expect(h.guardian.status == VolumeGuard.Status(enforcing: false, guarded: true))
    }

    @Test func nonTargetDefaultDuringEnforcementIsNotEnforced() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.audio.defaultDevice = Harness.speakers  // no change event yet
        h.scheduler.advance(by: 15)

        #expect(h.log.contains("Device is not a target device: MacBook Pro Speakers"))
        #expect(h.log.contains("Final attempt done, device never read back cleanly"))
        #expect(h.audio.devices[Harness.speakers]?.volume == 40)
        #expect(
            h.notifier.messages == [
                "AirPods Pro connected, volume targeting to 20 did not succeed. Device could not be read"
            ])
        #expect(h.guardian.status?.enforcing == false)
    }

    @Test func offCenterBalanceIsCenteredAndVerified() {
        let h = Harness()
        h.connectAirPods(volume: 50, balance: 0.3)
        h.scheduler.advance(by: 1)

        #expect(h.airpods.balance == 0.5)
        #expect(h.audio.balanceSets == [0.5])
        #expect(h.log.contains("Balance off-center (0.300), setting to 0.50"))
        #expect(h.log.contains("after 3 attempt(s)"))
    }

    @Test func deviceWithoutBalanceIsUnsupportedOnlyOnFinalAttempt() {
        let h = Harness()
        h.connectAirPods(volume: 50, balance: nil)
        h.scheduler.advance(by: 9)
        #expect(!h.log.contains("Balance never reported"))

        h.scheduler.advance(by: 6)
        #expect(h.log.contains("Balance never reported by AirPods Pro, treating as unsupported for this connection"))
        #expect(h.log.contains("Success: volume locked at 20, balance unsupported"))
        #expect(h.notifier.messages.isEmpty)
    }
}
