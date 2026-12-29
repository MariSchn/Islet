import CoreGraphics
import Foundation

typealias AwayUpdates = @Sendable () -> AsyncStream<Bool>

enum UserPresence {
    /// Whether nobody has used the Mac for five minutes, once now and again whenever it changes.
    static func awayUpdates() -> AsyncStream<Bool> {
        awayUpdates(after: 300, checkingEvery: 5) {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        }
    }

    static func awayUpdates(after limit: TimeInterval, checkingEvery interval: TimeInterval, idleTime: @escaping @Sendable () -> TimeInterval) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let task = Task {
                var last: Bool?
                while !Task.isCancelled {
                    let idle = idleTime()
                    let isAway = idle >= limit
                    if isAway != last {
                        continuation.yield(isAway)
                        last = isAway
                    }
                    try? await Task.sleep(for: .seconds(isAway ? interval : limit - idle))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
