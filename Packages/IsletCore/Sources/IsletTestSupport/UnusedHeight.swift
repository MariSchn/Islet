import SwiftUI

/// The height that a view leaves unused at a size, negative when it is cut off. For a plugin's screen, the size is its `contentSize`, which includes the 12 points of padding that the host adds on every side.
@MainActor
public func unusedHeight(of size: CGSize, showing view: some View, padding: CGFloat = 12) -> CGFloat {
    let content = view
        .frame(width: size.width - 2 * padding)
        .fixedSize(horizontal: false, vertical: true)
    return size.height - 2 * padding - NSHostingView(rootView: content).fittingSize.height
}
