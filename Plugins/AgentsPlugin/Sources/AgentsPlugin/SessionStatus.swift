import SwiftUI

/// What a session means to the user. Its row looks accordingly.
extension AgentSession {
    enum Status: Sendable {
        case asking
        case failed
        case newResult
        case working
        case waiting
        case unreachable
        case starting
        case read
        case interrupted
    }

    var status: Status {
        switch state {
        case .needsAttention: .asking
        case .failed: .failed
        case .done: isRead ? .read : .newResult
        case .interrupted: .interrupted
        case .starting where isUnreachable, .working where isUnreachable, .waiting where isUnreachable: .unreachable
        case .starting: .starting
        case .working: .working
        case .waiting: .waiting
        }
    }

    struct Line: Equatable {
        var text: String
        var tint: Color?
    }

    /// The second line of the row. It doesn't repeat what the ring already tells.
    var line: Line? {
        switch state {
        case .needsAttention where askingCalls.first?.isBareCommand == true:
            // The command itself is below.
            return Line(text: "Wants to run a command", tint: status.tint)
        case .needsAttention(let reason), .failed(let reason):
            return Line(text: reason, tint: status.tint)
        case _ where status == .unreachable:
            return Line(text: host.map { "No updates from \($0)" } ?? "No updates", tint: Color(SessionColors.attentionTint))
        case .waiting:
            return Line(text: BackgroundTask.label(for: awaitedTasks), tint: status.tint)
        case .working:
            if let activity { return Line(text: activity, tint: status.tint) }
            return (task ?? (isRemote ? host.map { "On \($0)" } : nil)).map { Line(text: $0) }
        case .done where !isRead:
            return Line(text: outcome, tint: status.tint)
        case .starting, .done, .interrupted:
            return nil
        }
    }

    var unreachableReason: String {
        let host = host ?? "the other machine"
        return t3Server == nil ? "No updates from \(host) for a while. Is the SSH tunnel still up?" : "Islet can't reach T3 Code on \(host) at the moment."
    }

    /// Whether only the agent's own window can answer.
    var isAskingInApp: Bool {
        status == .asking && pendingRequest?.isAnswerable != true
    }

    /// What the agent wants to do, if only its own window can allow it.
    var detailInApp: String? {
        guard pendingRequest == nil, let call = requestsInTerminal.first?.call, case .permission(_, let detail) = PendingRequest(call)?.kind else { return nil }
        return detail
    }

    /// The plan that waits for approval.
    var openPlan: String? {
        pendingRequest == nil && requestsInTerminal.first?.call.name == "ExitPlanMode" ? plan : nil
    }

    /// Whether all that is known of a request is the reason.
    var asksWithoutDetails: Bool {
        status == .asking && pendingRequest == nil && detailInApp == nil && openPlan == nil
    }

    /// How the turn ended, for sessions without an answer.
    var outcome: String {
        let seconds = max(updatedAt.timeIntervalSince(turnStartedAt), 0)
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return "Finished after \(Duration.seconds(seconds).formatted(.units(allowed: units, width: .narrow)))"
    }

    func age(at date: Date) -> String {
        date.timeIntervalSince(updatedAt) < 60 ? "just now" : Date.AnchoredRelativeFormatStyle(anchor: updatedAt, presentation: .numeric, unitsStyle: .narrow).format(date)
    }

    var logo: AgentLogo.Kind {
        ![.cursor, .pi].contains(agent) && isGeminiModel ? .gemini : agent.logo
    }
}

extension AgentSession.Status {
    /// Sessions that need nothing from the user and do nothing.
    var isPast: Bool {
        switch self {
        case .starting, .read, .interrupted: true
        case .asking, .failed, .newResult, .working, .waiting, .unreachable: false
        }
    }

    /// Whether the ring has no color.
    var isQuiet: Bool { isPast || self == .unreachable }

    var tint: Color {
        switch self {
        case .asking: Color(SessionColors.attentionTint)
        case .failed: Color(SessionColors.failedTint)
        case .newResult: Color(SessionColors.finishedTint)
        case .working, .waiting: SessionColors.working
        case .unreachable, .starting, .read, .interrupted: .white.opacity(0.44)
        }
    }

    var symbol: String? {
        switch self {
        case .asking: "exclamationmark"
        case .failed: "xmark"
        case .newResult, .read: "checkmark"
        case .waiting: "hourglass"
        case .unreachable: "questionmark"
        case .interrupted: "stop.fill"
        case .working, .starting: nil
        }
    }

    var name: String {
        switch self {
        case .asking: "Needs you"
        case .failed: "Failed"
        case .newResult, .read: "Finished"
        case .working: "Working"
        case .waiting: "Waiting for background tasks"
        case .unreachable: "Unreachable"
        case .starting: "Ready"
        case .interrupted: "Interrupted"
        }
    }
}
