import Foundation

/// Tunable settings, read from the com.airvol defaults domain.
public struct Config: Equatable, Sendable {
    /// Volume cap applied at connect (0–100).
    public var targetVolume = 20
    /// Enforcement passes before giving up.
    var maxAttempts = 10
    /// First retry delay in seconds; doubles on each attempt up to `maxRetryDelay`.
    var retryDelay: TimeInterval = 0.2
    var maxRetryDelay: TimeInterval = 1.5
    /// Case-insensitive substring of the device name to act on.
    public var deviceName = "airpods"
    /// 0.0 = left, 0.5 = center, 1.0 = right.
    var targetBalance = 0.5
    var balanceTolerance = 0.01
    /// Consecutive good passes required before declaring success.
    var stablePasses = 2
    /// Seconds after success to re-check balance (macOS may restore a stored value).
    var settleChecks: [TimeInterval] = [1, 3, 8]
    /// Seconds to let device events settle before re-centering.
    var watchDebounce: TimeInterval = 0.3
    /// Seconds after connect during which balance drift is corrected.
    var guardDuration: TimeInterval = 30
    /// Drift corrections per connection; stops an endless fight with macOS.
    var maxCorrections = 5

    init() {}

    /// Keys that were set with a type that cannot be used, e.g. a string for `targetVolume`.
    /// Their defaults stay in effect and `problems()` reports them.
    var wrongTypes: [String] = []

    /// Applies overrides read from `defaults` (domain com.airvol). Unknown keys are ignored;
    /// known keys with the wrong type keep their default and are listed in `wrongTypes`.
    public init(overrides: [String: Any]) {
        self.init()
        var reader = OverrideReader(values: overrides)
        targetVolume = reader.read("targetVolume", Config.int) ?? targetVolume
        maxAttempts = reader.read("maxAttempts", Config.int) ?? maxAttempts
        retryDelay = reader.read("retryDelay", Config.double) ?? retryDelay
        maxRetryDelay = reader.read("maxRetryDelay", Config.double) ?? maxRetryDelay
        deviceName = reader.read("deviceName", Config.string) ?? deviceName
        targetBalance = reader.read("targetBalance", Config.double) ?? targetBalance
        balanceTolerance = reader.read("balanceTolerance", Config.double) ?? balanceTolerance
        stablePasses = reader.read("stablePasses", Config.int) ?? stablePasses
        settleChecks = reader.read("settleChecks", Config.doubles) ?? settleChecks
        watchDebounce = reader.read("watchDebounce", Config.double) ?? watchDebounce
        guardDuration = reader.read("guardDuration", Config.double) ?? guardDuration
        maxCorrections = reader.read("maxCorrections", Config.int) ?? maxCorrections
        wrongTypes = reader.wrongTypes
    }

    /// Returns a description of each invalid setting; empty when the config is usable.
    public func problems() -> [String] {
        var found = wrongTypes.map {
            "\($0) has the wrong type; use defaults write with -int, -float, -string or -array"
        }
        if !(0...100).contains(targetVolume) { found.append("targetVolume must be 0–100") }
        if maxAttempts < 1 { found.append("maxAttempts must be at least 1") }
        if retryDelay <= 0 || maxRetryDelay <= 0 { found.append("retryDelay and maxRetryDelay must be positive") }
        if deviceName.isEmpty { found.append("deviceName must not be empty") }
        if !(0...1).contains(targetBalance) { found.append("targetBalance must be 0.0–1.0") }
        if !(balanceTolerance >= 0 && balanceTolerance < 0.5) { found.append("balanceTolerance must be 0.0–0.5") }
        if stablePasses < 1 { found.append("stablePasses must be at least 1") }
        if watchDebounce < 0 { found.append("watchDebounce must not be negative") }
        if maxCorrections < 0 { found.append("maxCorrections must not be negative") }
        if settleChecks.isEmpty || settleChecks != settleChecks.sorted() || settleChecks[0] <= 0 {
            found.append("settleChecks must be positive and ascending")
        } else if guardDuration < Rules.minimumGuardDuration(config: self) {
            // settle checks only run inside the guard window, so the window must outlast them
            found.append(
                String(
                    format: "guardDuration (%@ s) must be at least %.1f s (enforcement + last settle check + margin)",
                    Messages.number(guardDuration), Rules.minimumGuardDuration(config: self)))
        }
        return found
    }

    // `defaults` stores numbers as NSNumber, so convert through it.
    private static func int(_ value: Any) -> Int? {
        (value as? NSNumber)?.intValue
    }

    private static func double(_ value: Any) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func string(_ value: Any) -> String? {
        value as? String
    }

    /// All elements must be numbers; one wrong element rejects the whole list.
    private static func doubles(_ value: Any) -> [Double]? {
        guard let list = value as? [Any] else { return nil }
        let numbers = list.compactMap(double)
        return numbers.count == list.count ? numbers : nil
    }
}

/// Reads override values and records the keys whose values have the wrong type.
private struct OverrideReader {
    let values: [String: Any]
    var wrongTypes: [String] = []

    /// Returns nil when the key is missing or its value cannot be converted.
    mutating func read<T>(_ key: String, _ convert: (Any) -> T?) -> T? {
        guard let raw = values[key] else { return nil }
        if let value = convert(raw) { return value }
        wrongTypes.append(key)
        return nil
    }
}
