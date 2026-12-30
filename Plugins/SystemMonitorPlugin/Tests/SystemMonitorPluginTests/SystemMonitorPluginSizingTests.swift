import Foundation
import IsletTestSupport
import Testing
@testable import SystemMonitorPlugin

@MainActor
struct SystemMonitorPluginSizingTests {
    @Test func heightFollowsTheEnabledRows() {
        #expect(SystemMonitorPlugin.contentSize(for: SystemRow.allCases) == CGSize(width: 440, height: 24 + 2 * 86 + 109 + 2 * 8))
        #expect(SystemMonitorPlugin.contentSize(for: [.cpu]) == CGSize(width: 440, height: 24 + 86))
        #expect(SystemMonitorPlugin.contentSize(for: [.cpu, .memory, .network]) == CGSize(width: 440, height: 24 + 2 * 86 + 8))
        #expect(SystemMonitorPlugin.contentSize(for: [.processes]) == CGSize(width: 440, height: 24 + 109))
        #expect(SystemMonitorPlugin.contentSize(for: []) == CGSize(width: 440, height: 80))
    }

    @Test func diskAndBatteryShareATile() {
        #expect(SystemMonitorPlugin.tiles(for: SystemRow.allCases) == [[[.cpu], [.memory]], [[.network], [.disk, .battery]]])
        #expect(SystemMonitorPlugin.tiles(for: [.cpu, .disk, .battery]) == [[[.cpu], [.disk, .battery]]])
        #expect(SystemMonitorPlugin.tiles(for: [.cpu, .memory, .battery]) == [[[.cpu], [.memory]], [[.battery]]])
        #expect(SystemMonitorPlugin.tiles(for: [.processes]) == [])
    }

    @Test func batteryRowOnlyCountsWithABattery() {
        let monitor = SystemMonitor(sampler: SystemSampler(reader: FakeSystemReader()))
        #expect(!monitor.visibleRows.contains(.battery))
        var sample = SystemSample(cpuPercent: 0, memoryUsed: 0, memoryTotal: 1, memoryPressure: .normal, thermalState: .nominal)
        monitor.apply(sample)
        #expect(monitor.visibleRows == [.cpu, .memory, .network, .disk, .processes])
        sample.battery = BatteryState(percent: 50, isCharging: false, isPluggedIn: false)
        monitor.apply(sample)
        #expect(monitor.visibleRows == SystemRow.allCases)
        monitor.enabledRows = [.battery, .disk, .cpu]
        #expect(monitor.visibleRows == [.cpu, .disk, .battery])
    }

    @Test func theScreenFillsTheSize() {
        let monitor = SystemMonitor(sampler: SystemSampler(reader: FakeSystemReader()))
        monitor.apply(SystemSample(cpuPercent: 12, memoryUsed: 1, memoryTotal: 2, memoryPressure: .normal, networkIn: 1, networkOut: 1, disk: DiskSpace(free: 1, total: 2), battery: BatteryState(percent: 50, isCharging: false, isPluggedIn: false), thermalState: .nominal, topProcesses: (1...3).map { ProcessUsage(pid: $0, name: "Process \($0)", cpuPercent: 5) }))
        for rows in [SystemRow.allCases, [.cpu], [.cpu, .memory, .disk], [.network, .battery], [.processes]] {
            monitor.enabledRows = Set(rows)
            #expect(abs(unusedHeight(of: SystemMonitorPlugin.contentSize(for: rows), showing: SystemScreen(monitor: monitor))) <= 1)
        }
    }
}
