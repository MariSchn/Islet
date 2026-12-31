import AppKit
import IsletCore
import SwiftUI

/// A session in the list. It is a row of a shared card, or a card of its own while it is open or needs an answer.
struct SessionCard: View {
    enum Metrics {
        static let padding: CGFloat = 12
        static let spacing: CGFloat = 12
        static let ringSize: CGFloat = 30
        static let largeRingSize: CGFloat = 44
        static let textInset = padding + ringSize + spacing
        /// What a card shows below its header lines up with the title.
        static let details = EdgeInsets(top: 0, leading: padding + largeRingSize + spacing, bottom: 14, trailing: 14)
        static let gap: CGFloat = 8
    }

    /// Where the card that the row belongs to starts and ends.
    struct Edges: Equatable {
        var isFirst: Bool
        var startsCard: Bool
        var endsCard: Bool
    }

    let session: AgentSession
    let controller: AgentsController
    let edges: Edges
    let toggle: () -> Void
    @State private var isHovering = false

    private var isOpen: Bool { controller.openedSessionID == session.id }
    private var isMuted: Bool { controller.mutedSessionIDs.contains(session.id) }

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(session: session, controller: controller, isOpen: isOpen, isHovering: isHovering)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
            CardDetails(session: session, controller: controller, isOpen: isOpen)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .background { CardBackground(status: session.status, isLarge: isOpen || session.status == .asking, isHovering: isHovering, edges: edges) }
        .clipShape(shape)
        // Otherwise what appears in a moving card is already at its destination.
        .geometryGroup()
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .contextMenu {
            if let app = controller.terminal(for: session) {
                Button("Show in \(app.name)") { controller.showTerminal(for: session) }
            }
            Button(isMuted ? "Unmute" : "Mute") { controller.toggleMute(session.id) }
            Divider()
            Button("Remove from List", role: .destructive) { controller.store.dismiss(session.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: isOpen ? "Hide details" : "Show details", toggle)
        .accessibilityAction(named: isMuted ? "Unmute" : "Mute") { controller.toggleMute(session.id) }
        .accessibilityAction(named: "Remove from list") { controller.store.dismiss(session.id) }
        .padding(.top, edges.startsCard && !edges.isFirst ? Metrics.gap : 0)
    }

    private var shape: UnevenRoundedRectangle { edges.shape }

    static func edges(of sessions: [AgentSession], opened: String?) -> [Edges] {
        let isLarge = sessions.map { $0.id == opened || $0.status == .asking }
        return sessions.indices.map { index in
            Edges(
                isFirst: index == 0,
                startsCard: index == 0 || isLarge[index] || isLarge[index - 1],
                endsCard: index == sessions.count - 1 || isLarge[index] || isLarge[index + 1]
            )
        }
    }
}

extension SessionCard.Edges {
    var shape: UnevenRoundedRectangle {
        let (top, bottom): (CGFloat, CGFloat) = (startsCard ? 12 : 0, endsCard ? 12 : 0)
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
    }
}

private struct CardBackground: View {
    let status: AgentSession.Status
    let isLarge: Bool
    let isHovering: Bool
    let edges: SessionCard.Edges

    var body: some View {
        // Opaque, as rows pass each other when their order changes.
        Color(white: 0.06)
            .overlay(alignment: .topLeading) {
                let glow = Glow(tint: status.tint, radius: isLarge ? 300 : 220)
                ZStack {
                    glow.opacity(isLarge ? 1 : status == .newResult || status == .failed ? 0.55 : 0)
                    // Flares up when a session finishes.
                    glow.keyframeAnimator(initialValue: 0.0, trigger: status) { glow, flare in
                        glow.opacity(flare)
                    } keyframes: { _ in
                        CubicKeyframe(status == .newResult ? 0.45 : 0, duration: 0.5)
                        CubicKeyframe(0, duration: 0.9)
                    }
                }
                .offset(x: isLarge ? 34 : 27, y: isLarge ? 34 : 25)
            }
            .overlay(.white.opacity(isHovering ? 0.04 : 0))
            .overlay {
                edges.shape
                    .strokeBorder(RadialGradient(colors: [status.tint.mix(with: .white, by: 0.3), .clear], center: UnitPoint(x: 0.06, y: 0), startRadius: 0, endRadius: 260))
                    .opacity(isLarge ? 0.5 : 0)
            }
            .overlay(alignment: .top) {
                CardDivider()
                    .padding(.leading, SessionCard.Metrics.textInset)
                    .opacity(edges.startsCard ? 0 : 1)
            }
    }
}

/// The light that the ring throws on its card, around the top left corner of its frame.
private struct Glow: View {
    let tint: Color
    let radius: CGFloat

    var body: some View {
        RadialGradient(
            stops: [(0.46, 0), (0.31, 0.2), (0.15, 0.48), (0.05, 0.74), (0, 1)].map { .init(color: tint.opacity($0.0), location: $0.1) },
            center: .center, startRadius: 0, endRadius: radius
        )
        .frame(width: 2 * radius, height: 2 * radius)
        .offset(x: -radius, y: -radius)
        .frame(width: 0, height: 0, alignment: .topLeading)
    }
}
