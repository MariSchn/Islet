import IsletCore
import SwiftUI

struct GitHubScreen: View {
    let controller: GitHubController

    var body: some View {
        Group {
            switch controller.phase {
            case .loading:
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(controller.isOnline ? "Loading pull requests…" : "Waiting for a network connection…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            case .ghMissing:
                CommandHint(title: "Install the GitHub CLI", command: "brew install gh")
            case .notLoggedIn:
                CommandHint(title: "Log in to GitHub", command: "gh auth login")
            case .failed(let message):
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .textSelection(.enabled)
            case .loaded(let snapshot) where snapshot.isEmpty:
                VStack(spacing: 4) {
                    Text("No open pull requests")
                        .font(.system(size: 13, weight: .medium))
                    Text("Nobody is waiting for your review.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            case .loaded(let snapshot):
                PullRequestList(snapshot: snapshot, updateError: controller.updateError)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CommandHint: View {
    let title: String
    let command: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.06), in: Capsule())
        }
    }
}

private struct PullRequestList: View {
    let snapshot: GitHubSnapshot
    let updateError: String?
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: GitHubPlugin.sectionSpacing) {
                if !snapshot.mine.isEmpty {
                    PullRequestSection(title: "My pull requests", pullRequests: snapshot.mine) { MyPullRequest(pullRequest: $0) }
                }
                if !snapshot.reviewRequested.isEmpty {
                    PullRequestSection(title: "Review requested", pullRequests: snapshot.reviewRequested) { RequestedReview(pullRequest: $0) }
                }
            }
            .overlay(alignment: .topTrailing) {
                if let updateError {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text("Not up to date")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.trailing, 12)
                    .frame(height: GitHubPlugin.sectionHeaderHeight)
                    .help(updateError)
                }
            }
            .animation(animation, value: snapshot)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct PullRequestSection<Row: View>: View {
    let title: String
    let pullRequests: [PullRequest]
    @ViewBuilder let row: (PullRequest) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .frame(height: GitHubPlugin.sectionHeaderHeight)
            VStack(spacing: 0) {
                ForEach(pullRequests) { pullRequest in
                    row(pullRequest)
                        .overlay(alignment: .top) {
                            if pullRequest.id != pullRequests.first?.id {
                                CardDivider()
                                    .padding(.leading, 52)
                            }
                        }
                }
            }
            .card()
        }
    }
}

private struct MyPullRequest: View {
    let pullRequest: PullRequest

    var body: some View {
        PullRequestRow(pullRequest: pullRequest, status: pullRequest.status, tint: tint) {
            CheckStatusIcon(status: pullRequest.checks, progress: pullRequest.checkProgress)
        }
    }

    private var tint: Color {
        switch pullRequest.reviewChip {
        case .approved: Color(GitHubPill.passingTint)
        case .changesRequested: .orange
        case .reviewRequired, .draft: .primary
        case nil: pullRequest.checks?.tint ?? .primary
        }
    }
}

private struct RequestedReview: View {
    let pullRequest: PullRequest

    var body: some View {
        PullRequestRow(pullRequest: pullRequest, status: pullRequest.author ?? "Unknown", tint: .primary) {
            Text(pullRequest.author?.first?.uppercased() ?? "?")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.orange.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
        }
    }
}

private struct PullRequestRow<Icon: View>: View {
    let pullRequest: PullRequest
    let status: String
    let tint: Color
    @ViewBuilder let icon: Icon
    @Environment(\.openURL) private var openURL
    @State private var isHovered = false

    var body: some View {
        Button {
            openURL(pullRequest.url)
        } label: {
            HStack(spacing: 12) {
                icon
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(pullRequest.title)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 0)
                        if isHovered {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(status)
                            .foregroundStyle(tint)
                            .fixedSize()
                        Text(pullRequest.reference)
                            .foregroundStyle(.secondary)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        TimelineView(.everyMinute) { timeline in
                            Text(pullRequest.age(at: timeline.date))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: GitHubPlugin.rowHeight)
            .background(.white.opacity(isHovered ? 0.04 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(pullRequest.url.absoluteString)
    }
}

private struct CheckStatusIcon: View {
    let status: CheckStatus?
    let progress: CheckProgress?

    var body: some View {
        Group {
            switch status {
            case .passing: circle("checkmark", tint: Color(GitHubPill.passingTint))
            case .failing: circle("xmark", tint: Color(GitHubPill.failingTint))
            case .pending:
                ProgressRing(progress: progress.map { Double($0.done) / Double(max($0.total, 1)) } ?? 0, tint: Color(GitHubPill.pendingTint)) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(GitHubPill.pendingTint))
                }
            case nil: circle("arrow.triangle.pull", tint: .secondary)
            }
        }
        .help(status?.title(progress) ?? "")
        .accessibilityLabel(status?.title(progress) ?? "No checks")
    }

    private func circle(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.18), in: Circle())
    }
}

private extension CheckStatus {
    var tint: Color {
        switch self {
        case .passing: Color(GitHubPill.passingTint)
        case .failing: Color(GitHubPill.failingTint)
        case .pending: Color(GitHubPill.pendingTint)
        }
    }
}
