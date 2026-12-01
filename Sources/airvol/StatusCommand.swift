import AirvolCore
import Foundation

/// Prints the current default output device and whether it is a target device.
func printStatus(audio: AudioSystem, config: Config) {
    guard let device = audio.defaultOutputDevice() else {
        print("No default output device")
        return
    }
    let name = audio.name(device) ?? "n/a"
    print("Device:  \(name) (id \(device))")
    print("UID:     \(audio.uid(device) ?? "n/a")")
    print("Volume:  \(audio.volume(device).map { String(format: "%.1f", $0) } ?? "n/a")")
    print("Balance: \(audio.balance(device).map { String(format: "%.3f", $0) } ?? "n/a")")
    print(
        "Ears:    \(audio.channelVolumes(device).map { String(format: "L %.1f, R %.1f", $0.left, $0.right) } ?? "n/a")")
    print(
        "Target:  \(Rules.isTarget(name: name, match: config.deviceName) ? "yes" : "no") "
            + "(matches \"\(config.deviceName)\", cap \(config.targetVolume))")
}
