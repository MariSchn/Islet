import SwiftUI

/// The ring of the collapsed notch, for use in a screen.
public struct PillRingView: View {
    private let ring: PillStatus.Ring

    private static let lineWidth: CGFloat = 2.5
    private static let visibleGap: CGFloat = 2

    public init(ring: PillStatus.Ring) {
        self.ring = ring
    }

    /// The shares in steps that are large enough to see.
    private var steps: [Double] {
        let total = ring.segments.reduce(0) { $0 + $1.value }
        return ring.segments.map { ($0.value / total * 50).rounded() }
    }

    /// The gaps come off all segments in proportion, so that a small one next to large ones still shows as a dot.
    static func arcs(for ring: PillStatus.Ring, circumference: CGFloat) -> [(start: Double, end: Double, tint: Color.Resolved)] {
        let segments = ring.segments.filter { $0.value > 0 }
        let total = segments.reduce(0) { $0 + $1.value }
        guard total > 0, circumference > 0 else { return [] }
        let gap = segments.count > 1 ? min(Double((visibleGap + lineWidth) / circumference), 0.5 / Double(segments.count)) : 0
        let available = 1 - gap * Double(segments.count)
        var start = gap / 2
        return segments.map { segment in
            let end = start + segment.value / total * available
            defer { start = end + gap }
            return (start, end, segment.tint)
        }
    }

    public var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height)
            let arcs = Self.arcs(for: ring, circumference: .pi * diameter)
            ZStack {
                if arcs.isEmpty {
                    Circle()
                        .stroke(.white.opacity(0.15), lineWidth: Self.lineWidth)
                }
                ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                    Circle()
                        .trim(from: arc.start, to: arc.end)
                        .stroke(Color(arc.tint), style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: diameter, height: diameter)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .padding(Self.lineWidth / 2)
        .animation(.smooth(duration: 0.3), value: steps)
    }
}

/// A ring that fills up clockwise around a symbol or other content.
public struct ProgressRing<Content: View>: View {
    private let progress: Double
    private let tint: Color
    private let lineWidth: CGFloat
    private let content: Content

    public init(progress: Double, tint: Color, lineWidth: CGFloat = 2.5, @ViewBuilder content: () -> Content) {
        self.progress = progress
        self.tint = tint
        self.lineWidth = lineWidth
        self.content = content()
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            content
        }
        .padding(lineWidth / 2)
    }
}
