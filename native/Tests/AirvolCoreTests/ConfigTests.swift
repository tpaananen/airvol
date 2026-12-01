import Testing
@testable import AirvolCore

@Suite struct ConfigTests {
    @Test func defaultsMatchHammerspoonScript() {
        let c = Config()
        #expect(c.targetVolume == 20)
        #expect(c.maxAttempts == 10)
        #expect(c.deviceName == "airpods")
        #expect(c.settleChecks == [1, 3, 8])
        #expect(c.guardDuration == 30)
        #expect(c.maxCorrections == 5)
    }

    @Test func defaultsAreValid() {
        #expect(Config().problems().isEmpty)
    }

    @Test func overridesReplaceKnownKeys() {
        let c = Config(overrides: ["targetVolume": 15, "deviceName": "Beats", "settleChecks": [2, 4], "guardDuration": 40.5])
        #expect(c.targetVolume == 15)
        #expect(c.deviceName == "Beats")
        #expect(c.settleChecks == [2, 4])
        #expect(c.guardDuration == 40.5)
    }

    @Test func overridesIgnoreUnknownKeys() {
        #expect(Config(overrides: ["somethingElse": 1]) == Config())
    }

    @Test func wrongTypesKeepDefaultsAndAreReported() {
        let c = Config(overrides: ["targetVolume": "15", "settleChecks": [1, "x"], "deviceName": 7])
        #expect(c.targetVolume == 20)
        #expect(c.settleChecks == [1, 3, 8])
        #expect(c.deviceName == "airpods")
        #expect(Set(c.wrongTypes) == ["targetVolume", "settleChecks", "deviceName"])
        #expect(c.problems().contains(
            "targetVolume has the wrong type; use defaults write with -int, -float, -string or -array"))
    }

    @Test(arguments: [
        ("balanceTolerance", -0.01),
        ("balanceTolerance", 0.5),
        ("watchDebounce", -0.1),
        ("maxCorrections", -1),
    ])
    func invalidValueIsReported(key: String, value: Double) {
        let c = Config(overrides: [key: value])
        #expect(c.problems().contains { $0.hasPrefix(key) })
    }

    @Test func guardWindowShorterThanEnforcementIsRejected() {
        var c = Config()
        c.guardDuration = 10
        #expect(c.problems().contains { $0.hasPrefix("guardDuration") })
    }

    @Test(arguments: [-1, 101])
    func volumeOutOfRangeIsRejected(volume: Int) {
        var c = Config()
        c.targetVolume = volume
        #expect(c.problems().contains { $0.hasPrefix("targetVolume") })
    }

    @Test func unsortedSettleChecksAreRejected() {
        var c = Config()
        c.settleChecks = [3, 1]
        #expect(c.problems().contains { $0.hasPrefix("settleChecks") })
    }
}
