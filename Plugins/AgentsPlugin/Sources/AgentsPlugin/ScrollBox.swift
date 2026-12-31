import SwiftUI

/// A scroll view that fades out where its content goes on.
struct FadingScrollView<Content: View>: View {
    private static var fade: (top: CGFloat, bottom: CGFloat) { (24, 30) }

    @ViewBuilder let content: Content
    /// Gets the height that is hidden at the bottom.
    var onScroll: (CGFloat) -> Void = { _ in }
    @State private var hidden = HiddenPart()

    private struct HiddenPart: Equatable {
        var above: CGFloat = 0
        var below: CGFloat = 0
    }

    var body: some View {
        ScrollView {
            content
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: HiddenPart.self) { geometry in
            HiddenPart(above: max(geometry.contentOffset.y, 0), below: max(geometry.contentSize.height - geometry.visibleRect.maxY, 0))
        } action: {
            hidden = $1
            onScroll($1.below)
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.2), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(hidden.above, Self.fade.top))
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(hidden.below, Self.fade.bottom))
            }
        }
    }
}

/// As high as its content, which scrolls if there is more than fits.
struct ScrollBox<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    var onScroll: (CGFloat) -> Void = { _ in }

    var body: some View {
        FadingScrollView { content } onScroll: { onScroll($0) }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
    }
}
