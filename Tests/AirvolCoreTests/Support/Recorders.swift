@testable import AirvolCore

final class RecordingLog: LogSink {
    private(set) var lines: [String] = []
    func log(_ message: String) { lines.append(message) }
    func contains(_ text: String) -> Bool { lines.contains { $0.contains(text) } }
    func clear() { lines.removeAll() }
}

final class RecordingNotifier: Notifier {
    private(set) var messages: [String] = []
    func notify(_ message: String) { messages.append(message) }
}
