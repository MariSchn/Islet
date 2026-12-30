import IsletCore
import SwiftUI

struct ScriptsScreen: View {
    let controller: ScriptsController
    @Environment(\.notchAnimation) private var animation

    private var store: ScriptActivityStore { controller.store }

    var body: some View {
        if let serverError = controller.serverError {
            Text(serverError)
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.activities.isEmpty {
            EmptyScriptsView(isCommandInstalled: controller.isCommandInstalled)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.newestFirst) { activity in
                        ScriptActivityRow(activity: activity) { store.remove(id: activity.id) }
                            .overlay(alignment: .top) {
                                if activity.id != store.newestFirst.first?.id {
                                    CardDivider()
                                        .padding(.leading, 56)
                                }
                            }
                    }
                }
                .card()
                .animation(animation, value: store.activities.map(\.id))
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct EmptyScriptsView: View {
    let isCommandInstalled: Bool

    var body: some View {
        VStack(spacing: 8) {
            Text("No scripts are running")
                .font(.system(size: 13, weight: .medium))
            Group {
                if isCommandInstalled {
                    Text("islet run backup -- ./backup.sh")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.06), in: Capsule())
                } else {
                    Text("Install the command-line tool in the Scripts settings.")
                        .font(.system(size: 11))
                }
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ScriptActivityRow: View {
    let activity: ScriptActivity
    let remove: () -> Void
    @State private var isHovering = false

    private var tint: Color {
        activity.priority >= .attention ? .orange : Color(ScriptActivityStore.progressTint)
    }

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.text)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .padding(.trailing, isHovering ? 18 : 0)
                TimelineView(.periodic(from: activity.updatedAt, by: 10)) { timeline in
                    HStack(spacing: 8) {
                        if let progress = activity.progress {
                            Text(progress.formatted(.percent.precision(.fractionLength(0))))
                                .foregroundStyle(tint)
                            Spacer(minLength: 0)
                        }
                        if let timeLeft = activity.timeLeft(at: timeline.date) {
                            Text(timeLeft)
                        } else {
                            Text(activity.age(at: timeline.date))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(height: ScriptsPlugin.rowHeight)
        .background(.white.opacity(isHovering ? 0.04 : 0))
        .overlay(alignment: .topTrailing) {
            if isHovering {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove")
                .accessibilityLabel("Remove")
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Remove", action: remove)
        }
    }

    @ViewBuilder private var icon: some View {
        let symbol = Image(systemName: activity.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
        if let progress = activity.progress {
            ProgressRing(progress: progress, tint: tint, lineWidth: 3) { symbol }
                .animation(.smooth, value: progress)
        } else {
            symbol
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tint.opacity(0.18), in: Circle())
        }
    }
}
