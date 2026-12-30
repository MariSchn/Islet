import AppKit
import IsletCore
import SwiftUI

struct SystemScreen: View {
    let monitor: SystemMonitor

    var body: some View {
        let rows = monitor.visibleRows
        if rows.isEmpty {
            Text("Choose what to show in the System settings.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: SystemMonitorPlugin.spacing) {
                ForEach(SystemMonitorPlugin.tiles(for: rows), id: \.self) { line in
                    HStack(spacing: SystemMonitorPlugin.spacing) {
                        ForEach(line, id: \.self) { tile in
                            HStack(spacing: SystemMonitorPlugin.spacing) {
                                ForEach(tile) { row in
                                    content(for: row)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                        .card()
                                }
                            }
                        }
                    }
                    .frame(height: SystemMonitorPlugin.tileHeight)
                }
                if rows.contains(.processes) {
                    TopProcesses(processes: monitor.sample?.topProcesses ?? [])
                        .frame(height: SystemMonitorPlugin.processesHeight, alignment: .top)
                        .card()
                }
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func content(for row: SystemRow) -> some View {
        let sample = monitor.sample
        switch row {
        case .cpu:
            let tint = tint(.cpu, for: .cpu)
            ChartTile(series: [.init(monitor.history, tint: tint) { $0.cpuPercent }], maximum: 100) {
                Gauge(systemImage: "cpu", fraction: (sample?.cpuPercent ?? 0) / 100, tint: tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(sample.map { SystemFormat.percent($0.cpuPercent) } ?? "–")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                }
            }
        case .memory:
            let tint = tint(.memory, for: .memory)
            ChartTile(series: [.init(monitor.history, tint: tint) { Double($0.memoryUsed) }], maximum: Double(sample?.memoryTotal ?? 0)) {
                Gauge(systemImage: "memorychip", fraction: sample?.memoryFraction ?? 0, tint: tint)
                VStack(alignment: .leading, spacing: 0) {
                    let pressure = sample.flatMap { SystemFormat.pressure($0.memoryPressure) }
                    Text(pressure ?? row.title)
                        .font(.system(size: 11))
                        .foregroundStyle(pressure == nil ? .secondary : tint)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(sample.map { SystemFormat.gigabytes($0.memoryUsed, fractionLength: 1) } ?? "–")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                        if let sample {
                            Text("of \(SystemFormat.gigabytes(sample.memoryTotal, fractionLength: 0)) GB")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        case .network:
            ChartTile(series: [
                .init(monitor.history, tint: .received) { $0.networkIn },
                .init(monitor.history, tint: .sent) { $0.networkOut },
            ]) {
                Image(systemName: "network")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    NetworkRate(systemImage: "arrow.down", rate: sample?.networkIn, tint: .received)
                    NetworkRate(systemImage: "arrow.up", rate: sample?.networkOut, tint: .sent)
                }
            }
        case .disk:
            GaugeTile(
                gauge: Gauge(systemImage: "internaldrive", fraction: sample?.disk?.usedFraction ?? 0, tint: tint(.disk, for: .disk)),
                value: sample?.disk.map { SystemFormat.bytes($0.free) } ?? "–",
                caption: "free"
            )
        case .battery:
            let battery = sample?.battery
            GaugeTile(
                gauge: Gauge(systemImage: battery?.isCharging == true ? "bolt.fill" : "battery.75percent", fraction: Double(battery?.percent ?? 0) / 100, tint: tint(.battery, for: .battery)),
                value: battery.map { "\($0.percent)%" } ?? "–",
                caption: battery.flatMap { SystemFormat.batteryStatus($0) } ?? row.title
            )
        case .processes:
            EmptyView()
        }
    }

    /// Orange during an alert.
    private func tint(_ color: Color, for kind: SystemCondition.Kind) -> Color {
        monitor.conditions.contains { $0.kind == kind } ? .orange : color
    }
}

private extension Color {
    static let cpu = Color(red: 0.4, green: 0.65, blue: 1)
    static let memory = Color(red: 0.69, green: 0.55, blue: 1)
    static let received = Color(red: 0.25, green: 0.78, blue: 0.88)
    static let sent = Color(red: 1, green: 0.62, blue: 0.04)
    static let disk = Color(red: 0.78, green: 0.78, blue: 0.82)
    static let battery = Color(red: 0.2, green: 0.78, blue: 0.35)
}

private extension SystemSample {
    var memoryFraction: Double {
        memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0
    }
}

private struct Gauge: View {
    let systemImage: String
    let fraction: Double
    let tint: Color

    var body: some View {
        ProgressRing(progress: fraction, tint: tint, lineWidth: 3.5) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 34, height: 34)
        .animation(.smooth(duration: 0.6), value: fraction)
    }
}

/// A value above the course of the last minute.
private struct ChartTile<Header: View>: View {
    let series: [Sparkline.Series]
    var maximum: Double?
    @ViewBuilder let header: Header

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                header
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            Sparkline(series: series, maximum: maximum)
        }
    }
}

private struct GaugeTile: View {
    let gauge: Gauge
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 0) {
            gauge
                .padding(.bottom, 5)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            Text(caption)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.top, 10)
        .padding(.horizontal, 6)
    }
}

private struct NetworkRate: View {
    let systemImage: String
    let rate: Double?
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
            Text(rate.map { SystemFormat.rate($0) } ?? "–")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
        }
    }
}

private struct TopProcesses: View {
    let processes: [ProcessUsage]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Your top processes")
                Spacer()
                Text("CPU")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(height: SystemMonitorPlugin.processHeaderHeight, alignment: .bottom)
            ForEach(0..<SystemSampler.topProcessCount, id: \.self) { index in
                HStack(spacing: 8) {
                    if index < processes.count {
                        ProcessIcon(path: processes[index].path)
                            .frame(width: 18, height: 18)
                        Text(processes[index].name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(SystemFormat.percent(processes[index].cpuPercent))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("–")
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                }
                .font(.system(size: 12))
                .frame(height: SystemMonitorPlugin.processRowHeight)
            }
        }
        .padding(.horizontal, 12)
    }
}

/// The icon of the app that a process belongs to.
private struct ProcessIcon: View {
    let path: String?
    @State private var icon: NSImage?

    /// Helpers are inside the app that they belong to.
    private var appPath: String? {
        path.flatMap { path in path.range(of: ".app/").map { path[..<$0.lowerBound] + ".app" } }
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: appPath) {
            let path = appPath
            icon = await Task.detached { path.map { NSWorkspace.shared.icon(forFile: $0) } }.value
        }
    }
}

struct Sparkline: View {
    struct Series {
        /// By age, from 0 for now to 1 for the oldest that fits. Times without a value leave a gap.
        var points: [(age: Double, value: Double?)]
        var tint: Color

        init(_ history: [(at: ContinuousClock.Instant, sample: SystemSample)], tint: Color, value: (SystemSample) -> Double?) {
            let now = history.last?.at ?? .now
            points = history.map { ((now - $0.at) / SystemMonitor.historyDuration, value($0.sample)) }
            self.tint = tint
        }
    }

    let series: [Series]
    var maximum: Double?

    /// Keeps the lines off the rounded corners of the card.
    private static let bottomInset: CGFloat = 4

    var body: some View {
        GeometryReader { geometry in
            let top = max(maximum ?? series.flatMap(\.points).compactMap(\.value).max() ?? 0, 1)
            ZStack {
                ForEach(series.indices, id: \.self) { index in
                    let lines = Self.lines(for: series[index].points, maximum: top, in: CGSize(width: geometry.size.width, height: geometry.size.height - Self.bottomInset))
                    Path { path in
                        for line in lines {
                            path.addLines([CGPoint(x: line[0].x, y: geometry.size.height)] + line + [CGPoint(x: line.last!.x, y: geometry.size.height)])
                        }
                    }
                    .fill(LinearGradient(colors: [series[index].tint.opacity(0.35), series[index].tint.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                    Path { path in
                        for line in lines { path.addLines(line) }
                    }
                    .stroke(series[index].tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    /// The points of each line without a gap.
    static func lines(for points: [(age: Double, value: Double?)], maximum: Double, in size: CGSize) -> [[CGPoint]] {
        points.split { $0.value == nil }.map { line in
            line.map { CGPoint(x: size.width * (1 - $0.age), y: size.height * (1 - min(max($0.value! / maximum, 0), 1))) }
        }
    }
}
