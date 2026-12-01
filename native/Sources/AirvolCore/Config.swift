import Foundation

/// Tunable settings. Defaults match the original Hammerspoon script.
public struct Config: Equatable {
    /// Volume cap applied at connect (0–100).
    public var targetVolume = 20
    /// Enforcement passes before giving up.
    public var maxAttempts = 10
    /// First retry delay in seconds; doubles on each attempt up to `maxRetryDelay`.
    public var retryDelay = 0.2
    public var maxRetryDelay = 1.5
    /// Case-insensitive substring of the device name to act on.
    public var deviceName = "airpods"
    /// 0.0 = left, 0.5 = center, 1.0 = right.
    public var targetBalance = 0.5
    public var balanceTolerance = 0.01
    /// Consecutive good passes required before declaring success.
    public var stablePasses = 2
    /// Seconds after success to re-check balance (macOS may restore a stored value).
    public var settleChecks: [Double] = [1, 3, 8]
    /// Seconds to let device events settle before re-centering.
    public var watchDebounce = 0.3
    /// Seconds after connect during which balance drift is corrected.
    public var guardDuration = 30.0
    /// Drift corrections per connection; stops an endless fight with macOS.
    public var maxCorrections = 5

    public init() {}

    /// Applies overrides read from `defaults` (domain com.airvol). Unknown keys and wrong types are ignored.
    public init(overrides: [String: Any]) {
        self.init()
        if let v = Config.int(overrides["targetVolume"]) { targetVolume = v }
        if let v = Config.int(overrides["maxAttempts"]) { maxAttempts = v }
        if let v = Config.double(overrides["retryDelay"]) { retryDelay = v }
        if let v = Config.double(overrides["maxRetryDelay"]) { maxRetryDelay = v }
        if let v = overrides["deviceName"] as? String { deviceName = v }
        if let v = Config.double(overrides["targetBalance"]) { targetBalance = v }
        if let v = Config.double(overrides["balanceTolerance"]) { balanceTolerance = v }
        if let v = Config.int(overrides["stablePasses"]) { stablePasses = v }
        if let v = Config.doubles(overrides["settleChecks"]) { settleChecks = v }
        if let v = Config.double(overrides["watchDebounce"]) { watchDebounce = v }
        if let v = Config.double(overrides["guardDuration"]) { guardDuration = v }
        if let v = Config.int(overrides["maxCorrections"]) { maxCorrections = v }
    }

    /// Returns a description of each invalid setting; empty when the config is usable.
    public func problems() -> [String] {
        var found: [String] = []
        if !(0...100).contains(targetVolume) { found.append("targetVolume must be 0–100") }
        if maxAttempts < 1 { found.append("maxAttempts must be at least 1") }
        if retryDelay <= 0 || maxRetryDelay <= 0 { found.append("retryDelay and maxRetryDelay must be positive") }
        if deviceName.isEmpty { found.append("deviceName must not be empty") }
        if !(0...1).contains(targetBalance) { found.append("targetBalance must be 0.0–1.0") }
        if stablePasses < 1 { found.append("stablePasses must be at least 1") }
        if settleChecks.isEmpty || settleChecks != settleChecks.sorted() || settleChecks[0] <= 0 {
            found.append("settleChecks must be positive and ascending")
        } else if guardDuration < Rules.minimumGuardDuration(config: self) {
            // settle checks only run inside the guard window, so the window must outlast them
            found.append(String(format: "guardDuration (%@ s) must be at least %.1f s (enforcement + last settle check)",
                                Rules.number(guardDuration), Rules.minimumGuardDuration(config: self)))
        }
        return found
    }

    // `defaults` stores numbers as NSNumber, so convert through it.
    private static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    private static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func doubles(_ value: Any?) -> [Double]? {
        guard let list = value as? [Any] else { return nil }
        let numbers = list.compactMap(double)
        return numbers.count == list.count ? numbers : nil
    }
}
