import Foundation
import Testing
@testable import SystemMonitorPlugin

struct SystemFormatTests {
    private let english = Locale(identifier: "en_US_POSIX")
    private var separator: String { Locale.autoupdatingCurrent.decimalSeparator ?? "." }

    @Test func ratesUseByteCountsPerSecond() {
        #expect(SystemFormat.rate(0) == "0 KB/s")
        #expect(SystemFormat.rate(-20) == "0 KB/s")
        #expect(SystemFormat.rate(1_000) == "1 KB/s")
        #expect(SystemFormat.rate(2_500_000) == "2\(separator)5 MB/s")
    }

    @Test func sizesUseByteCounts() {
        #expect(SystemFormat.bytes(2_000_000_000) == "2 GB")
        #expect(SystemFormat.bytes(-1) == "0 KB")
    }

    @Test func memoryUsesBinaryGigabytes() {
        #expect(SystemFormat.gigabytes(UInt64(9.1 * SystemFormat.gigabyte), fractionLength: 1, locale: english) == "9.1")
        #expect(SystemFormat.gigabytes(16 << 30, fractionLength: 0, locale: english) == "16")
    }

    @Test func percentRounds() {
        #expect(SystemFormat.percent(22.6) == "23%")
        #expect(SystemFormat.percent(0) == "0%")
    }

    @Test func batteryDescribesChargingAndTimeRemaining() {
        #expect(SystemFormat.batteryStatus(BatteryState(percent: 82, isCharging: true, isPluggedIn: true), locale: english) == "Charging")
        #expect(SystemFormat.batteryStatus(BatteryState(percent: 100, isCharging: false, isPluggedIn: true), locale: english) == "Plugged in")
        #expect(SystemFormat.batteryStatus(BatteryState(percent: 40, isCharging: false, isPluggedIn: false, minutesRemaining: 192), locale: english) == "3h 12m left")
        #expect(SystemFormat.batteryStatus(BatteryState(percent: 40, isCharging: false, isPluggedIn: false), locale: english) == nil)
    }

    @Test func pressureLabelOnlyWhenNotNormal() {
        #expect(SystemFormat.pressure(.normal) == nil)
        #expect(SystemFormat.pressure(.warning) == "Pressure high")
        #expect(SystemFormat.pressure(.critical) == "Pressure critical")
    }
}
