import AppKit
import Testing
import UniformTypeIdentifiers
@testable import ShelfPlugin

@MainActor
struct DroppedItemTests {
    private let file = URL(fileURLWithPath: "/Users/tester/notes.txt")
    private let link = URL(string: "https://example.com/page")!

    @Test func filesLinksImagesAndTextAreToldApart() async {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let providers = [
            NSItemProvider(object: file as NSURL),
            NSItemProvider(object: link as NSURL),
            imageProvider(png, .png),
            NSItemProvider(object: "Hello" as NSString),
        ]
        #expect(await DroppedItem.load(from: providers) == [.file(file), .link(link), .image(png, fileExtension: "png"), .text("Hello")])
    }

    @Test func imagesInUncommonFormatsBecomePNGs() async throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let tiff = try #require(bitmap.tiffRepresentation)
        guard case .image(let data, "png") = await DroppedItem.load(from: [imageProvider(tiff, .tiff)]).first else {
            Issue.record("not a PNG")
            return
        }
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func airDropGetsFilesLinksAndImagesButNoText() throws {
        #expect(try DroppedItem.file(file).sendableURL() == file)
        #expect(try DroppedItem.link(link).sendableURL() == link)
        #expect(try DroppedItem.text("Hello").sendableURL() == nil)

        let image = try #require(try DroppedItem.image(Data([1, 2]), fileExtension: "jpeg").sendableURL())
        defer { try? FileManager.default.removeItem(at: image.deletingLastPathComponent()) }
        #expect(image.pathExtension == "jpeg")
        #expect(try Data(contentsOf: image) == Data([1, 2]))
    }

    private func imageProvider(_ data: Data, _ type: UTType) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}
