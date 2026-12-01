import AirvolCore
import Foundation

let config = loadConfig()
let queue = DispatchQueue(label: "com.airvol")
let audio = CoreAudioSystem(queue: queue)

switch Command.parse(Array(CommandLine.arguments.dropFirst())) {
case .run:
    break
case .status:
    printStatus(audio: audio, config: config)
    exit(0)
case .help:
    print(usage)
    exit(0)
case .invalid(let message):
    FileHandle.standardError.write(Data("airvol: \(message)\n\n\(usage)\n".utf8))
    exit(64)  // EX_USAGE
}

let logSink = UnifiedLog(echo: isatty(STDOUT_FILENO) != 0)
let signalSources = exitOnSignals()
let agent = Agent.start(config: config, audio: audio, queue: queue, logSink: logSink)

RunLoop.main.run()
