import Foundation

enum SystemFormat {
    static let gigabyte = 1_073_741_824.0

    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        bytes(Int64(max(bytesPerSecond, 0).rounded())) + "/s"
    }

    static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(count, 0))
    }

    static func gigabytes(_ count: UInt64, fractionLength: Int, locale: Locale = .autoupdatingCurrent) -> String {
        (Double(count) / gigabyte).formatted(.number.precision(.fractionLength(fractionLength)).locale(locale))
    }

    static func batteryStatus(_ battery: BatteryState, locale: Locale = .autoupdatingCurrent) -> String? {
        if battery.isCharging {
            "Charging"
        } else if battery.isPluggedIn {
            "Plugged in"
        } else {
            battery.minutesRemaining.map { Duration.seconds($0 * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(locale)) + " left" }
        }
    }

    static func pressure(_ pressure: MemoryPressure) -> String? {
        switch pressure {
        case .normal: nil
        case .warning: "Pressure high"
        case .critical: "Pressure critical"
        }
    }
}
