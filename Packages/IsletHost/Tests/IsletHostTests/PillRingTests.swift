import IsletCore
import SwiftUI
import Testing
@testable import IsletHost

@MainActor
struct PillRingTests {
    private let tint = Color.Resolved(red: 1, green: 1, blue: 1)
    private let circumference = 15.5 * CGFloat.pi

    private func arcs(_ values: [Double]) -> [(start: Double, end: Double, tint: Color.Resolved)] {
        PillRingView.arcs(for: PillStatus.Ring(segments: values.map { .init(value: $0, tint: tint) }), circumference: circumference)
    }

    @Test func segmentsAreAsLongAsTheirShare() {
        #expect(arcs([]).isEmpty)
        #expect(arcs([0, 0]).isEmpty)
        #expect(arcs([0, 3]).map { $0.end - $0.start } == [1])
        let lengths = arcs([1, 1, 2]).map { $0.end - $0.start }
        #expect(abs(lengths[0] - lengths[1]) < 0.001)
        #expect(abs(lengths[2] - 2 * lengths[0]) < 0.001)
    }

    @Test(arguments: [[1, 500], [1, 3, 500, 1], Array(repeating: 1, count: 40)] as [[Double]])
    func noSegmentDisappears(values: [Double]) {
        let arcs = arcs(values)
        #expect(arcs.count == values.count)
        #expect(arcs.allSatisfy { $0.end > $0.start })
        #expect(zip(arcs, arcs.dropFirst()).allSatisfy { $0.end < $1.start })
        #expect(arcs.first!.start > 0 && arcs.last!.end < 1)
    }
}
