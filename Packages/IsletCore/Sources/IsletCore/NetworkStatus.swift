import Foundation
import Network

public typealias NetworkUpdates = @Sendable () -> AsyncStream<Bool>

public enum NetworkStatus {
    /// Whether the Mac is online, once now and again whenever its network changes.
    public static func updates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "islet.network"))
        }
    }
}
