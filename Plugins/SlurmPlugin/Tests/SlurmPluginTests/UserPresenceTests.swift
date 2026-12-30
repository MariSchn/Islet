import Foundation
import Synchronization
import Testing
@testable import SlurmPlugin

struct UserPresenceTests {
    @Test func reportsWhenTheUserLeavesAndComesBack() async {
        let idle = Mutex(0.0)
        let updates = UserPresence.awayUpdates(after: 0.05, checkingEvery: 0.001) { idle.withLock { $0 } }
        var states: [Bool] = []
        for await isAway in updates {
            states.append(isAway)
            if states.count == 3 { break }
            idle.withLock { $0 = isAway ? 0 : 1 }
        }
        #expect(states == [false, true, false])
    }
}
