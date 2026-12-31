import IsletCore
import SwiftUI

struct SecondaryPillMetrics: Equatable {
    static let startScale: CGFloat = 0.5
    static let neckSoftness: CGFloat = 3.5
    static let stackOffsets: [CGFloat] = [0, 0.3, 0.57]
    static let stackScales: [CGFloat] = [1, 0.86, 0.72]
    static let stackSpacing: CGFloat = 1.5

    let height: CGFloat
    let diameter: CGFloat
    let gap: CGFloat
    let bottomRadius: CGFloat
    let edge: HorizontalEdge

    var inset: CGFloat { diameter + 12 }
    var reach: CGFloat { CGFloat(NotchGeometry.maxSecondaryPills) * (gap + diameter) + 12 }
    var size: CGSize { CGSize(width: inset + reach, height: height) }

    func bubble(at progress: Double) -> CGRect {
        let radius = diameter / 2 * (Self.startScale + (1 - Self.startScale) * progress)
        let start = inset - diameter / 2 * Self.startScale - 2 * Self.neckSoftness
        let end = inset + gap + diameter / 2
        let travel = pow(max(progress, 0), 1.4)
        let center = CGPoint(x: start + (end - start) * travel, y: height / 2)
        return mirrored(CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    func circle(_ slot: Int, progress: Double, expansion: Double, behind front: CGRect) -> CGRect {
        let rest = Self.stackOffsets[slot] * diameter
        let offset = (rest + (CGFloat(slot) * (gap + diameter) - rest) * expansion) * progress * front.width / diameter
        let radius = front.width / 2 * (Self.stackScales[slot] + (1 - Self.stackScales[slot]) * expansion)
        let center = CGPoint(x: front.midX + (edge == .trailing ? offset : -offset), y: front.midY)
        return CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    var pillEnd: CGRect {
        mirrored(CGRect(x: 0, y: 0, width: inset, height: height))
    }

    func offset(fromPillEdge pillEdge: CGFloat) -> CGFloat {
        pillEdge + (edge == .trailing ? 1 : -1) * (reach - inset) / 2
    }

    func hitWidth(count: Int, isFannedOut: Bool) -> CGFloat {
        guard count > 0 else { return 0 }
        if isFannedOut {
            return CGFloat(count) * (gap + diameter) + gap
        }
        let last = count - 1
        return gap + diameter / 2 + Self.stackOffsets[last] * diameter + diameter / 2 * Self.stackScales[last] + gap / 2
    }

    func slot(at distance: CGFloat, count: Int) -> Int {
        min(max(Int(((distance - gap / 2) / (gap + diameter)).rounded(.down)), 0), count - 1)
    }

    private func mirrored(_ rect: CGRect) -> CGRect {
        edge == .trailing ? rect : CGRect(x: size.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

struct SecondaryPillStack: View, Animatable {
    static let split = Animation.spring(duration: 0.55, bounce: 0.4)
    static let mergeDuration = 0.4
    static let merge = Animation.spring(duration: mergeDuration, bounce: 0.15)
    static let fanOut = Animation.spring(duration: 0.4, bounce: 0.25)
    static let fold = Animation.spring(duration: 0.35, bounce: 0.1)
    static let neckEnd = 0.98

    var progress: [Double]
    var expansion: Double
    let pills: [SecondaryPill?]
    let metrics: SecondaryPillMetrics
    let open: (Int) -> Void

    // One progress per slot (NotchGeometry.maxSecondaryPills), then the expansion.
    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(progress[0], progress[1]), AnimatablePair(progress[2], expansion)) }
        set {
            progress = [newValue.first.first, newValue.first.second, newValue.second.first]
            expansion = newValue.second.second
        }
    }

    // The others fold back behind the first circle while it merges into the pill.
    private var spread: Double {
        expansion * progress[0]
    }

    private var circles: [CGRect] {
        let front = metrics.bubble(at: progress[0])
        return progress.indices.map { slot in
            slot == 0 ? front : metrics.circle(slot, progress: progress[slot], expansion: spread, behind: front)
        }
    }

    private func reveal(_ slot: Int) -> Double {
        let split = Self.smoothstep((progress[slot] - 0.7) / 0.25)
        return slot == 0 ? split : min(split, Self.smoothstep((spread - 0.5) / 0.5))
    }

    private static func smoothstep(_ value: Double) -> Double {
        let linear = min(max(value, 0), 1)
        return linear * linear * (3 - 2 * linear)
    }

    var body: some View {
        let circles = circles
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for slot in circles.indices.reversed() where progress[slot] > 0 {
                    let spacing = -SecondaryPillMetrics.stackSpacing
                    context.blendMode = .destinationOut
                    context.fill(Path(ellipseIn: circles[slot].insetBy(dx: spacing, dy: spacing)), with: .color(.black))
                    context.blendMode = .normal
                    context.fill(Path(ellipseIn: circles[slot]), with: .color(.black))
                }
            }
            SecondaryPillNeck(metrics: metrics, bubble: progress[0] > 0 && progress[0] < Self.neckEnd ? circles[0] : nil)
            ForEach(circles.indices.reversed(), id: \.self) { slot in
                let reveal = reveal(slot)
                ZStack {
                    if let pill = pills[slot] {
                        SecondaryPillContent(pill: pill.status, diameter: metrics.diameter)
                            .id(pill.id)
                            .transition(.blurReplace)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { open(slot) }
                    }
                }
                .animation(.smooth(duration: 0.3), value: pills[slot].map { SecondaryPill(id: $0.id, status: $0.status.look) })
                .scaleEffect(circles[slot].width / metrics.diameter * (0.5 + 0.5 * reveal))
                .blur(radius: (1 - reveal) * 3)
                .opacity(reveal)
                .position(x: circles[slot].midX, y: circles[slot].midY)
            }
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

struct SecondaryPillRow: View {
    static let foldDelay = Duration.seconds(0.25)

    let controller: NotchController
    let metrics: SecondaryPillMetrics
    let pillEdge: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var shownPills = [SecondaryPill?](repeating: nil, count: NotchGeometry.maxSecondaryPills)
    @State private var splitCount = 0
    @State private var isAbsorbing = false
    @State private var isHovered = false
    @State private var isFannedOut = false

    private var pills: [SecondaryPill] {
        controller.visibleSecondaryPills
    }

    var body: some View {
        SecondaryPillStack(
            progress: shownPills.indices.map { slot in slot < splitCount && !(slot == 0 && isAbsorbing) ? 1 : 0 },
            expansion: isFannedOut ? 1 : 0,
            pills: shownPills,
            metrics: metrics,
            open: open(slot:)
        )
        .allowsHitTesting(false)
        .overlay(alignment: metrics.edge == .trailing ? .topLeading : .topTrailing) {
            hitArea
        }
        .offset(x: metrics.offset(fromPillEdge: pillEdge))
        .onChange(of: pills, initial: true) { _, pills in
            show(pills)
        }
        // The merge's own completion never comes if the circle split off in the same frame.
        .task(id: isAbsorbing) {
            guard isAbsorbing else { return }
            try? await Task.sleep(for: .seconds(reducesMotion ? 0 : SecondaryPillStack.mergeDuration))
            guard !Task.isCancelled else { return }
            if let first = controller.visibleSecondaryPills.first {
                shownPills[0] = first
            }
            withAnimation(SecondaryPillStack.split) {
                isAbsorbing = false
            }
        }
        .task(id: isHovered && splitCount > 1) {
            let fansOut = isHovered && splitCount > 1
            if !fansOut {
                try? await Task.sleep(for: Self.foldDelay)
                guard !Task.isCancelled else { return }
            }
            withAnimation(fansOut ? SecondaryPillStack.fanOut : SecondaryPillStack.fold) {
                isFannedOut = fansOut
            }
        }
    }

    private var hitArea: some View {
        let width = metrics.hitWidth(count: splitCount, isFannedOut: isFannedOut)
        return Rectangle()
            .fill(.black.opacity(hitTestableInvisibleOpacity))
            .frame(width: width, height: metrics.height)
            .onHover { isHovered = $0 }
            .onTapGesture { location in
                open(at: metrics.edge == .trailing ? location.x : width - location.x)
            }
            .padding(metrics.edge == .trailing ? .leading : .trailing, metrics.inset)
    }

    private func open(at distance: CGFloat) {
        guard splitCount > 0 else { return }
        open(slot: isFannedOut ? metrics.slot(at: distance, count: splitCount) : 0)
    }

    private func open(slot: Int) {
        if let id = shownPills[slot]?.id {
            let reach = abs(pillEdge) + metrics.hitWidth(count: splitCount, isFannedOut: isFannedOut)
            controller.openSecondaryPill(id, holdingHoverRegion: CGSize(width: reach, height: metrics.height))
        }
    }

    private func show(_ pills: [SecondaryPill]) {
        for (slot, pill) in pills.enumerated() {
            if slot == 0 {
                if isAbsorbing {
                    continue
                }
                if splitCount > 0, let shownID = shownPills[0]?.id, pill.id != shownID, controller.pillOwnerID == shownID {
                    withAnimation(SecondaryPillStack.merge) {
                        isAbsorbing = true
                    }
                    continue
                }
            }
            shownPills[slot] = pill
        }
        if pills.count != splitCount {
            withAnimation(pills.count > splitCount ? SecondaryPillStack.split : SecondaryPillStack.merge) {
                splitCount = pills.count
            }
        }
    }
}

struct SecondaryPillContent: View {
    static let compactDiameter: CGFloat = 26
    private static let gaugeTrack = Color.Resolved(red: 0.45, green: 0.45, blue: 0.48)

    let pill: PillStatus
    let diameter: CGFloat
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
