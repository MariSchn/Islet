import SwiftUI

struct SlurmScreen: View {
    let controller: SlurmController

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
            ScrollView {
                VStack(alignment: .leading, spacing: SlurmPlugin.sectionSpacing) {
                    ForEach(clusters) { cluster in
                        VStack(alignment: .leading, spacing: 0) {
                            ClusterHeader(cluster: cluster, showsLastUpdate: controller.showsLastUpdate)
                            ClusterRows(cluster: cluster)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct ClusterHeader: View {
    let cluster: ClusterMonitor
    let showsLastUpdate: Bool

    var body: some View {
        HStack {
            Text(cluster.host)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.middle)
            if showsLastUpdate, let updatedAt = cluster.updatedAt {
                TimelineView(.periodic(from: updatedAt, by: 1)) { timeline in
                    Text(JobDescription.lastUpdate(updatedAt, now: timeline.date))
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            Spacer()
            if let rows = cluster.rows {
                if let error = cluster.error {
                    Label("Not up to date", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(error)
                } else {
                    Text(JobCounts(rows).text)
                        .fixedSize()
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(height: SlurmPlugin.sectionHeaderHeight)
    }
}

private struct ClusterRows: View {
    let cluster: ClusterMonitor

    var body: some View {
        if let rows = cluster.rows, !rows.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(rows) { JobRowView(row: $0) }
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
            .frame(height: SlurmPlugin.rowHeight)
        }
    }
}

private struct JobRowView: View {
    let row: JobRow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let description = JobDescription(row: row)
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                    .frame(width: 16)
                    .accessibilityLabel(stateName)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.job.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(description.details)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(description.time)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .frame(height: SlurmPlugin.rowHeight)
        }
        .help(row.job.name)
        .accessibilityElement(children: .combine)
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

    private var symbol: String {
        switch row.job.state {
        case .queued: "clock"
        case .running: "play.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .cancelled: "minus.circle.fill"
        case .failed: "xmark.circle.fill"
        case .ended: "questionmark.circle.fill"
        }
    }

    private var color: Color {
        switch row.job.state {
        case .queued, .cancelled, .ended: .secondary
        case .running: Color(SlurmPill.runningTint)
        case .completed: Color(SlurmPill.finishedTint)
        case .failed: Color(SlurmPill.failedTint)
        }
    }
}
