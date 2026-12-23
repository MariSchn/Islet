public struct TimedOut: Error, CustomStringConvertible {
    public let description: String
}

/// Throws when the condition isn't met within five seconds.
@MainActor
public func waitUntil(file: StaticString = #fileID, line: UInt = #line, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        guard ContinuousClock.now < deadline else { throw TimedOut(description: "Timed out at \(file):\(line)") }
        try await Task.sleep(for: .milliseconds(1))
    }
}
