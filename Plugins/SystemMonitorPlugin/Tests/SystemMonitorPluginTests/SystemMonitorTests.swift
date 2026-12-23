import Foundation
import SwiftUI
import Testing
@testable import SystemMonitorPlugin

@MainActor
struct SystemMonitorTests {
    @Test func readsDetailsOnlyWhileTheScreenIsVisible() async throws {
        let reader = FakeSystemReader()
        let monitor = SystemMonitor(sampler: SystemSampler(reader: reader), visibleInterval: .milliseconds(10), hiddenInterval: .milliseconds(10))
        monitor.start()
        defer { monitor.stop() }
        let deadline = ContinuousClock.now + .seconds(5)
        while reader.detailRequests.count < 2 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(!reader.detailRequests.contains(true))
        #expect(monitor.sample?.networkIn == nil)

        monitor.isScreenVisible = true
        while monitor.sample?.networkIn == nil {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(reader.detailRequests.last == true)
    }

    @Test func keepsOneMinuteOfHistory() {
        let monitor = SystemMonitor(sampler: SystemSampler(reader: FakeSystemReader()))
        let start = ContinuousClock.now
        for second in 0..<70 {
            monitor.apply(Self.sample(cpuPercent: Double(second)), at: start + .seconds(second))
        }
        #expect(monitor.history.map(\.sample.cpuPercent) == (9..<70).map(Double.init))
        monitor.apply(Self.sample(cpuPercent: 0), at: start + .seconds(100))
        #expect(monitor.history.map(\.sample.cpuPercent) == (40..<70).map(Double.init) + [0])

        monitor.stop()
        #expect(monitor.sample == nil)
        #expect(monitor.history.isEmpty)
    }

    @Test func graphsPlaceSamplesByTheirAgeAndLeaveGaps() {
        let start = ContinuousClock.now
        let samples: [(second: Int, networkIn: Double?)] = [(0, 10), (15, 5), (30, nil), (45, 0), (60, 10)]
        let history = samples.map { (at: start + .seconds($0.second), sample: Self.sample(cpuPercent: 0, networkIn: $0.networkIn)) }
        let points = Sparkline.Series(history, tint: .blue) { $0.networkIn }.points
        #expect(points.map(\.age) == [1, 0.75, 0.5, 0.25, 0])

        var expected = Path()
        expected.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 25, y: 10)])
        expected.addLines([CGPoint(x: 75, y: 20), CGPoint(x: 100, y: 0)])
        #expect(Sparkline.path(for: points, maximum: 10, in: CGSize(width: 100, height: 20)) == expected)
    }

    private static func sample(cpuPercent: Double, networkIn: Double? = nil) -> SystemSample {
        SystemSample(cpuPercent: cpuPercent, memoryUsed: 1, memoryTotal: 100, memoryPressure: .normal, networkIn: networkIn, thermalState: .nominal)
    }
}
