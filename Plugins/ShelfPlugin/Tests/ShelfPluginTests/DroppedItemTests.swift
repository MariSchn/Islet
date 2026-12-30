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
        #expect(await load([
            [.fileURL: NSItemProvider(object: file as NSURL)],
            [.url: NSItemProvider(object: link as NSURL)],
            [.image: imageProvider(png, .png)],
            [.plainText: NSItemProvider(object: "Hello" as NSString)],
        ]) == [.file(file), .link(link), .image(png, fileExtension: "png"), .text("Hello")])
    }

    @Test func aNameLikeThatOfAnImageOrTextMakesNoDifference() async throws {
        let picture = URL(fileURLWithPath: "/Users/tester/picture.png"), script = URL(fileURLWithPath: "/Users/tester/train.py")
        let address = NSItemProvider(object: URL(string: "https://example.com/picture.png")! as NSURL)
        // SwiftUI can't load the image that it expects behind an address.
        let missing = imageProvider(nil, .png)
        let items = await load([
            [.fileURL: NSItemProvider(object: picture as NSURL), .image: imageProvider(Data([1]), .png), .url: NSItemProvider(object: picture as NSURL)],
            [.fileURL: NSItemProvider(object: script as NSURL), .url: NSItemProvider(object: script as NSURL), .plainText: NSItemProvider(object: "print()" as NSString)],
            [.image: missing, .url: address],
            [.image: missing, .tiff: imageProvider(try tiff(), .tiff), .url: address],
        ])
        #expect(items.prefix(3) == [.file(picture), .file(script), .link(URL(string: "https://example.com/picture.png")!)])
        guard items.count == 4, case .image = items[3] else {
            Issue.record("not an image")
            return
        }
    }

    @Test func imagesInUncommonFormatsBecomePNGs() async throws {
        guard case .image(let data, "png") = await load([[.image: imageProvider(try tiff(), .tiff)]]).first else {
            Issue.record("not a PNG")
            return
        }
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func airDropGetsFilesForLinksAndImagesButNoText() throws {
        let directory = URL.temporaryDirectory.appending(path: "DroppedItemTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try DroppedItem.file(file).sendableURL(temporaryDirectory: directory) == file)
        #expect(try DroppedItem.text("Hello").sendableURL(temporaryDirectory: directory) == nil)

        let savedLink = try #require(try DroppedItem.link(link).sendableURL(temporaryDirectory: directory))
        #expect(savedLink.isFileURL)
        #expect(AirDrop.sendable([savedLink]) == [link])

        let image = try #require(try DroppedItem.image(Data([1, 2]), fileExtension: "jpeg").sendableURL(temporaryDirectory: directory))
        #expect(image.pathExtension == "jpeg")
        #expect(try Data(contentsOf: image) == Data([1, 2]))
    }

    @Test func airDropStillHasATemporaryFileOnceTheOriginalIsGone() throws {
        let directory = URL.temporaryDirectory.appending(path: "DroppedItemTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let screenshot = directory.appending(path: "Screenshot.png")
        try Data([1, 2]).write(to: screenshot)

        let copy = try #require(try DroppedItem.file(screenshot).sendableURL(temporaryDirectory: directory))
        try FileManager.default.removeItem(at: screenshot)
        #expect(copy.lastPathComponent == "Screenshot.png")
        #expect(try Data(contentsOf: copy) == Data([1, 2]))
    }

    private func load(_ items: [[UTType: NSItemProvider]]) async -> [DroppedItem] {
        await DroppedItem.load(from: DroppedItem.types.map { type in items.map { $0[type] ?? NSItemProvider() } })
    }

    private func imageProvider(_ data: Data?, _ type: UTType) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(data, data == nil ? CocoaError(.fileReadUnknown) : nil)
            return nil
        }
        return provider
    }

    private func tiff() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(bitmap.tiffRepresentation)
    }
}
