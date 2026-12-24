import AppKit
import SwiftUI

struct AgentLogo: View {
    /// The raw values are the names of the images in the resources.
    enum Kind: String, CaseIterable {
        case claude
        case codex
        case gemini
        case cursor
        case pi
    }

    private static let claudeColor = Color(red: 0.85, green: 0.47, blue: 0.34)
    private static let images: [Kind: NSImage] = Kind.allCases.reduce(into: [:]) { images, kind in
        let url = Bundle.module.url(forResource: kind.rawValue, withExtension: "svg") ?? Bundle.module.url(forResource: kind.rawValue, withExtension: "png")
        images[kind] = url.flatMap(NSImage.init(contentsOf:))
    }

    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }

    var body: some View {
        if let image = Self.images[kind] {
            Image(nsImage: image)
                .resizable()
                .renderingMode(kind == .claude ? .template : .original)
                .foregroundStyle(Self.claudeColor)
        }
    }
}
