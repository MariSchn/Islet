import AppKit
import IsletCore
import SwiftUI

struct DownloadsScreen: View {
    let monitor: DownloadMonitor
    let recent: RecentDownloads
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        Group {
            if monitor.accessDenied {
                AccessDeniedView()
            } else if monitor.downloads.isEmpty && recent.items.isEmpty {
                VStack(spacing: 4) {
                    Text("No recent downloads")
                        .font(.system(size: 13, weight: .medium))
                    Text("New files in your Downloads folder show up here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: DownloadsPlugin.sectionSpacing) {
                        if !monitor.downloads.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(monitor.downloads) { download in
                                    ActiveDownloadRow(download: download)
                                        .overlay(alignment: .top) {
                                            if download.id != monitor.downloads.first?.id {
                                                CardDivider()
                                                    .padding(.leading, 56)
                                            }
                                        }
                                }
                            }
                            .card()
                        }
                        if !recent.items.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(recent.items) { item in
                                    RecentDownloadRow(item: item) { recent.remove(item.id) }
                                        .overlay(alignment: .top) {
                                            if item.id != recent.items.first?.id {
                                                CardDivider()
                                                    .padding(.leading, 56)
                                            }
                                        }
                                }
                            }
                            .card()
                        }
                    }
                    .animation(animation, value: monitor.downloads.map(\.id))
                    .animation(animation, value: recent.items.map(\.id))
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ActiveDownloadRow: View {
    let download: ActiveDownload

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(download.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    if let fraction = download.fraction {
                        Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                            .foregroundStyle(Color(DownloadsPlugin.doneTint))
                    }
                    Text(DownloadsPlugin.size(of: download))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if let timeLeft = DownloadsPlugin.timeLeft(of: download) {
                        Text(timeLeft)
                    } else if let speed = download.bytesPerSecond {
                        Text("\(DownloadsPlugin.formatted(bytes: Int64(speed)))/s")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: DownloadsPlugin.activeRowHeight)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        let tint = Color(DownloadsPlugin.doneTint)
        let arrow = Image(systemName: "arrow.down")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(tint)
        if let fraction = download.fraction {
            ProgressRing(progress: fraction, tint: tint, lineWidth: 3) { arrow }
                .animation(.smooth, value: fraction)
        } else {
            arrow
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tint.opacity(0.18), in: Circle())
        }
    }
}

private struct RecentDownloadRow: View {
    let item: RecentDownload
    let onRemove: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            FileThumbnail(url: item.url, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                TimelineView(.everyMinute) { timeline in
                    Text(DownloadsPlugin.details(of: item, now: timeline.date))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if isHovering {
                Button(action: showInFinder) {
                    Image(systemName: "magnifyingglass.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: DownloadsPlugin.recentRowHeight)
        .background(.white.opacity(isHovering ? 0.04 : 0))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(perform: open)
        .accessibilityAddTraits(.isButton)
        .onDrag {
            isHovering = false
            return NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            Button("Open", action: open)
            Button("Show in Finder", action: showInFinder)
            Divider()
            Button("Remove from List", role: .destructive, action: onRemove)
        }
        .help(item.url.path)
    }

    private func open() {
        NSWorkspace.shared.open(item.url)
    }

    private func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}

private struct AccessDeniedView: View {
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")

    var body: some View {
        VStack(spacing: 10) {
            Text("Islet can't read your Downloads folder")
                .font(.system(size: 13, weight: .medium))
            Button("Open System Settings") {
                if let url = Self.settingsURL {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
        }
    }
}
