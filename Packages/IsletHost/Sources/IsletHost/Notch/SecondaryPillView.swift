import IsletCore
import SwiftUI

struct SecondaryPillMetrics: Equatable {
    static let startScale: CGFloat = 0.5
    static let neckSoftness: CGFloat = 3.5

    let height: CGFloat
    let diameter: CGFloat
    let gap: CGFloat
    let bottomRadius: CGFloat
    let edge: HorizontalEdge

    var inset: CGFloat { diameter + 12 }
    var reach: CGFloat { gap + diameter + 12 }
    var size: CGSize { CGSize(width: inset + reach, height: height) }

    func bubble(at progress: Double) -> CGRect {
        let radius = diameter / 2 * (Self.startScale + (1 - Self.startScale) * progress)
        let start = inset - diameter / 2 * Self.startScale - 2 * Self.neckSoftness
        let end = inset + gap + diameter / 2
        let travel = pow(max(progress, 0), 1.4)
        let center = CGPoint(x: start + (end - start) * travel, y: height / 2)
        return mirrored(CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    var pillEnd: CGRect {
        mirrored(CGRect(x: 0, y: 0, width: inset, height: height))
    }

    func offset(fromPillEdge pillEdge: CGFloat) -> CGFloat {
        pillEdge + (edge == .trailing ? 1 : -1) * (reach - inset) / 2
    }

    func hitRect(besides shapeWidth: CGFloat) -> CGRect {
        let x = edge == .trailing ? shapeWidth / 2 + gap : -shapeWidth / 2 - gap - diameter
        return CGRect(x: x, y: (height - diameter) / 2, width: diameter, height: diameter)
    }

    private func mirrored(_ rect: CGRect) -> CGRect {
        edge == .trailing ? rect : CGRect(x: size.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

struct SecondaryPillSplit: ViewModifier, Animatable {
    static let split = Animation.spring(duration: 0.55, bounce: 0.4)
    static let merge = Animation.spring(duration: 0.4, bounce: 0.15)
    static let neckEnd = 0.98

    var progress: Double
    let metrics: SecondaryPillMetrics

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private var reveal: Double {
        let linear = min(max((progress - 0.7) / 0.25, 0), 1)
        return linear * linear * (3 - 2 * linear)
    }

    func body(content: Content) -> some View {
        let bubble = metrics.bubble(at: progress)
        ZStack(alignment: .topLeading) {
            SecondaryPillNeck(metrics: metrics, bubble: progress > 0 && progress < Self.neckEnd ? bubble : nil)
            Circle()
                .fill(.black)
                .frame(width: bubble.width, height: bubble.height)
                .position(x: bubble.midX, y: bubble.midY)
                .opacity(progress > 0 ? 1 : 0)
            content
                .scaleEffect(0.5 + 0.5 * reveal)
                .blur(radius: (1 - reveal) * 3)
                .opacity(reveal)
                .position(x: bubble.midX, y: bubble.midY)
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
    }
}

private struct SecondaryPillNeck: View {
    let metrics: SecondaryPillMetrics
    let bubble: CGRect?

    private var padding: CGFloat { 4 * SecondaryPillMetrics.neckSoftness }

    var body: some View {
        Canvas { context, _ in
            guard let bubble else { return }
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: SecondaryPillMetrics.neckSoftness))
            context.drawLayer { layer in
                layer.translateBy(x: padding, y: padding)
                let isTrailing = metrics.edge == .trailing
                let end = metrics.pillEnd
                let pillEnd = CGRect(x: isTrailing ? end.minX - padding : end.minX, y: -padding, width: end.width + padding, height: end.height + padding)
                let corners = isTrailing ? RectangleCornerRadii(bottomTrailing: metrics.bottomRadius) : RectangleCornerRadii(bottomLeading: metrics.bottomRadius)
                layer.fill(Path(roundedRect: pillEnd, cornerRadii: corners), with: .color(.black))
                layer.fill(Path(ellipseIn: bubble), with: .color(.black))
            }
        }
        .frame(width: metrics.size.width + 2 * padding, height: metrics.size.height + 2 * padding)
        .offset(x: -padding, y: -padding)
    }
}

struct SecondaryPillContent: View {
    static let compactDiameter: CGFloat = 26
    private static let gaugeTrack = Color.Resolved(red: 0.45, green: 0.45, blue: 0.48)

    let pill: PillStatus
    let diameter: CGFloat
    let isHighlighted: Bool
    @Environment(\.self) private var environment

    var body: some View {
        Group {
            if let ring {
                ZStack {
                    PillRingView(ring: ring)
                        .frame(width: diameter - ringInset, height: diameter - ringInset)
                    symbol
                        .font(.system(size: isCompact ? 8 : 10, weight: .semibold))
                }
            } else if let artwork = pill.artwork {
                Image(decorative: artwork, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: diameter - 2, height: diameter - 2)
                    .clipShape(Circle())
            } else {
                symbol
                    .font(Font(NotchGeometry.pillFont))
            }
        }
        .foregroundStyle(pill.foregroundColor)
        .frame(width: diameter, height: diameter)
        .overlay {
            if isHighlighted {
                Circle().stroke(.white.opacity(0.25), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pill.text)
    }

    private var ring: PillStatus.Ring? {
        guard pill.ring == nil, let gauge = pill.gauge else { return pill.ring }
        let value = min(max(gauge, 0), 1)
        return PillStatus.Ring(segments: [
            .init(value: value, tint: pill.foregroundColor.resolve(in: environment)),
            .init(value: 1 - value, tint: Self.gaugeTrack),
        ])
    }

    private var isCompact: Bool {
        diameter < Self.compactDiameter
    }

    private var ringInset: CGFloat {
        isCompact ? 2 : 6
    }

    @ViewBuilder
    private var symbol: some View {
        if let systemImage = pill.systemImage {
            Image(systemName: systemImage)
        } else {
            Circle().frame(width: 8, height: 8)
        }
    }
}
