import SwiftUI

/// The buttons in a session's card. The primary one is what the user most likely wants.
struct CardButtonStyle: ButtonStyle {
    static let height: CGFloat = 26

    var isPrimary = false
    /// For a symbol without text.
    var isCircle = false

    func makeBody(configuration: Configuration) -> some View {
        CardButton(configuration: configuration, isPrimary: isPrimary, isCircle: isCircle)
    }
}

private struct CardButton: View {
    let configuration: ButtonStyle.Configuration
    let isPrimary: Bool
    let isCircle: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, isCircle ? 0 : 12)
            .foregroundStyle(isPrimary ? .black : .white)
            .frame(width: isCircle ? CardButtonStyle.height : nil, height: CardButtonStyle.height)
            .background(.white.opacity(isPrimary ? 1 : isHovering ? 0.22 : 0.14), in: Capsule())
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
            .contentShape(Capsule())
            .onHover { isHovering = $0 }
    }
}

/// Brings the session's app to the front.
struct OpenButton: View {
    let app: InstalledTerminal
    let isPrimary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                AppIcon(app: app, size: 16)
                Text("Open")
            }
            .padding(.leading, -3)
        }
        .buttonStyle(CardButtonStyle(isPrimary: isPrimary))
        .help("Show in \(app.name)")
        .accessibilityLabel("Show in \(app.name)")
    }
}

/// App icons have a margin for their shadow, which this leaves out.
struct AppIcon: View {
    let app: InstalledTerminal
    let size: CGFloat

    var body: some View {
        Image(nsImage: app.icon)
            .resizable()
            .padding(-size * 0.12)
            .frame(width: size, height: size)
    }
}
