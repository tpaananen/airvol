import AirvolCore
import Foundation

let usage = """
    Usage: airvol [--status | --help]

    Caps the volume and centers the balance when AirPods become the default output.
    Without options, runs until stopped (normally started by launchd).

      --status   print the current default output device and exit
      --help     show this help

    Settings: defaults write com.airvol <key> <value>   (see README)
    Logs:     /usr/bin/log stream --style compact --predicate 'subsystem == "com.airvol"'
    """

/// Reads overrides from the com.airvol defaults domain only (not the global domain).
func loadConfig() -> Config {
    Config(overrides: UserDefaults.standard.persistentDomain(forName: "com.airvol") ?? [:])
}

func printStatus(audio: CoreAudioSystem, config: Config) {
    guard let device = audio.defaultOutputDevice() else {
        print("No default output device")
        return
    }
    let name = audio.name(device) ?? "n/a"
    print("Device:  \(name) (id \(device))")
    print("UID:     \(audio.uid(device) ?? "n/a")")
    print("Volume:  \(audio.volume(device).map { String(format: "%.1f", $0) } ?? "n/a")")
    print("Balance: \(audio.balance(device).map { String(format: "%.3f", $0) } ?? "n/a")")
    print("Target:  \(Rules.isTarget(name: name, match: config.deviceName) ? "yes" : "no") "
        + "(matches \"\(config.deviceName)\", cap \(config.targetVolume))")
}

/// Stops cleanly on SIGTERM (launchctl bootout) and SIGINT (Ctrl-C).
func exitOnSignals() -> [DispatchSourceSignal] {
    [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN) // let the dispatch source receive it instead
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { exit(0) }
        source.resume()
        return source
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let config = loadConfig()
let queue = DispatchQueue(label: "com.airvol")
let audio = CoreAudioSystem(queue: queue)

switch arguments.first {
case nil:
    break
case "--status":
    printStatus(audio: audio, config: config)
    exit(0)
case "--help", "-h":
    print(usage)
    exit(0)
default:
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(64) // EX_USAGE
}

let problems = config.problems()
guard problems.isEmpty else {
    FileHandle.standardError.write(Data(("Invalid settings:\n  " + problems.joined(separator: "\n  ") + "\n").utf8))
    exit(78) // EX_CONFIG
}

let log = UnifiedLog(echo: isatty(STDOUT_FILENO) != 0)
let volumeGuard = VolumeGuard(config: config, audio: audio, scheduler: DispatchScheduler(queue: queue),
                              log: log, notifier: ScriptNotifier(queue: queue))

// Kept in globals so they live as long as the process.
let defaultOutputListener = audio.observeDefaultOutput { volumeGuard.defaultOutputChanged(.defaultOutput) }
let wakeObserver = WakeObserver(queue: queue) { volumeGuard.defaultOutputChanged(.wake) }
let signalSources = exitOnSignals()

log.log("Started, target volume \(config.targetVolume), device match \"\(config.deviceName)\"")
// handle a target device that is already connected at startup
queue.async { volumeGuard.defaultOutputChanged(.startup) }

RunLoop.main.run()
