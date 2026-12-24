import SwiftUI

/// The title of a setting or a section with an info symbol. Resting the pointer on it or clicking the symbol shows the details.
public struct SettingLabel: View {
    private let title: String
    private let info: String
    @State private var showsInfo = false

    public init(_ title: String, info: String) {
        self.title = title
        self.info = info
    }

    public var body: some View {
        HStack(spacing: 5) {
            Text(title)
            Button { showsInfo = true } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsInfo, arrowEdge: .trailing) {
                Text(info)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 240, alignment: .leading)
                    .padding(12)
            }
            // The title already has the details as its help text.
            .accessibilityHidden(true)
        }
        .help(info)
    }
}
