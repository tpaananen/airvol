import Testing
@testable import AirvolCore

@Suite struct RulesTests {
    let config = Config()

    @Test(arguments: [(1, 0.2), (2, 0.4), (3, 0.8), (4, 1.5), (10, 1.5)])
    func retryDelayDoublesUpToCap(attempt: Int, expected: Double) {
        #expect(Rules.retryDelay(attempt: attempt, config: config) == expected)
    }

    @Test func minimumGuardDurationIsEnforcementPlusLastSettleCheck() {
        // 0.2 + 0.4 + 0.8 + 6 × 1.5 = 10.4 s of retries, then the 8 s settle check
        #expect(abs(Rules.minimumGuardDuration(config: config) - 18.4) < 1e-9)
    }

    @Test(arguments: [("AirPods Pro", true), ("Tommi's AIRPODS Max", true), ("MacBook Pro Speakers", false)])
    func targetMatchIsCaseInsensitiveContains(name: String, expected: Bool) {
        #expect(Rules.isTarget(name: name, match: "AirPods") == expected)
    }

    @Test(arguments: [(0.5, true), (0.509, true), (0.491, true), (0.52, false), (0.0, false)])
    func centeredWithinTolerance(balance: Double, expected: Bool) {
        #expect(Rules.isCentered(balance, config: config) == expected)
    }

    // MARK: balance during enforcement

    @Test func centeredBalanceIsOk() {
        #expect(Rules.balanceDecision(reading: 0.5, seenBefore: false, isFinal: false, config: config) == .ok)
    }

    @Test func offCenterBalanceIsRecentered() {
        #expect(Rules.balanceDecision(reading: 0.3, seenBefore: false, isFinal: false, config: config) == .recenter(from: 0.3))
    }

    @Test func missingBalanceWaitsUntilFinalAttempt() {
        #expect(Rules.balanceDecision(reading: nil, seenBefore: false, isFinal: false, config: config) == .notReady)
        #expect(Rules.balanceDecision(reading: nil, seenBefore: false, isFinal: true, config: config) == .unsupported)
    }

    @Test func missingBalanceAfterSeenIsNeverUnsupported() {
        #expect(Rules.balanceDecision(reading: nil, seenBefore: true, isFinal: true, config: config) == .notReady)
    }

    // MARK: volume

    @Test(arguments: [(50.0, VolumeAction.cap(to: 20)), (20.5, .keep), (12, .keep), (20.6, .cap(to: 20))])
    func volumeAboveTargetIsCapped(current: Double, expected: VolumeAction) {
        #expect(Rules.volumeAction(current: current, target: 20) == expected)
    }

    @Test func missingVolumeIsNotReady() {
        #expect(Rules.volumeAction(current: nil, target: 20) == .notReady)
    }

    // MARK: pass outcome

    @Test func firstGoodPassRetries() {
        let outcome = Rules.passOutcome(volume: 20, balance: .ok, previousStable: 0, attempt: 1, config: config)
        #expect(outcome == PassOutcome(stable: 1, step: .retry(after: 0.2)))
    }

    @Test func secondGoodPassSucceeds() {
        let outcome = Rules.passOutcome(volume: 20, balance: .ok, previousStable: 1, attempt: 2, config: config)
        #expect(outcome == PassOutcome(stable: 2, step: .success(lockedVolume: 20)))
    }

    @Test func badPassResetsStableCount() {
        let outcome = Rules.passOutcome(volume: 50, balance: .ok, previousStable: 1, attempt: 3, config: config)
        #expect(outcome == PassOutcome(stable: 0, step: .retry(after: 0.8)))
    }

    @Test func pendingBalanceIsABadPass() {
        let outcome = Rules.passOutcome(volume: 20, balance: .pending, previousStable: 1, attempt: 2, config: config)
        #expect(outcome.stable == 0)
    }

    @Test func unsupportedBalanceCountsAsGood() {
        let outcome = Rules.passOutcome(volume: 20, balance: .unsupported, previousStable: 1, attempt: 2, config: config)
        #expect(outcome.step == .success(lockedVolume: 20))
    }

    @Test func singleGoodFinalPassSucceeds() {
        let outcome = Rules.passOutcome(volume: 20, balance: .ok, previousStable: 0, attempt: 10, config: config)
        #expect(outcome.step == .success(lockedVolume: 20))
    }

    @Test func badFinalPassGivesUp() {
        let outcome = Rules.passOutcome(volume: 50, balance: .ok, previousStable: 0, attempt: 10, config: config)
        #expect(outcome.step == .giveUp)
    }

    @Test func lockedVolumeNeverDisplaysAboveTarget() {
        // 20.5 passes the check but would round up to 21
        let outcome = Rules.passOutcome(volume: 20.5, balance: .ok, previousStable: 1, attempt: 2, config: config)
        #expect(outcome.step == .success(lockedVolume: 20))
    }

    // MARK: drift

    @Test func centeredOrMissingBalanceNeedsNoCorrection() {
        #expect(Rules.driftAction(reading: 0.5, corrections: 0, config: config) == .none)
        #expect(Rules.driftAction(reading: nil, corrections: 0, config: config) == .none)
    }

    @Test func driftIsRecenteredUntilLimit() {
        #expect(Rules.driftAction(reading: 0.3, corrections: 4, config: config) == .recenter(from: 0.3))
        #expect(Rules.driftAction(reading: 0.3, corrections: 5, config: config) == .giveUp(at: 0.3))
    }

    // MARK: device changes

    @Test func sameDeviceAfterWakeIsIgnored() {
        #expect(Rules.deviceChange(newUID: "a", lastUID: "a", event: .wake, isTarget: true) == .ignore)
        #expect(Rules.deviceChange(newUID: "a", lastUID: "a", event: .startup, isTarget: true) == .ignore)
    }

    @Test func sameDeviceReannouncedRestarts() {
        #expect(Rules.deviceChange(newUID: "a", lastUID: "a", event: .defaultOutput, isTarget: true)
                == .restart(reannounced: true))
    }

    @Test func newTargetDeviceStarts() {
        #expect(Rules.deviceChange(newUID: "b", lastUID: "a", event: .defaultOutput, isTarget: true)
                == .restart(reannounced: false))
    }

    @Test func newOtherDeviceOnlyEndsConnection() {
        #expect(Rules.deviceChange(newUID: "b", lastUID: "a", event: .defaultOutput, isTarget: false)
                == .end(reannounced: false))
        #expect(Rules.deviceChange(newUID: nil, lastUID: "a", event: .defaultOutput, isTarget: true)
                == .end(reannounced: false))
    }

    // MARK: texts

    @Test func alertTexts() {
        #expect(Rules.successAlert(name: "AirPods", lockedVolume: 20, balance: .ok)
                == "AirPods connected, volume set to 20")
        #expect(Rules.successAlert(name: "AirPods", lockedVolume: 20, balance: .unsupported)
                == "AirPods connected, volume set to 20, balance not adjustable")
        #expect(Rules.failureAlert(name: "AirPods", target: 20, volume: 50, balance: .pending)
                == "AirPods connected, volume targeting to 20 did not succeed. Current volume 50, balance could not be centered")
    }

    @Test(arguments: [(30.0, "30"), (2.5, "2.5")])
    func numbersPrintWithoutTrailingZeros(value: Double, expected: String) {
        #expect(Rules.number(value) == expected)
    }
}
