import SwiftUI
import Testing
@testable import IsletHost

struct SecondaryPillMetricsTests {
    let metrics = SecondaryPillMetrics(height: 38, diameter: 30, gap: 6, bottomRadius: 12, edge: .trailing)

    @Test func clickAreaCoversTheStackAtRestAndTheWholeRowWhenFannedOut() {
        #expect(metrics.hitWidth(count: 0, isFannedOut: false) == 0)
        #expect(metrics.hitWidth(count: 1, isFannedOut: false) == 39)
        #expect(metrics.hitWidth(count: 3, isFannedOut: false) < metrics.hitWidth(count: 3, isFannedOut: true))
        #expect(metrics.hitWidth(count: 3, isFannedOut: true) == 114)
    }

    @Test func clicksOnTheFannedOutRowPickTheNearestCircle() {
        #expect(metrics.slot(at: 0, count: 3) == 0)
        #expect(metrics.slot(at: 38, count: 3) == 0)
        #expect(metrics.slot(at: 40, count: 3) == 1)
        #expect(metrics.slot(at: 113, count: 3) == 2)
        #expect(metrics.slot(at: 113, count: 2) == 1)
    }
}
