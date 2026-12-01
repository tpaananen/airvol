import Testing

@testable import AirvolCore

/// Alert and log texts. Users' log filters depend on them, so they are compared byte for byte.
@Suite struct MessagesTests {
    @Test func unreadableAlertDoesNotMentionBalance() {
        #expect(
            Messages.unreadableAlert(name: "AirPods", target: 20)
                == "AirPods connected, volume targeting to 20 did not succeed. Device could not be read")
    }

    // The nil-volume row stays: enforcement can give up with a readable device whose volume never answered.
    @Test(arguments: [
        (Double?(50), BalanceState.ok, "AirPods connected, volume targeting to 20 did not succeed. Current volume 50"),
        (
            50.0, .pending,
            "AirPods connected, volume targeting to 20 did not succeed. Current volume 50, balance could not be centered"
        ),
        (
            nil, .pending,
            "AirPods connected, volume targeting to 20 did not succeed. Current volume n/a, balance could not be centered"
        ),
        (20.0, .pending, "AirPods connected, volume set to 20, balance could not be centered"),
    ])
    func failureAlertNamesWhatFailed(volume: Double?, balance: BalanceState, expected: String) {
        #expect(Messages.failureAlert(name: "AirPods", target: 20, volume: volume, balance: balance) == expected)
    }

    @Test(arguments: [(30.0, "30"), (2.5, "2.5")])
    func numbersPrintWithoutTrailingZeros(value: Double, expected: String) {
        #expect(Messages.number(value) == expected)
    }

    @Test(arguments: [(Double?(20.4), "20"), (20.5, "21"), (nil, "n/a")])
    func shownVolumeRoundsOrSaysNotAvailable(volume: Double?, expected: String) {
        #expect(Messages.shownVolume(volume) == expected)
    }
}
