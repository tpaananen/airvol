import AirvolCore
import Foundation

/// Reads overrides from the com.airvol defaults domain only (not the global domain).
func loadConfig() -> Config {
    Config(overrides: UserDefaults.standard.persistentDomain(forName: "com.airvol") ?? [:])
}

/// Composition root: wires `VolumeGuard` to the CoreAudio, dispatch, log and notification
/// adapters, and holds the objects that must live as long as the process.
final class Agent {
    private let volumeGuard: VolumeGuard
    private let defaultOutputListener: Cancellable
    private let wakeObserver: WakeObserver

    private init(volumeGuard: VolumeGuard, defaultOutputListener: Cancellable, wakeObserver: WakeObserver) {
        self.volumeGuard = volumeGuard
        self.defaultOutputListener = defaultOutputListener
        self.wakeObserver = wakeObserver
    }

    /// Starts guarding, or logs the invalid settings and returns nil. With invalid settings the
    /// process idles instead of exiting: with KeepAlive, an exit would make launchd restart it in a loop.
    static func start(config: Config, audio: CoreAudioSystem, queue: DispatchQueue, logSink: LogSink) -> Agent? {
        let problems = config.problems()
        guard problems.isEmpty else {
            for problem in problems { logSink.log("Invalid settings: \(problem)") }
            logSink.log(
                "Not started. Fix the settings, then restart: launchctl kickstart -k gui/$(id -u)/com.airvol.agent")
            return nil
        }

        for notice in config.notices { logSink.log("Settings: \(notice)") }
        let volumeGuard = VolumeGuard(
            config: config, audio: audio, scheduler: DispatchScheduler(queue: queue),
            log: logSink, notifier: ScriptNotifier(queue: queue, log: logSink))
        let agent = Agent(
            volumeGuard: volumeGuard,
            defaultOutputListener: audio.observeDefaultOutput { volumeGuard.defaultOutputChanged(.defaultOutput) },
            wakeObserver: WakeObserver(queue: queue) { volumeGuard.defaultOutputChanged(.wake) })

        logSink.log("Started, target volume \(config.targetVolume), device match \"\(config.deviceName)\"")
        // handle a target device that is already connected at startup
        queue.async { volumeGuard.defaultOutputChanged(.startup) }
        return agent
    }
}
