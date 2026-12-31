import SwiftUI

/// The usage limits next to the settings button, with as many details as there is room for.
struct UsageBar: View {
    let controller: AgentsController
    @Environment(\.notchAnimation) private var animation

    /// From the widest to the narrowest.
    private enum Layout: CaseIterable {
        case withCost
        case regular
        case tight
        case mostUsed
        case rings

        var isTight: Bool { self != .withCost && self != .regular }
    }

    var body: some View {
        if !controller.visibleUsage.isEmpty {
            TimelineView(.everyMinute) { context in
                ViewThatFits(in: .horizontal) {
                    ForEach(Layout.allCases, id: \.self) { layout in
                        gauges(layout, at: context.date)
                    }
                }
            }
        }
    }

    private func gauges(_ layout: Layout, at date: Date) -> some View {
        let diameter: CGFloat = layout.isTight ? 20 : 22
        return HStack(spacing: layout.isTight ? 4 : 7) {
            if layout == .withCost, controller.dailyCost > 0 {
                VStack(alignment: .trailing, spacing: -1) {
                    Text(SessionDetails.currency(controller.dailyCost))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                    Text("today")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .help("Estimated at list price by Claude Code")
            }
            ForEach(controller.visibleUsage) { usage in
                HStack(spacing: layout.isTight ? 2.5 : 3.5) {
                    UsageRings(usage: usage)
                        .frame(width: diameter, height: diameter)
                    if showsNumbers(of: usage, in: layout) {
                        numbers(of: usage, in: layout, at: date)
                    }
                }
                .opacity(usage.isStale(at: date) ? 0.5 : 1)
                .animation(animation, value: usage)
                .geometryGroup()
                .help(summary(of: usage, at: date))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary(of: usage, at: date))
            }
        }
        .fixedSize()
        .padding(.trailing, layout.isTight ? 0 : 2)
    }

    private func showsNumbers(of usage: AgentUsage, in layout: Layout) -> Bool {
        switch layout {
        case .withCost, .regular, .tight: true
        case .mostUsed: usage == controller.visibleUsage.max { $0.headline.window.utilization < $1.headline.window.utilization }
        case .rings: false
        }
    }

    private func numbers(of usage: AgentUsage, in layout: Layout, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: -1) {
            Text(usage.headline.window.utilization / 100, format: .percent.precision(.fractionLength(0)))
                .font(.system(size: layout.isTight ? 10 : 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(usage.headline.window.tint)
                .contentTransition(.numericText())
            if controller.display.showsResetTimes, let time = usage.headline.window.timeToReset(at: date) {
                HStack(spacing: layout.isTight ? 1 : 2) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: layout.isTight ? 6 : 7, weight: .semibold))
                    Text(time.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1)))
                        .font(.system(size: layout.isTight ? 9 : 9.5, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func summary(of usage: AgentUsage, at date: Date) -> String {
        let cost = usage.agent == .claudeCode && controller.dailyCost > 0 ? "\n\(SessionDetails.currency(controller.dailyCost)) today, estimated at list price" : ""
        return usage.summary(at: date) + cost
    }
}

/// One ring per limit around the agent's logo.
private struct UsageRings: View {
    let usage: AgentUsage

    private static let ringWidth: CGFloat = 1.9
    private static let ringSpacing: CGFloat = 0.9

    var body: some View {
        ZStack {
            ForEach(Array(usage.limits.prefix(2).enumerated()), id: \.offset) { index, limit in
                ring(limit.window)
                    .padding(Self.ringWidth / 2 + CGFloat(index) * (Self.ringWidth + Self.ringSpacing))
            }
            AgentLogo(usage.agent.logo)
                .frame(width: 8, height: 8)
        }
    }

    private func ring(_ window: UsageWindow) -> some View {
        ZStack {
            Circle()
                .stroke(window.tint.opacity(0.25), lineWidth: Self.ringWidth)
            Circle()
                .trim(from: 0, to: window.utilization / 100)
                .stroke(window.tint, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

private extension UsageWindow {
    var tint: Color {
        switch utilization {
        case ..<50: .green
        case ..<80: .yellow
        default: .orange
        }
    }
}
