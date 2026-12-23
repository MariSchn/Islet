import SwiftUI

struct UsageBar: View {
    let usage: [AgentUsage]
    let showsResetTimes: Bool
    let dailyCost: Double

    var body: some View {
        HStack(spacing: 22) {
            ForEach(usage) { usage in
                UsageGauge(usage: usage, showsResetTime: showsResetTimes)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if dailyCost > 0 {
                Text("\(SessionDetails.currency(dailyCost)) today")
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("Estimated at list price by Claude Code")
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, AgentsPlugin.rowPadding)
    }
}

/// One ring per limit around the agent's logo, next to the numbers of the limit that is closest to running out.
private struct UsageGauge: View {
    let usage: AgentUsage
    let showsResetTime: Bool
    @Environment(\.notchAnimation) private var animation

    private static let diameter: CGFloat = 26
    private static let ringWidth: CGFloat = 2.25
    private static let ringSpacing: CGFloat = 1

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 12) {
                ZStack {
                    ForEach(Array(usage.limits.prefix(2).enumerated()), id: \.offset) { index, limit in
                        ring(limit.window)
                            .padding(Self.ringWidth / 2 + CGFloat(index) * (Self.ringWidth + Self.ringSpacing))
                    }
                    AgentLogo(usage.agent.logo)
                        .frame(width: 9, height: 9)
                }
                .frame(width: Self.diameter, height: Self.diameter)
                // As wide as a row's state indicator, so that the columns line up.
                .frame(width: 22)
                HStack(spacing: 6) {
                    Text(usage.tightest.window.utilization / 100, format: .percent.precision(.fractionLength(0)))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(color(of: usage.tightest.window))
                        .contentTransition(.numericText())
                    if showsResetTime, let time = usage.tightest.window.timeToReset(at: context.date) {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 8, weight: .semibold))
                            Text(time.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1)))
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .opacity(usage.isStale(at: context.date) ? 0.5 : 1)
            .animation(animation, value: usage)
            .help(usage.summary(at: context.date))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(usage.summary(at: context.date))
        }
    }

    private func ring(_ window: UsageWindow) -> some View {
        ZStack {
            Circle()
                .stroke(color(of: window).opacity(0.25), lineWidth: Self.ringWidth)
            Circle()
                .trim(from: 0, to: window.utilization / 100)
                .stroke(color(of: window), style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    private func color(of window: UsageWindow) -> Color {
        switch window.utilization {
        case ..<50: .green
        case ..<80: .yellow
        default: .orange
        }
    }
}
