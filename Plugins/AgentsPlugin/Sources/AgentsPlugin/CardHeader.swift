import SwiftUI

/// Always visible: what the session does on the left, time and place on the right.
struct CardHeader: View {
    let session: AgentSession
    let controller: AgentsController
    let isOpen: Bool
    let isHovering: Bool

    private var isLarge: Bool { isOpen || session.status == .asking }
    private var isCompact: Bool { session.status.isPast && !isLarge }

    var body: some View {
        let excerpt = isLarge || session.status != .newResult ? nil : session.excerpt
        HStack(alignment: excerpt == nil ? .center : .top, spacing: SessionCard.Metrics.spacing) {
            StatusRing(
                status: session.status,
                logo: session.logo,
                size: isLarge ? SessionCard.Metrics.largeRingSize : isCompact ? 22 : SessionCard.Metrics.ringSize,
                remove: isHovering ? { controller.store.dismiss(session.id) } : nil
            )
            .frame(width: isLarge ? SessionCard.Metrics.largeRingSize : SessionCard.Metrics.ringSize)
            .help(session.agent.displayName)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(session.displayName)
                        .font(.system(size: isLarge ? 15 : 13, weight: .semibold))
                        .contentTransition(.interpolate)
                        .opacity(isCompact ? 0.78 : 1)
                    if controller.mutedSessionIDs.contains(session.id) {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .help("Muted")
                    }
                }
                subtitle(excerpt: excerpt)
                    .transition(.swap)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Otherwise the title and an answer that appears below it cross each other.
            .geometryGroup()
            trailing
                .frame(maxWidth: 190, alignment: .trailing)
                .fixedSize()
            if session.asksWithoutDetails, let app = controller.terminal(for: session) {
                OpenButton(app: app, isPrimary: true) { controller.showTerminal(for: session) }
            }
        }
        .padding(.horizontal, SessionCard.Metrics.padding)
        .padding(.top, excerpt == nil ? 0 : 9)
        .padding(.bottom, excerpt == nil ? 0 : 10)
        .frame(height: excerpt == nil ? isLarge ? 68 : isCompact ? 38 : 50 : nil)
    }

    @ViewBuilder private func subtitle(excerpt: String?) -> some View {
        if isOpen, session.status != .asking || session.asksWithoutDetails {
            SessionFacts(session: session)
        } else if let excerpt {
            Text(excerpt)
                .font(.system(size: 11))
                .lineSpacing(1.5)
                .lineLimit(3)
                .foregroundStyle(.white.opacity(0.82))
        } else if let line = question ?? session.line {
            HStack(spacing: 8) {
                Text(line.text)
                    .foregroundStyle(line.tint ?? .white.opacity(0.55))
                    .layoutPriority(1)
                    .id(session.status)
                    .transition(.swap)
                if session.status == .newResult, session.isRemote, let host = session.host {
                    Text(host)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
        }
    }

    /// The topic of the current question.
    private var question: AgentSession.Line? {
        guard let request = session.pendingRequest, case .question(let questions) = request.kind else { return nil }
        let index = controller.begunAnswers[request.id]?.index ?? 0
        guard let topic = questions[index].header else { return nil }
        return AgentSession.Line(text: questions.count > 1 ? "\(topic) · \(index + 1) of \(questions.count)" : topic, tint: session.status.tint)
    }

    @ViewBuilder private var trailing: some View {
        if isCompact {
            HStack(spacing: 10) {
                place
                time.transition(.swap)
            }
            .transition(.swap)
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                time.transition(.swap)
                place
            }
            .transition(.swap)
        }
    }

    @ViewBuilder private var time: some View {
        switch session.status {
        case .working, .waiting:
            Text(session.turnStartedAt, style: .timer)
                .font(.system(size: isLarge ? 22 : 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
        case .asking, .failed, .newResult, .unreachable, .starting, .read, .interrupted:
            TimelineView(.periodic(from: session.updatedAt, by: 60)) { timeline in
                Text(session.age(at: timeline.date))
                    .font(.system(size: isLarge ? 13 : 11))
                    .monospacedDigit()
                    .contentTransition(.interpolate)
                    .foregroundStyle(isLarge ? .primary : .secondary)
                    // The answer next to it must not wrap differently as time goes by.
                    .frame(minWidth: session.status == .newResult ? 47 : nil, alignment: .trailing)
            }
        }
    }

    @ViewBuilder private var place: some View {
        let folder = session.title == nil ? nil : session.projectName
        if !isOpen, !session.isAskingInApp, let app = controller.terminal(for: session) {
            PlaceButton(folder: folder, app: app, isHighlighted: isHovering) { controller.showTerminal(for: session) }
        } else if let folder {
            Text(folder)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

extension AnyTransition {
    /// For texts that take the place of others: they appear once those are gone.
    fileprivate static var swap: AnyTransition { .asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1))) }
}

/// Where the session runs. Brings its app to the front.
private struct PlaceButton: View {
    let folder: String?
    let app: InstalledTerminal
    let isHighlighted: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                AppIcon(app: app, size: 12)
                if let folder {
                    Text(folder)
                        .truncationMode(.middle)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(isHovering ? 1 : isHighlighted ? 0.85 : 0.55))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.white.opacity(isHovering ? 0.25 : isHighlighted ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .padding(.vertical, -2)
        .onHover { isHovering = $0 }
        .help("Show in \(app.name)")
        .accessibilityLabel("Show in \(app.name)")
    }
}

/// What is known about the session, for whoever looks closer.
struct SessionFacts: View {
    let session: AgentSession

    private var details: SessionDetails { session.details }

    var body: some View {
        HStack(spacing: 12) {
            Text(details.badgeText ?? session.agent.displayName)
            if session.isRemote, let host = session.host {
                Text(host)
            }
            if let percentage = details.contextPercentage {
                HStack(spacing: 4) {
                    ContextGauge(percentage: percentage)
                    Text("\(SessionDetails.percentText(percentage))%")
                }
                .foregroundStyle(percentage >= 85 ? Color(SessionColors.attentionTint) : .white.opacity(0.55))
                .help("Context \(SessionDetails.percentText(percentage))% used")
            }
            if let branch = details.worktree ?? details.branch {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(branch)
                        .truncationMode(.middle)
                }
                .help(branch)
                .layoutPriority(-1)
            }
            if let pullRequest = details.pullRequest {
                PullRequestLink(pullRequest: pullRequest)
            }
            if let cost = details.costUSD {
                Text(SessionDetails.currency(cost))
                    .help(details.sessionSummary ?? "")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct ContextGauge: View {
    let percentage: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.22), lineWidth: 2)
            Circle()
                .trim(from: 0, to: percentage / 100)
                .stroke(.foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1)
        .frame(width: 12, height: 12)
    }
}

private struct PullRequestLink: View {
    let pullRequest: SessionDetails.PullRequest

    var body: some View {
        Button {
            if let url = pullRequest.url.flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.pull")
                Text(pullRequest.label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .help(pullRequest.help)
    }

    private var tint: Color {
        switch pullRequest.reviewState {
        case "approved": Color(SessionColors.finishedTint)
        case "changes_requested": Color(SessionColors.attentionTint)
        default: .white.opacity(0.55)
        }
    }
}
