import AppKit
import QuickLookThumbnailing
import SwiftUI

/// The Quick Look thumbnail of a file as in the Finder, or its icon.
public struct FileThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?
    @Environment(\.displayScale) private var displayScale

    public init(url: URL, size: CGFloat) {
        self.url = url
        self.size = size
    }

    public var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .task(id: url) { image = await load() }
        .accessibilityHidden(true)
    }

    private func load() async -> NSImage {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: displayScale, representationTypes: .all)
        request.iconMode = true
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [url] thumbnail, _ in
                continuation.resume(returning: thumbnail?.nsImage ?? NSWorkspace.shared.icon(forFile: url.path))
            }
        }
    }
}
