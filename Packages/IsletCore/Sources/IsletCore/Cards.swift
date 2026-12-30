import SwiftUI

extension View {
    /// The background of a tile or of a group of rows in a screen.
    public func card() -> some View {
        background(.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The hairline between two rows of a card.
public struct CardDivider: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(.white.opacity(0.07))
            .frame(height: 0.5)
    }
}
