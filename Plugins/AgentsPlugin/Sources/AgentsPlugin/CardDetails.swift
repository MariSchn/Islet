import SwiftUI

/// What a card shows below its header: what the agent asks, and the last turn once the user opens the session.
struct CardDetails: View {
    let session: AgentSession
    let controller: AgentsController
    let isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if session.status == .asking, !session.asksWithoutDetails {
                RequestView(session: session, controller: controller)
                    .padding(SessionCard.Metrics.details)
                    .transition(.details)
            }
            if isOpen {
                Group {
                    if session.status == .asking, !session.asksWithoutDetails {
                        HStack(spacing: 12) {
                            SessionFacts(session: session)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            CardButtons(session: session, controller: controller)
                        }
                    } else {
                        LastTurn(session: session, controller: controller)
                    }
                }
                .padding(SessionCard.Metrics.details)
                .transition(.details)
            }
        }
    }
}

extension AnyTransition {
    fileprivate static var details: AnyTransition { .opacity.combined(with: .offset(y: -6)) }
}

private struct CardButtons: View {
    let session: AgentSession
    let controller: AgentsController

    var body: some View {
        let isMuted = controller.mutedSessionIDs.contains(session.id)
        HStack(spacing: 6) {
            Button {
                controller.toggleMute(session.id)
            } label: {
                Image(systemName: isMuted ? "bell.slash" : "bell")
            }
            .buttonStyle(CardButtonStyle(isCircle: true))
            .help(isMuted ? "Unmute" : "Mute")
            .accessibilityLabel(isMuted ? "Unmute" : "Mute")
            // Otherwise it already is next to the request.
            if !session.isAskingInApp, let app = controller.terminal(for: session) {
                OpenButton(app: app, isPrimary: session.status == .newResult) { controller.showTerminal(for: session) }
            }
        }
    }
}

/// The last turn as a chat: the prompt on the right, and below it the answer or the steps so far.
private struct LastTurn: View {
    let session: AgentSession
    let controller: AgentsController

    private static let answerHeight: CGFloat = 240

    private var buttons: CardButtons { CardButtons(session: session, controller: controller) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let task = session.task {
                Text(task)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.12), in: UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 4, topTrailingRadius: 12, style: .continuous))
                    .padding(.leading, 80)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.bottom, 3)
            }
            if session.state == .done, let answer = session.answer {
                ScrollBox(maxHeight: Self.answerHeight) {
                    MarkdownText(answer)
                        .foregroundStyle(.white.opacity(0.87))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                buttons
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 3)
            } else {
                if let plan = session.plan {
                    PlanBox(plan: plan)
                }
                ForEach(steps) { StepLine(step: $0) }
                HStack(spacing: 12) {
                    CurrentLine(session: session)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
                .padding(.top, steps.isEmpty ? 0 : -5)
            }
        }
    }

    private var steps: ArraySlice<ActivityEntry> {
        let recent = session.activities.suffix(controller.display.historyLength)
        return recent.last?.title == session.activity ? recent.dropLast() : recent
    }
}

struct PlanBox: View {
    let plan: String

    private static let maxHeight: CGFloat = 140

    var body: some View {
        ScrollBox(maxHeight: Self.maxHeight) {
            MarkdownText(plan)
                .foregroundStyle(.white.opacity(0.87))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct StepLine: View {
    let step: ActivityEntry

    var body: some View {
        HStack(spacing: 6) {
            StepText(step.title)
            if let detail = step.detail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.35))
                    .fixedSize()
            }
            if step.didFail {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(SessionColors.failedTint))
                    .accessibilityLabel("Failed")
            }
        }
        .foregroundStyle(.secondary)
        .frame(height: 16)
    }
}

/// Commands look like code.
private struct StepText: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Group {
            if title.hasPrefix("$ ") {
                Text(title.dropFirst(2))
                    .font(.system(size: 10.5, design: .monospaced))
            } else {
                Text(title)
                    .font(.system(size: 12))
            }
        }
        .lineLimit(1)
    }
}

private struct CurrentLine: View {
    let session: AgentSession

    var body: some View {
        switch session.status {
        case .working:
            StepText(session.activity ?? "Working…")
                .foregroundStyle(session.status.tint)
                .modifier(Shimmer())
        case .waiting:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(session.awaitedTasks, id: \.id) { StepText($0.label) }
            }
            .foregroundStyle(session.status.tint)
        case .newResult, .read:
            StepText(session.outcome)
                .foregroundStyle(session.status == .read ? AnyShapeStyle(.secondary) : AnyShapeStyle(session.status.tint))
        case .failed, .unreachable, .asking:
            Text(session.isUnreachable ? session.unreachableReason : session.line?.text ?? session.status.name)
                .font(.system(size: 12))
                .foregroundStyle(session.line?.tint ?? .white)
                .textSelection(.enabled)
        case .starting, .interrupted:
            StepText(session.status.name)
                .foregroundStyle(.secondary)
        }
    }
}

/// Lets a light pass over a text again and again.
private struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let duration: TimeInterval = 2.8

    func body(content: Content) -> some View {
        content.overlay {
            if !reducesMotion {
                TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.duration) / Self.duration * 1.6 - 0.3
                    LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: UnitPoint(x: phase - 0.12, y: 0), endPoint: UnitPoint(x: phase + 0.12, y: 0))
                }
                .mask(content)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
