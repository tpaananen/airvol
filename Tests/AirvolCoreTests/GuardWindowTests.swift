import Testing

@testable import AirvolCore

/// Balance drift correction during the guard window after connect.
@Suite struct GuardWindowTests {
    /// Connects and finishes enforcement (success at about 0.2 s).
    func connected() -> Harness {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.scheduler.advance(by: 0.5)
        return h
    }

    @Test func driftIsRecenteredAfterDebounce() {
        let h = connected()
        h.audio.changeBalanceExternally(Harness.airpods, to: 0.3)
        h.scheduler.advance(by: 0.2)
        #expect(h.airpods.balance == 0.3)

        h.scheduler.advance(by: 0.2)
        #expect(h.airpods.balance == 0.5)
        #expect(h.log.contains("Watcher: balance drifted to 0.300, re-centering (1/5)"))
    }

    @Test func eventsDuringEnforcementAreLeftToEnforcement() {
        let h = Harness()
        h.connectAirPods(volume: 50)
        h.audio.changeBalanceExternally(Harness.airpods, to: 0.3)
        h.scheduler.advance(by: 2)

        #expect(h.airpods.balance == 0.5)
        #expect(!h.log.contains("Watcher"))
    }

    @Test func settleChecksCatchSilentlyRestoredBalance() {
        let h = connected()
        h.scheduler.advance(by: 1)
        #expect(h.log.contains("Settle check 1: balance ok"))

        h.airpods.balance = 0.2  // macOS restores a stored value without a change event
        h.scheduler.advance(by: 2)
        #expect(h.log.contains("Settle check 2: balance drifted to 0.200, re-centering (1/5)"))
        #expect(h.airpods.balance == 0.5)

        h.scheduler.advance(by: 5)
        #expect(h.log.contains("Settle check 3: balance ok"))
    }

    @Test func unreadableSettleCheckIsSkippedAndLaterChecksStillRun() {
        let h = connected()
        h.airpods.unreadable = true
        h.airpods.balance = 0.2  // restored silently while unreadable
        _ = h.scheduler.after(1) { h.airpods.unreadable = false }

        h.scheduler.advance(by: 3)
        #expect(h.log.contains("Settle check 1: device not readable, skipped"))
        #expect(h.log.contains("Settle check 2: balance drifted to 0.200, re-centering (1/5)"))
        #expect(h.airpods.balance == 0.5)
    }

    @Test func settleChecksStopWhenAnotherDeviceIsDefault() {
        let h = connected()
        h.audio.defaultDevice = Harness.speakers  // change event not delivered yet
        h.scheduler.advance(by: 1)
        #expect(h.log.contains("Settle check 1: default output changed, stopped"))

        h.scheduler.advance(by: 10)
        #expect(!h.log.contains("Settle check 2"))
        #expect(h.scheduler.pendingCount == 1)  // only the guard timer, until the change event ends the connection
    }

    @Test func stopsAfterMaxCorrections() {
        let h = connected()
        for _ in 1...6 {
            h.audio.changeBalanceExternally(Harness.airpods, to: 0.3)
            h.scheduler.advance(by: 0.5)
        }

        #expect(h.log.contains("re-centering (5/5)"))
        // watcher and settle checks share the budget, so either may hit the limit
        #expect(h.log.contains("balance still drifting (0.300) after 5 corrections, giving up for this connection"))
        #expect(h.airpods.balance == 0.3)
        #expect(h.guardian.status?.guarded == false)
        #expect(h.audio.activeObservers(Harness.airpods) == 0)
    }

    @Test func driftAfterWindowIsLeftAlone() {
        let h = connected()
        h.scheduler.advance(by: 30)
        #expect(h.log.contains("Guard window of 30 s ended, balance no longer enforced"))
        #expect(h.audio.activeObservers(Harness.airpods) == 0)

        h.audio.changeBalanceExternally(Harness.airpods, to: 0.3)
        h.scheduler.advance(by: 5)
        #expect(h.airpods.balance == 0.3)
        #expect(h.scheduler.pendingCount == 0)
    }

    // MARK: per-ear matching

    /// Connects AirPods that report per-ear volumes and finishes enforcement.
    func connectedWithEars(volume: Double = 20) -> Harness {
        let h = Harness()
        h.connectAirPods(volume: volume, channels: ChannelVolumes(left: volume, right: volume))
        h.scheduler.advance(by: 0.5)
        return h
    }

    @Test func loweredEarIsFollowedByTheOtherEar() {
        let h = connectedWithEars()
        h.audio.changeChannelsExternally(Harness.airpods, left: 10, right: 20)
        h.scheduler.advance(by: 0.5)

        #expect(h.airpods.channels == ChannelVolumes(left: 10, right: 10))
        #expect(h.airpods.balance == 0.5)
        #expect(h.audio.balanceSets.isEmpty)
        #expect(h.log.contains("Watcher: balance drifted to"))
        #expect(h.log.contains("Watcher: matching both ears to left ear (10)"))
    }

    @Test func raisedEarIsFollowedByTheOtherEar() {
        let h = connectedWithEars()
        h.audio.changeChannelsExternally(Harness.airpods, left: 20, right: 35)
        h.scheduler.advance(by: 0.5)

        #expect(h.airpods.channels == ChannelVolumes(left: 35, right: 35))
        #expect(h.log.contains("Watcher: matching both ears to right ear (35)"))
    }

    @Test func bothEarsChangedSilentlyUseTheQuieterEar() {
        let h = connectedWithEars()
        h.scheduler.advance(by: 1)
        h.airpods.setChannels(left: 40, right: 15)  // macOS restores stored values without an event
        h.scheduler.advance(by: 2)

        #expect(h.airpods.channels == ChannelVolumes(left: 15, right: 15))
        #expect(h.log.contains("Settle check 2: matching both ears to quieter ear (15)"))
    }

    @Test func evenVolumeChangeMovesTheBaseline() {
        let h = connectedWithEars()
        h.audio.changeChannelsExternally(Harness.airpods, left: 40, right: 40)  // main volume raised
        h.scheduler.advance(by: 0.5)
        #expect(!h.log.contains("matching"))

        h.audio.changeChannelsExternally(Harness.airpods, left: 40, right: 25)
        h.scheduler.advance(by: 0.5)
        #expect(h.airpods.channels == ChannelVolumes(left: 25, right: 25))
        // the first settle check may catch it before the watcher's debounce
        #expect(h.log.contains(": matching both ears to right ear (25)"))
    }

    @Test func ignoredEarMatchIsRetriedFromTheOldBaseline() {
        let h = connectedWithEars()
        h.airpods.ignoredChannelSets = 1
        h.audio.changeChannelsExternally(Harness.airpods, left: 10, right: 20)
        h.scheduler.advance(by: 0.5)
        #expect(h.airpods.channels == ChannelVolumes(left: 10, right: 20))

        h.scheduler.advance(by: 3)
        #expect(h.audio.channelSets == [ChannelVolumes(left: 10, right: 10), ChannelVolumes(left: 10, right: 10)])
        #expect(h.airpods.channels == ChannelVolumes(left: 10, right: 10))
        #expect(h.audio.balanceSets.isEmpty)
    }

    @Test func ineffectiveEarMatchesFallBackToCentering() {
        let h = connectedWithEars()
        h.airpods.ignoredChannelSets = .max
        h.audio.changeChannelsExternally(Harness.airpods, left: 10, right: 20)
        h.scheduler.advance(by: 10)

        #expect(h.audio.channelSets.count == 2)
        #expect(h.audio.balanceSets == [0.5])
        #expect(h.airpods.balance == 0.5)
        #expect(h.guardian.status?.guarded == true)
    }

    @Test func earMatchingSharesTheCorrectionLimit() {
        let h = connectedWithEars()
        for _ in 1...6 {
            h.audio.changeChannelsExternally(Harness.airpods, left: 5, right: 20)
            h.scheduler.advance(by: 0.5)
            h.audio.changeChannelsExternally(Harness.airpods, left: 20, right: 20)
            h.scheduler.advance(by: 0.5)
        }

        #expect(h.log.contains("re-centering (5/5)"))
        #expect(h.log.contains("after 5 corrections, giving up for this connection"))
        #expect(h.guardian.status?.guarded == false)
    }

    @Test func manualVolumeChangeAfterConnectSticks() {
        let h = connected()
        h.airpods.volume = 60
        h.scheduler.advance(by: 40)
        #expect(h.airpods.volume == 60)
    }
}
