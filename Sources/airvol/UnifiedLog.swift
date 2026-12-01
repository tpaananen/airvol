import AirvolCore
import os

/// Writes to the macOS unified log (subsystem com.airvol). Also prints when run in a terminal.
final class UnifiedLog: LogSink {
    private let logger = Logger(subsystem: "com.airvol", category: "guard")
    private let echo: Bool

    init(echo: Bool) {
        self.echo = echo
    }

    func log(_ message: String) {
        // .public: device names are not secret here, and private values would show as <private>
        logger.notice("\(message, privacy: .public)")
        if echo { print(message) }
    }
}
