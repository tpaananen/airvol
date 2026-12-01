import Testing
@testable import AirvolCore

@Suite struct RulesTests {
    let config = Config()

    @Test(arguments: [(1, 0.2), (2, 0.4), (3, 0.8), (4, 1.5), (10, 1.5)])
    func retryDelayDoublesUpToCap(attempt: Int, expected: Double) {
        #expect(Rules.retryDelay(attempt: attempt, config: config) == expected)
    }

    @Test func minimumGuardDurationCoversEnforcementLastSettleCheckAndMargin() {
        // 0.2 + 0.4 + 0.8 + 6 × 1.5 = 10.4 s of retries, the 8 s settle check, 0.3 s debounce, 1 s margin
        #expect(abs(Rules.minimumGuardDuration(config: config) - 19.7) < 1e-9)
    }

    @Test(arguments: [(1, false), (9, false), (10, true), (11, true)])
    func finalAttempt(attempt: Int, expected: Bool) {
        #expect(Rules.isFinalAttempt(attempt, config: config) == expected)
    }

    @Test(arguments: [(1, RetryStep.retry(after: 0.2)), (9, .retry(after: 1.5)), (10, .giveUp)])
    func badReadRetriesUntilFinalAttempt(attempt: Int, expected: RetryStep) {
        #expect(Rules.badReadOutcome(attempt: attempt, config: config) == expected)
    }

    @Test func settleChecksFollowConfiguredOffsets() {
        #expect(Rules.nextSettleCheck(index: 0, config: config) == SettleStep(index: 1, delay: 2))
        #expect(Rules.nextSettleCheck(index: 1, config: config) == SettleStep(index: 2, delay: 5))
        #expect(Rules.nextSettleCheck(index: 2, config: config) == nil)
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

    // MARK: ear matching

    static let even = ChannelVolumes(left: 50, right: 50)

    @Test(arguments: [
        (even, ChannelVolumes(left: 30, right: 50), EarMatch.match(level: 30, follow: .left)),
        (even, ChannelVolumes(left: 50, right: 20), .match(level: 20, follow: .right)),
        (even, ChannelVolumes(left: 70, right: 50), .match(level: 70, follow: .left)),
        (even, ChannelVolumes(left: 50, right: 80), .match(level: 80, follow: .right)),
        (even, ChannelVolumes(left: 40, right: 20), .match(level: 20, follow: .quieter)),
        (even, ChannelVolumes(left: 50.3, right: 20), .match(level: 20, follow: .right)),
        (even, ChannelVolumes(left: 50, right: 50.2), .match(level: 50, follow: .quieter)),
    ])
    func earMatchFollowsTheChangedEar(previous: ChannelVolumes, current: ChannelVolumes, expected: EarMatch) {
        #expect(Rules.earMatch(previous: previous, current: current) == expected)
    }

    @Test func earMatchWithoutBaselineUsesQuieterEar() {
        let current = ChannelVolumes(left: 40, right: 25)
        #expect(Rules.earMatch(previous: nil, current: current) == .match(level: 25, follow: .quieter))
    }

    static let lowered = ChannelVolumes(left: 10, right: 20)

    @Test(arguments: [
        (nil, 0, 0),
        (lowered, 0, 1),
        (ChannelVolumes(left: 10.2, right: 20), 1, 2),
        (ChannelVolumes(left: 5, right: 20), 1, 0),
    ])
    func repeatedMatchesCountReadingsThatDidNotChange(lastAttempt: ChannelVolumes?, previousRepeats: Int,
                                                       expected: Int) {
        #expect(Rules.matchRepeats(lastAttempt: lastAttempt, current: Self.lowered, previousRepeats: previousRepeats)
            == expected)
    }

    @Test(arguments: [(0, EarMatch.match(level: 10, follow: .left)), (1, .match(level: 10, follow: .left)),
                      (2, .recenter)])
    func earMatchRecentersAfterIneffectiveMatches(repeats: Int, expected: EarMatch) {
        let previous = ChannelVolumes(left: 20, right: 20)
        #expect(Rules.earMatch(previous: previous, current: Self.lowered, repeats: repeats) == expected)
    }

    @Test func earMatchWithoutChannelReadingRecenters() {
        #expect(Rules.earMatch(previous: Self.even, current: nil) == .recenter)
    }

    // MARK: device changes

    static let airpods = DeviceRead(present: true, name: "AirPods Pro", uid: "a")
    static let speakers = DeviceRead(present: true, name: "Speakers", uid: "b")
    static let noDevice = DeviceRead(present: false, name: nil, uid: nil)

    func change(_ read: DeviceRead, last: String?, _ event: Event = .defaultOutput, attempt: Int = 1) -> ChangeAction {
        Rules.deviceChange(read: read, lastUID: last, event: event, rereadAttempt: attempt, config: config)
    }

    @Test func sameDeviceAfterWakeIsIgnored() {
        #expect(change(Self.airpods, last: "a", .wake) == .ignore)
        #expect(change(Self.airpods, last: "a", .startup) == .ignore)
    }

    @Test func sameDeviceReannouncedRestarts() {
        #expect(change(Self.airpods, last: "a") == .restart(reannounced: true))
    }

    @Test func newTargetDeviceStarts() {
        #expect(change(Self.airpods, last: "b") == .restart(reannounced: false))
    }

    @Test func newOtherDeviceOnlyEndsConnection() {
        #expect(change(Self.speakers, last: "a") == .end(reannounced: false))
        #expect(change(Self.noDevice, last: "a") == .end(reannounced: false))
    }

    @Test func missingDeviceTwiceIsNeverReannounced() {
        #expect(change(Self.noDevice, last: nil) == .end(reannounced: false))
        #expect(change(Self.noDevice, last: nil, .wake) == .ignore)
    }

    @Test(arguments: [
        (DeviceRead(present: true, name: nil, uid: "a"), 1, ChangeAction.reread(after: 0.2)),
        (DeviceRead(present: true, name: "AirPods Pro", uid: nil), 3, .reread(after: 0.8)),
        (DeviceRead(present: true, name: nil, uid: nil), 9, .reread(after: 1.5)),
        (DeviceRead(present: true, name: nil, uid: "a"), 10, .end(reannounced: false)),
        (DeviceRead(present: true, name: "AirPods Pro", uid: nil), 10, .end(reannounced: false)),
    ])
    func uncleanReadIsRetriedUntilFinalAttempt(read: DeviceRead, attempt: Int, expected: ChangeAction) {
        #expect(change(read, last: "b", attempt: attempt) == expected)
    }

    @Test(arguments: [
        (Self.noDevice, SettleAction.skip),
        (DeviceRead(present: true, name: nil, uid: "a"), .skip),
        (DeviceRead(present: true, name: "AirPods Pro", uid: nil), .skip),
        (DeviceRead(present: true, name: "AirPods Max", uid: "c"), .stop),
        (Self.speakers, .stop),
        (Self.airpods, .check),
    ])
    func settleActionDependsOnDefaultDevice(read: DeviceRead, expected: SettleAction) {
        #expect(Rules.settleAction(read: read, connectionUID: "a") == expected)
    }

    @Test(arguments: [
        (Event?.none, Event.wake, Event.wake),
        (.defaultOutput, .wake, .defaultOutput),
        (.wake, .defaultOutput, .defaultOutput),
        (.wake, .startup, .startup),
    ])
    func pendingDefaultOutputIsNotLost(pending: Event?, new: Event, expected: Event) {
        #expect(Rules.mergedEvent(pending: pending, new: new) == expected)
    }

    // MARK: texts

    @Test func unreadableAlertDoesNotMentionBalance() {
        #expect(Rules.unreadableAlert(name: "AirPods", target: 20)
                == "AirPods connected, volume targeting to 20 did not succeed. Device could not be read")
    }

    // The nil-volume row stays: enforcement can give up with a readable device whose volume never answered.
    @Test(arguments: [
        (Double?(50), BalanceState.ok, "AirPods connected, volume targeting to 20 did not succeed. Current volume 50"),
        (50.0, .pending,
         "AirPods connected, volume targeting to 20 did not succeed. Current volume 50, balance could not be centered"),
        (nil, .pending,
         "AirPods connected, volume targeting to 20 did not succeed. Current volume n/a, balance could not be centered"),
        (20.0, .pending, "AirPods connected, volume set to 20, balance could not be centered"),
    ])
    func failureAlertNamesWhatFailed(volume: Double?, balance: BalanceState, expected: String) {
        #expect(Rules.failureAlert(name: "AirPods", target: 20, volume: volume, balance: balance) == expected)
    }

    @Test(arguments: [(30.0, "30"), (2.5, "2.5")])
    func numbersPrintWithoutTrailingZeros(value: Double, expected: String) {
        #expect(Rules.number(value) == expected)
    }
}
