import SwiftUI

struct SettingsPage<Content: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    let summary: String
    let content: Content

    init(_ title: String, systemImage: String, tint: Color, summary: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.summary = summary
        self.content = content()
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    SettingsIcon(systemImage: systemImage, tint: tint, size: 48)
                        .padding(.bottom, 4)
                    Text(title)
                        .font(.title2.weight(.semibold))
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
            content
        }
        .formStyle(.grouped)
        .navigationTitle(title)
    }
}

struct SettingsIcon: View {
    let systemImage: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(tint.gradient))
            .accessibilityHidden(true)
    }
}
