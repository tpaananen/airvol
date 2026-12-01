import Foundation

/// Alert and log texts. Users' log filters depend on them; keep them byte-identical.
enum Messages {
    /// Names only what failed: the volume, the balance, or both.
    static func failureAlert(name: String, target: Int, volume: Double?, balance: BalanceState) -> String {
        let balanceText = balance == .pending ? ", balance could not be centered" : ""
        if let volume, Rules.isVolumeOk(volume, target: target) {
            return "\(name) connected, volume set to \(min(Rules.roundToInt(volume), target))" + balanceText
        }
        return "\(name) connected, volume targeting to \(target) did not succeed. Current volume \(shownVolume(volume))"
            + balanceText
    }

    /// For enforcement that never read the device; volume and balance are unknown.
    static func unreadableAlert(name: String, target: Int) -> String {
        "\(name) connected, volume targeting to \(target) did not succeed. Device could not be read"
    }

    static func shownVolume(_ volume: Double?) -> String {
        volume.map { String(Rules.roundToInt($0)) } ?? "n/a"
    }

    /// Formats a number without trailing zeros: 30 → "30", 2.5 → "2.5".
    static func number(_ value: Double) -> String {
        String(format: "%g", value)
    }
}
