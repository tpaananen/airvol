import Foundation

@testable import AirvolCore

/// Virtual clock: scheduled actions run only when the test calls `advance(by:)`.
final class FakeScheduler: Scheduler {
    final class Item: Cancellable {
        let time: Double
        let order: Int
        let action: () -> Void
        var cancelled = false

        init(time: Double, order: Int, action: @escaping () -> Void) {
            self.time = time
            self.order = order
            self.action = action
        }

        func cancel() { cancelled = true }
    }

    private(set) var now = 0.0
    private var items: [Item] = []
    private var nextOrder = 0

    func after(_ seconds: TimeInterval, _ action: @escaping () -> Void) -> Cancellable {
        nextOrder += 1
        let item = Item(time: now + seconds, order: nextOrder, action: action)
        items.append(item)
        return item
    }

    /// Runs due actions in time order, including ones they schedule within the window.
    func advance(by seconds: Double) {
        let end = now + seconds
        while let item = nextDue(before: end) {
            items.removeAll { $0 === item }
            now = item.time
            item.action()
        }
        now = end
    }

    var pendingCount: Int { items.filter { !$0.cancelled }.count }

    private func nextDue(before end: Double) -> Item? {
        items.filter { !$0.cancelled && $0.time <= end }
            .min { ($0.time, $0.order) < ($1.time, $1.order) }
    }
}
