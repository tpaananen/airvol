import Testing

@testable import AirvolCore

@Suite struct ConfigTests {
    @Test func defaultsMatchDocumentedValues() {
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
        let c = Config(overrides: [
            "targetVolume": 15, "maxAttempts": 4, "retryDelay": 0.1, "maxRetryDelay": 2.5,
            "deviceName": "Beats", "targetBalance": 0.4, "balanceTolerance": 0.02, "stablePasses": 3,
            "settleChecks": [2, 4], "watchDebounce": 0.5, "guardDuration": 40.5, "maxCorrections": 7,
        ])
        #expect(c.targetVolume == 15)
        #expect(c.maxAttempts == 4)
        #expect(c.retryDelay == 0.1)
        #expect(c.maxRetryDelay == 2.5)
        #expect(c.deviceName == "Beats")
        #expect(c.targetBalance == 0.4)
        #expect(c.balanceTolerance == 0.02)
        #expect(c.stablePasses == 3)
        #expect(c.settleChecks == [2, 4])
        #expect(c.watchDebounce == 0.5)
        #expect(c.guardDuration == 40.5)
        #expect(c.maxCorrections == 7)
        #expect(c.wrongTypes.isEmpty)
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
        #expect(
            c.problems().contains(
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

    @Test(arguments: [
        ("maxAttempts", 0.0, "maxAttempts must be at least 1"),
        ("retryDelay", 0.0, "retryDelay and maxRetryDelay must be positive"),
        ("maxRetryDelay", -1.0, "retryDelay and maxRetryDelay must be positive"),
        ("targetBalance", -0.1, "targetBalance must be 0.0–1.0"),
        ("targetBalance", 1.1, "targetBalance must be 0.0–1.0"),
        ("stablePasses", 0.0, "stablePasses must be at least 1"),
    ])
    func invalidValueReportsItsProblem(key: String, value: Double, problem: String) {
        let c = Config(overrides: [key: value])
        #expect(c.problems().contains(problem))
    }

    @Test func emptyDeviceNameIsRejected() {
        let c = Config(overrides: ["deviceName": ""])
        #expect(c.problems().contains("deviceName must not be empty"))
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

    @Test(arguments: [(51, 50), (80, 50), (100, 50)])
    func volumeAboveCapIsCappedWithNotice(volume: Int, expected: Int) {
        let c = Config(overrides: ["targetVolume": volume])
        #expect(c.targetVolume == expected)
        #expect(c.notices == ["targetVolume \(volume) is above 50, using 50"])
        #expect(c.problems().isEmpty)
    }

    @Test(arguments: [0, 20, 50])
    func volumeAtOrBelowCapIsKept(volume: Int) {
        let c = Config(overrides: ["targetVolume": volume])
        #expect(c.targetVolume == volume)
        #expect(c.notices.isEmpty)
    }

    @Test func volumeAbove100IsStillRejected() {
        let c = Config(overrides: ["targetVolume": 101])
        #expect(c.problems().contains { $0.hasPrefix("targetVolume") })
    }

    @Test func unsortedSettleChecksAreRejected() {
        var c = Config()
        c.settleChecks = [3, 1]
        #expect(c.problems().contains { $0.hasPrefix("settleChecks") })
    }
}
