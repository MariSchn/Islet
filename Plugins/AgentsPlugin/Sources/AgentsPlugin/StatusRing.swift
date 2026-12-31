import SwiftUI

/// The logo of an agent in a ring that shows what its session is doing.
struct StatusRing: View {
    let status: AgentSession.Status
    let logo: AgentLogo.Kind
    let size: CGFloat
    /// Shown while the pointer is over the session.
    let remove: (() -> Void)?
    // These follow the status at their own pace: the arc closes, then the badge pops out.
    @State private var isClosed = false
    @State private var badge: AgentSession.Status?

    /// The ring is laid out once and scaled to its size, so that all parts change together.
    fileprivate static let layoutSize: CGFloat = 44
    private static let lineWidth: CGFloat = 3.5
    /// From the center, in both directions.
    fileprivate static let badgeOffset: CGFloat = 14.5

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round) }
    /// A button isn't smaller in the small rings.
    private var removeScale: CGFloat { max(1, SessionCard.Metrics.ringSize / size) }

    var body: some View {
        ZStack {
            Circle()
                .fill(status.tint.opacity(status == .asking || status == .failed ? 0.16 : 0))
            Circle()
                .stroke(status.isQuiet ? .white.opacity(0.14) : status.tint.opacity(0.2), lineWidth: Self.lineWidth)
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.33)
                    .stroke(AngularGradient(colors: [SessionColors.working.opacity(0), SessionColors.working], center: .center, startAngle: .degrees(-12), endAngle: .degrees(118)), style: stroke)
                    .opacity(isClosed ? 0 : 1)
                Circle()
                    .trim(from: 0, to: isClosed ? 1 : 0.33)
                    .stroke(status.tint, style: stroke)
                    .opacity(isClosed && !status.isQuiet ? 1 : 0)
            }
            .modifier(Turning(isPaused: status != .working))
            AgentLogo(logo)
                .aspectRatio(contentMode: .fit)
                .frame(width: logo.size, height: logo.size)
                .opacity(status.isPast ? 0.75 : 1)
        }
        .padding(Self.lineWidth / 2)
        .frame(width: Self.layoutSize, height: Self.layoutSize)
        .mask {
            Cutout(gaps: AnimatablePair(badge == nil ? 0 : 1, remove == nil ? 0 : removeScale))
                .fill(style: FillStyle(eoFill: true))
        }
        .overlay {
            if let badge, let symbol = badge.symbol {
                Badge(symbol: symbol, tint: badge.isQuiet ? Color(white: 0.32) : badge.tint, symbolStyle: badge.isQuiet ? .white.opacity(0.75) : .black.opacity(0.85))
                    .transition(.scale)
                    .offset(x: Self.badgeOffset, y: Self.badgeOffset)
            }
            if let remove {
                Button(action: remove) {
                    Badge(symbol: "xmark", tint: Color(white: 0.75), symbolStyle: .black.opacity(0.85))
                        .padding(7)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .scaleEffect(removeScale)
                .help("Remove from list")
                .accessibilityLabel("Remove from list")
                .offset(x: -Self.badgeOffset, y: -Self.badgeOffset)
            }
        }
        .scaleEffect(size / Self.layoutSize)
        .frame(width: size, height: size)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(status.name)
        .onChange(of: status, initial: true) { old, new in
            let isInitial = old == new
            withAnimation(isInitial ? nil : .easeOut(duration: 0.6)) { isClosed = new != .working }
            withAnimation(isInitial ? nil : badge == nil ? .spring(duration: 0.5, bounce: 0.45).delay(0.3) : .easeOut(duration: 0.2)) {
                badge = new.symbol == nil ? nil : new
            }
        }
    }
}

private struct Badge: View {
    static let size: CGFloat = 17

    let symbol: String
    let tint: Color
    let symbolStyle: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: Self.size * 0.58, weight: .heavy))
            .foregroundStyle(symbolStyle)
            .frame(width: Self.size, height: Self.size)
            .background(tint, in: Circle())
    }
}

/// Everything but the gaps around the badges, which are at the bottom right and the top left.
private struct Cutout: Shape {
    /// The scales of the gaps.
    var gaps: AnimatablePair<CGFloat, CGFloat>
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { gaps }
        set { gaps = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addRect(rect)
            for (scale, offset) in [(gaps.first, StatusRing.badgeOffset), (gaps.second, -StatusRing.badgeOffset)] {
                let radius = max((Badge.size / 2 + 2.5) * scale, 0)
                path.addEllipse(in: CGRect(x: rect.midX + offset, y: rect.midY + offset, width: 0, height: 0).insetBy(dx: -radius, dy: -radius))
            }
        }
    }
}

private struct Turning: ViewModifier {
    let isPaused: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let turn: TimeInterval = 1.5

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: isPaused || reducesMotion)) { timeline in
            content.rotationEffect(.degrees(timeline.date.timeIntervalSinceReferenceDate / Self.turn * 360))
        }
    }
}

extension AgentLogo.Kind {
    /// In a ring, the logos look equally large at these sizes.
    fileprivate var size: CGFloat {
        switch self {
        case .claude, .cursor: 20
        case .codex: 25
        case .gemini: 23
        case .pi: 17.5
        }
    }
}
