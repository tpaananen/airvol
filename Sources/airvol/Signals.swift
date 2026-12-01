import Foundation

/// Stops cleanly on SIGTERM (launchctl bootout) and SIGINT (Ctrl-C).
/// The returned sources must be kept alive for the handlers to stay installed.
func exitOnSignals() -> [DispatchSourceSignal] {
    [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)  // let the dispatch source receive it instead
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { exit(0) }
        source.resume()
        return source
    }
}
