import IsletCore
import SwiftUI

struct SlurmScreen: View {
    let controller: SlurmController
    @Environment(\.notchAnimation) private var animation

    /// A cluster with new failures comes first.
    private var clusters: [ClusterMonitor] {
        func hasFailed(_ cluster: ClusterMonitor) -> Bool {
            cluster.rows?.first.map { $0.isNew && $0.job.isFailed } ?? false
        }
        return controller.clusters.filter(hasFailed) + controller.clusters.filter { !hasFailed($0) }
    }

    var body: some View {
        if controller.clusters.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "server.rack")
                    .font(.system(size: 24))
                Text("Choose your clusters in the settings")
                    .font(.callout)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: SlurmPlugin.clusterSpacing) {
                        ForEach(clusters) { cluster in
                            VStack(spacing: 0) {
                                ClusterHeader(cluster: cluster, showsLastUpdate: controller.showsLastUpdate)
                                JobList(cluster: cluster, proxy: proxy)
                                    .background(.white.opacity(0.06))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                    .animation(animation, value: clusters.map(\.expandedRows))
                    .animation(animation, value: clusters.map(\.showsEarlier))
                    .animation(animation, value: clusters.map { $0.rows?.map(\.id) })
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// The rings and texts of the header and the rows are below each other.
private enum RowMetrics {
    static let padding: CGFloat = 12
    static let iconSize: CGFloat = 24
    static let spacing: CGFloat = 11
    static let textInset = padding + iconSize + spacing
}

private struct ClusterHeader: View {
    let cluster: ClusterMonitor
    let showsLastUpdate: Bool

    var body: some View {
        let counts = JobCounts((cluster.rows ?? []).filter { !$0.isEarlier })
        HStack(spacing: RowMetrics.spacing) {
            PillRingView(ring: SlurmPill.ring(for: counts))
                .padding(2)
                .frame(width: RowMetrics.iconSize, height: RowMetrics.iconSize)
                .accessibilityHidden(true)
            Text(cluster.host)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            LastUpdate(cluster: cluster, isShown: showsLastUpdate)
                .fixedSize()
            Spacer(minLength: 0)
            if !counts.text.isEmpty {
                CountsView(counts: counts)
            } else if cluster.rows?.isEmpty == false {
                Text("No active jobs")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, RowMetrics.padding)
        .frame(height: SlurmPlugin.headerHeight, alignment: .top)
    }
}

private struct LastUpdate: View {
    let cluster: ClusterMonitor
    let isShown: Bool

    var body: some View {
        if let updatedAt = cluster.updatedAt {
            TimelineView(.periodic(from: updatedAt, by: 1)) { timeline in
                let text = JobDescription.lastUpdate(updatedAt, now: timeline.date)
                if let error = cluster.error {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text(isShown ? text : "Not up to date")
                    }
                    .foregroundStyle(.orange)
                    .help(error)
                } else if isShown {
                    Text(text)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .monospacedDigit()
        }
    }
}

private struct CountsView: View {
    let counts: JobCounts

    var body: some View {
        HStack(spacing: 9) {
            count(counts.failed, symbol: "xmark", tint: SlurmPill.failedTint)
            count(counts.running, symbol: "play.fill", tint: SlurmPill.runningTint)
            count(counts.queued, symbol: "hourglass", tint: SlurmPill.queuedTint)
            count(counts.finished, symbol: "checkmark", tint: SlurmPill.finishedTint)
            count(counts.cancelled, symbol: "minus", tint: SlurmPill.queuedTint)
            count(counts.ended, symbol: "questionmark", tint: SlurmPill.queuedTint)
        }
        .fixedSize()
        .help(counts.text)
        .accessibilityElement()
        .accessibilityLabel(counts.text)
    }

    @ViewBuilder
    private func count(_ count: Int, symbol: String, tint: Color.Resolved) -> some View {
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 8, weight: .heavy))
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(Color(tint))
        }
    }
}

private struct JobList: View {
    let cluster: ClusterMonitor
    let proxy: ScrollViewProxy
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        if let rows = cluster.rows, !rows.isEmpty {
            let current = rows.filter { !$0.isEarlier }
            let earlier = rows.filter(\.isEarlier)
            LazyVStack(spacing: 0) {
                list(current, startsCard: true)
                if !earlier.isEmpty {
                    EarlierLine(cluster: cluster, counts: JobCounts(earlier)) {
                        cluster.toggleEarlier()
                        withAnimation(animation) { proxy.scrollTo(cluster.host, anchor: .top) }
                    }
                    .id(cluster.host)
                    .overlay(alignment: .top) {
                        if !current.isEmpty { Separator() }
                    }
                    if cluster.showsEarlier {
                        list(earlier, startsCard: false)
                    }
                }
            }
        } else {
            Group {
                if cluster.rows != nil {
                    Text("No jobs")
                } else if let error = cluster.error {
                    Text(error)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .help(error)
                } else {
                    Text("Connecting…")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .padding(.horizontal, RowMetrics.padding)
            .frame(maxWidth: .infinity)
            .frame(height: SlurmPlugin.rowHeight)
        }
    }

    private func list(_ rows: [JobRow], startsCard: Bool) -> some View {
        ForEach(rows) { row in
            JobRowView(row: row, isExpanded: cluster.expandedRows.contains(row.id)) {
                cluster.toggleExpanded(row.id)
                withAnimation(animation) { proxy.scrollTo(row.id) }
            }
            .overlay(alignment: .top) {
                if !startsCard || row.id != rows.first?.id {
                    Separator()
                        .padding(.leading, row.isNew ? 0 : RowMetrics.textInset)
                }
            }
        }
    }
}

private struct Separator: View {
    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.07))
            .frame(height: 0.5)
    }
}

private struct DisclosureChevron: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 180 : 0))
            .accessibilityHidden(true)
    }
}

/// Opens and closes the results that the user has seen.
private struct EarlierLine: View {
    let cluster: ClusterMonitor
    let counts: JobCounts
    let toggle: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: RowMetrics.spacing) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: RowMetrics.iconSize)
                    .accessibilityHidden(true)
                Text("Earlier")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                CountsView(counts: counts)
                    .opacity(0.8)
                Spacer(minLength: 0)
                DisclosureChevron(isExpanded: cluster.showsEarlier)
            }
            .padding(.horizontal, RowMetrics.padding)
            .frame(height: SlurmPlugin.earlierLineHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(cluster.showsEarlier ? "Hides the results" : "Shows the results")
        .overlay(alignment: .trailing) {
            if cluster.showsEarlier {
                Button("Clear", action: cluster.clearEarlier)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, RowMetrics.padding + 20)
                    .help("Remove these results from the list")
            }
        }
        .background(.white.opacity(isHovering ? 0.04 : 0))
        .onHover { isHovering = $0 }
    }
}

private struct JobRowView: View {
    let row: JobRow
    let isExpanded: Bool
    let toggleExpanded: () -> Void
    @State private var isHovering = false

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let description = JobDescription(row: row)
            VStack(spacing: 0) {
                Button(action: toggleExpanded) {
                    summary(description)
                        .frame(height: SlurmPlugin.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(row.job.name)
                .accessibilityHint(isExpanded ? "Hides the details" : "Shows the details")
                VStack(spacing: 0) {
                    if isExpanded {
                        JobDetails(details: description.details)
                            .padding(.leading, RowMetrics.textInset)
                            .padding(.trailing, RowMetrics.padding)
                            .frame(height: SlurmPlugin.detailHeight, alignment: .top)
                    }
                }
                .frame(height: isExpanded ? SlurmPlugin.detailHeight : 0, alignment: .top)
                .clipped()
            }
        }
        .background(row.isNew ? row.tint.opacity(row.job.isFailed ? 0.14 : 0.09) : .clear)
        .background(.white.opacity(isHovering ? 0.04 : 0))
        .onHover { isHovering = $0 }
    }

    private func summary(_ description: JobDescription) -> some View {
        HStack(spacing: RowMetrics.spacing) {
            StateRing(row: row, date: .now)
                .frame(width: RowMetrics.iconSize, height: RowMetrics.iconSize)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.job.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(row.isEarlier ? 0.72 : 1))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if row.taskCount > 1 {
                        Text("×\(row.taskCount)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    DisclosureChevron(isExpanded: isExpanded)
                }
                HStack(spacing: 8) {
                    Text(description.status)
                        .foregroundStyle(row.isEarlier ? .secondary : row.tint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(description.time)
                        .foregroundStyle(description.isUpcoming ? .primary : .secondary)
                        .fixedSize()
                }
                .font(.system(size: 11))
                .monospacedDigit()
            }
        }
        .padding(.horizontal, RowMetrics.padding)
    }
}

private struct JobDetails: View {
    let details: [[JobDescription.Detail]]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(details.indices, id: \.self) { line in
                GridRow {
                    ForEach(details[line], id: \.title) { detail in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(detail.title)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text(detail.value)
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(.top, 2)
    }
}

/// How far a running job is, or a symbol for what it waits for or how it ended.
private struct StateRing: View {
    let row: JobRow
    let date: Date

    var body: some View {
        Group {
            switch row.job.state {
            case .running:
                ProgressRing(progress: row.job.progress(at: date) ?? 0, tint: row.tint) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(row.tint)
                }
            case .queued:
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [0.5, 4]))
                        .padding(0.9)
                    Image(systemName: "hourglass")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            case .completed: result("checkmark")
            case .cancelled: result("minus")
            case .failed: result("xmark")
            case .ended: result("questionmark")
            }
        }
        .accessibilityLabel(stateName)
    }

    /// Earlier results stay in the background.
    private func result(_ symbol: String) -> some View {
        ZStack {
            Circle()
                .fill(row.tint.opacity(row.isNew ? 1 : 0.18))
                .padding(1)
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(row.isNew ? .black.opacity(0.85) : row.tint)
        }
    }

    private var stateName: String {
        switch row.job.state {
        case .queued: "Queued"
        case .running: "Running"
        case .completed: "Finished"
        case .cancelled: "Cancelled"
        case .failed: "Failed"
        case .ended: "Ended"
        }
    }
}

private extension JobRow {
    /// Orange for a running job that is about to reach its time limit.
    var tint: Color {
        switch job.state {
        case .queued, .cancelled, .ended: .secondary
        case .running: job.progress(at: .now) ?? 0 > 0.9 ? .orange : Color(SlurmPill.runningTint)
        case .completed: Color(SlurmPill.finishedTint)
        case .failed: Color(SlurmPill.failedTint)
        }
    }
}

private extension SlurmJob {
    /// The share of its time limit that a running job has used.
    func progress(at date: Date) -> Double? {
        guard let start, let end, end > start else { return nil }
        return min(max(date.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }
}
